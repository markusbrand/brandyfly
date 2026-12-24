//! Safe C-ABI / Native Assets boundary for airspace queries and proximity evaluations.

use std::sync::Mutex;

use super::ast::{Airspace, Coordinate, VerticalLimit};
#[cfg(test)]
use super::fixtures::DACH_OPENAIR_SAMPLE;
use super::parser::{geodesic_destination, parse_openair, parse_vertical_limit};
use super::proximity::{AirspaceProximityEngine, AlertLevel, project_glide_slope};
use super::spatial::{RTree, point_in_polygon};
use super::vertical::{
    STANDARD_PRESSURE_HPA, barometric_qnh_altitude_offset_meters,
    resolve_airspace_vertical_bounds_meters,
};

/// C-compatible input structure for single-cycle airspace proximity queries.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct AirspaceEvaluationInput {
    pub latitude: f64,
    pub longitude: f64,
    pub altitude_msl: f64,
    pub groundspeed_mps: f64,
    pub track_heading_deg: f64,
    pub glide_ratio: f64,
    pub qnh_hpa: f64,
    pub terrain_elevation_msl: f64,
    pub timestamp_ms: u64,
}

/// C-compatible output structure surfacing top proximity metrics and alert status.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct AirspaceEvaluationOutput {
    /// 0 = None, 1 = Advisory, 2 = Warning, 3 = Violation
    pub alert_level: u8,
    pub horizontal_separation_m: f64,
    pub vertical_separation_m: f64,
    pub total_3d_distance_m: f64,
    pub is_inside_horizontal: u8,
    pub is_inside_vertical: u8,
    pub floor_msl_m: f64,
    pub ceiling_msl_m: f64,
    pub forward_intersection_distance_m: f64,
    pub forward_intersection_time_s: f64,
    pub will_penetrate_glide_slope: u8,
}

impl Default for AirspaceEvaluationOutput {
    fn default() -> Self {
        Self {
            alert_level: AlertLevel::None as u8,
            horizontal_separation_m: f64::INFINITY,
            vertical_separation_m: f64::INFINITY,
            total_3d_distance_m: f64::INFINITY,
            is_inside_horizontal: 0,
            is_inside_vertical: 0,
            floor_msl_m: 0.0,
            ceiling_msl_m: 0.0,
            forward_intersection_distance_m: -1.0,
            forward_intersection_time_s: -1.0,
            will_penetrate_glide_slope: 0,
        }
    }
}

/// In-memory runtime store for active airspaces and proximity engine.
#[derive(Default)]
pub struct AirspaceStore {
    pub airspaces: Vec<Airspace>,
    pub rtree: RTree<usize>,
    pub proximity_engine: AirspaceProximityEngine,
}

impl AirspaceStore {
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    /// Loads OpenAir formatted string, compiling airspaces and rebuilding spatial index.
    pub fn load_openair_text(&mut self, text: &str) -> usize {
        self.replace_airspaces(parse_openair(text).airspaces);
        self.airspaces.len()
    }

    fn replace_airspaces(&mut self, airspaces: Vec<Airspace>) {
        let items = airspaces
            .iter()
            .enumerate()
            .map(|(idx, a)| (a.bounding_box, idx))
            .collect();
        self.rtree = RTree::bulk_load(items);
        self.airspaces = airspaces;
        self.proximity_engine.reset();
    }

    /// Clears all loaded airspaces.
    pub fn clear(&mut self) {
        self.airspaces.clear();
        self.rtree = RTree::new();
        self.proximity_engine.reset();
    }

    /// Evaluates proximity for an aircraft telemetry tick.
    pub fn evaluate(&mut self, input: AirspaceEvaluationInput) -> AirspaceEvaluationOutput {
        if self.airspaces.is_empty() {
            return AirspaceEvaluationOutput::default();
        }

        let pos = Coordinate::new(input.latitude, input.longitude);
        // Query candidate airspaces within 15 km
        let candidate_indices = self.rtree.query_radius(pos, 15_000.0);

        let mut top_alert = AlertLevel::None;
        let mut min_h_dist = f64::INFINITY;
        let mut min_v_dist = f64::INFINITY;
        let mut min_3d_dist = f64::INFINITY;
        let mut is_h_in = false;
        let mut is_v_in = false;
        let mut top_floor = 0.0;
        let mut top_ceiling = 0.0;

        for &idx in &candidate_indices {
            let airspace = &self.airspaces[*idx];
            let prox = self.proximity_engine.update_proximity(
                airspace,
                pos,
                input.altitude_msl,
                input.qnh_hpa,
                input.terrain_elevation_msl,
                input.timestamp_ms,
            );

            if prox.alert_level > top_alert
                || (prox.alert_level == top_alert && prox.total_3d_distance_m < min_3d_dist)
            {
                top_alert = prox.alert_level;
                min_h_dist = prox.horizontal_separation_m;
                min_v_dist = prox.vertical_separation_m;
                min_3d_dist = prox.total_3d_distance_m;
                is_h_in = prox.is_horizontally_inside;
                is_v_in = prox.is_vertically_inside;
                top_floor = prox.floor_msl_m;
                top_ceiling = prox.ceiling_msl_m;
            }
        }

        // Project glide slope
        let intersections = project_glide_slope(
            pos,
            input.altitude_msl,
            input.groundspeed_mps,
            input.track_heading_deg,
            input.glide_ratio,
            &self.airspaces,
            input.qnh_hpa,
            input.terrain_elevation_msl,
            10_000.0,
        );

        let (fwd_dist, fwd_time, will_penetrate) = if let Some(first_inter) = intersections.first()
        {
            (
                first_inter.entry_distance_m,
                first_inter.time_to_entry_seconds,
                if first_inter.will_penetrate { 1 } else { 0 },
            )
        } else {
            (-1.0, -1.0, 0)
        };

        AirspaceEvaluationOutput {
            alert_level: top_alert as u8,
            horizontal_separation_m: min_h_dist,
            vertical_separation_m: min_v_dist,
            total_3d_distance_m: min_3d_dist,
            is_inside_horizontal: if is_h_in { 1 } else { 0 },
            is_inside_vertical: if is_v_in { 1 } else { 0 },
            floor_msl_m: top_floor,
            ceiling_msl_m: top_ceiling,
            forward_intersection_distance_m: fwd_dist,
            forward_intersection_time_s: fwd_time,
            will_penetrate_glide_slope: will_penetrate,
        }
    }
}

static AIRSPACE_STORE: Mutex<Option<AirspaceStore>> = Mutex::new(None);

fn with_store<R, F: FnOnce(&mut AirspaceStore) -> R>(f: F) -> R {
    let mut guard = AIRSPACE_STORE.lock().unwrap();
    let store = guard.get_or_insert_with(AirspaceStore::new);
    f(store)
}

/// Initializes or resets the global airspace store.
pub extern "C" fn airspace_init_store() -> u32 {
    with_store(|store| {
        store.clear();
        1
    })
}

/// Loads the standard European/DACH test fixture into the global store.
#[cfg(test)]
pub extern "C" fn airspace_load_dach_fixture() -> u32 {
    with_store(|store| store.load_openair_text(DACH_OPENAIR_SAMPLE) as u32)
}

/// Clears all airspaces from the global store.
pub extern "C" fn airspace_clear_store() -> u32 {
    with_store(|store| {
        store.clear();
        0
    })
}

/// Returns the number of loaded airspaces.
pub extern "C" fn airspace_count() -> u32 {
    with_store(|store| store.airspaces.len() as u32)
}

/// Evaluates aircraft proximity against loaded airspaces.
pub extern "C" fn airspace_evaluate(input: AirspaceEvaluationInput) -> AirspaceEvaluationOutput {
    with_store(|store| store.evaluate(input))
}

/// Production input. Presence bits are mandatory even when a value (e.g. terrain) is zero.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
pub struct AirspaceRuntimeInput {
    pub latitude: f64,
    pub longitude: f64,
    pub altitude_m: f64,
    pub qnh_hpa: f64,
    pub terrain_elevation_msl: f64,
    pub track_heading_deg: f64,
    pub groundspeed_mps: f64,
    pub glide_ratio: f64,
    pub timestamp_ms: u64,
    pub present: u32,
    /// 1 = already MSL, 2 = standard-pressure altitude; other references are unsupported.
    pub altitude_reference: u8,
}

impl AirspaceRuntimeInput {
    pub const POSITION: u32 = 1 << 0;
    pub const ALTITUDE: u32 = 1 << 1;
    pub const QNH: u32 = 1 << 2;
    pub const TERRAIN: u32 = 1 << 3;
    pub const TRACK: u32 = 1 << 4;
    pub const GROUNDSPEED: u32 = 1 << 5;
    pub const GLIDE: u32 = 1 << 6;

    fn has(self, bits: u32) -> bool {
        self.present & bits == bits
    }
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum AirspaceProjectionStatus {
    #[default]
    Unavailable = 0,
    NoIntersection = 1,
    Intersection = 2,
}

/// The two candidate indices are independently scoped to `dataset_generation`.
/// Zero means no candidate; other indices are one-based and can be used to copy identity text.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
pub struct AirspaceRuntimeOutput {
    pub dataset_generation: u64,
    /// 1 = successful assessment (alert level 0 means clear); 0 = unavailable.
    pub proximity_available: u8,
    pub candidate_index: u32,
    /// Only read proximity metrics when `candidate_index` is nonzero.
    pub alert_level: u8,
    pub horizontal_separation_m: f64,
    pub vertical_separation_m: f64,
    pub total_3d_distance_m: f64,
    pub is_inside_horizontal: u8,
    pub is_inside_vertical: u8,
    pub floor_msl_m: f64,
    pub ceiling_msl_m: f64,
    pub projection_status: AirspaceProjectionStatus,
    pub projected_candidate_index: u32,
    /// First sampled 3D penetration, not just entry into the horizontal footprint.
    pub projected_entry_distance_m: f64,
    pub projected_time_to_entry_s: f64,
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AirspaceLoadStatus {
    Unavailable = 0,
    Loaded = 1,
    Rejected = 2,
}

/// Worker-owned production evaluator. An unsuccessful replacement invalidates the old selection.
#[derive(Default)]
pub struct AirspaceRuntime {
    store: AirspaceStore,
    dataset_generation: u64,
    previous_vertical_presence: Option<(bool, bool)>,
}

impl AirspaceRuntime {
    /// Replace the selection with bytes read from the explicitly configured local file.
    /// Use `None` when no file is selected or it could not be read. No fallback is loaded.
    pub fn replace_openair(&mut self, data: Option<&[u8]>) -> AirspaceLoadStatus {
        self.clear();
        let Some(data) = data else {
            return AirspaceLoadStatus::Unavailable;
        };
        let Some(airspaces) = std::str::from_utf8(data)
            .ok()
            .and_then(parse_configured_openair)
        else {
            return AirspaceLoadStatus::Rejected;
        };
        self.store.replace_airspaces(airspaces);
        AirspaceLoadStatus::Loaded
    }

    pub fn clear(&mut self) {
        self.dataset_generation = self.dataset_generation.wrapping_add(1);
        self.store.clear();
        self.previous_vertical_presence = None;
    }

    /// Returns ID (0), display name (1), or class label (2) for the matching dataset generation.
    pub fn candidate_text(&self, generation: u64, index: u32, field: u8) -> Option<&str> {
        if generation != self.dataset_generation {
            return None;
        }
        let airspace = self.store.airspaces.get(index.checked_sub(1)? as usize)?;
        match field {
            0 => Some(&airspace.id),
            1 => Some(&airspace.name),
            2 => Some(airspace.class.as_str()),
            _ => None,
        }
    }

    pub fn evaluate(&mut self, input: AirspaceRuntimeInput) -> AirspaceRuntimeOutput {
        let mut output = AirspaceRuntimeOutput {
            dataset_generation: self.dataset_generation,
            ..AirspaceRuntimeOutput::default()
        };
        if self.store.airspaces.is_empty() {
            return output;
        }
        // Missing optional inputs stay unresolved. NaN is internal only; bounds that actually
        // depend on one of these values are never used as proximity inputs or reported as valid.
        let qnh = if input.has(AirspaceRuntimeInput::QNH)
            && input.qnh_hpa.is_finite()
            && input.qnh_hpa > 0.0
        {
            input.qnh_hpa
        } else {
            f64::NAN
        };
        let terrain = if input.has(AirspaceRuntimeInput::TERRAIN)
            && input.terrain_elevation_msl.is_finite()
        {
            input.terrain_elevation_msl
        } else {
            f64::NAN
        };
        let altitude = match input.altitude_reference {
            1 => input.altitude_m,
            2 => input.altitude_m + barometric_qnh_altitude_offset_meters(qnh),
            _ => f64::NAN,
        };
        if !input.has(AirspaceRuntimeInput::POSITION | AirspaceRuntimeInput::ALTITUDE)
            || !(-90.0..=90.0).contains(&input.latitude)
            || !(-180.0..=180.0).contains(&input.longitude)
            || !altitude.is_finite()
        {
            self.store.proximity_engine.reset();
            return output;
        }
        // Do not resume a pre-loss hysteresis state after optional reference data returns.
        let presence = (qnh.is_finite(), terrain.is_finite());
        if self.previous_vertical_presence.replace(presence) != Some(presence) {
            self.store.proximity_engine.reset();
        }
        let pos = Coordinate::new(input.latitude, input.longitude);
        let mut best = None;
        let mut unresolved = false;
        for &idx in self.store.rtree.query_radius(pos, 15_000.0) {
            let airspace = &self.store.airspaces[idx];
            if !bounds_resolved(airspace, qnh, terrain) {
                unresolved = true;
                continue;
            }
            let prox = self.store.proximity_engine.update_proximity(
                airspace,
                pos,
                altitude,
                qnh,
                terrain,
                input.timestamp_ms,
            );
            let rank = (prox.alert_level, prox.total_3d_distance_m, idx);
            if best.is_none_or(|(level, distance, index)| {
                rank.0 > level || (rank.0 == level && (rank.1, rank.2) < (distance, index))
            }) {
                best = Some(rank);
                output.candidate_index = idx as u32 + 1;
                output.alert_level = prox.alert_level as u8;
                output.horizontal_separation_m = prox.horizontal_separation_m;
                output.vertical_separation_m = prox.vertical_separation_m;
                output.total_3d_distance_m = prox.total_3d_distance_m;
                output.is_inside_horizontal = prox.is_horizontally_inside.into();
                output.is_inside_vertical = prox.is_vertically_inside.into();
                output.floor_msl_m = prox.floor_msl_m;
                output.ceiling_msl_m = prox.ceiling_msl_m;
            }
        }
        if !unresolved || output.alert_level != 0 {
            output.proximity_available = 1;
        } else {
            output = AirspaceRuntimeOutput {
                dataset_generation: self.dataset_generation,
                ..AirspaceRuntimeOutput::default()
            };
        }
        if input.has(
            AirspaceRuntimeInput::TRACK
                | AirspaceRuntimeInput::GROUNDSPEED
                | AirspaceRuntimeInput::GLIDE,
        ) && (0.0..360.0).contains(&input.track_heading_deg)
            && input.groundspeed_mps.is_finite()
            && input.groundspeed_mps > 0.5
            && input.glide_ratio.is_finite()
            && input.glide_ratio > 1.0
        {
            self.project(input, pos, altitude, qnh, terrain, &mut output);
        }
        output
    }

    fn project(
        &self,
        input: AirspaceRuntimeInput,
        pos: Coordinate,
        altitude: f64,
        qnh: f64,
        terrain: f64,
        output: &mut AirspaceRuntimeOutput,
    ) {
        let intersections = project_glide_slope(
            pos,
            altitude,
            input.groundspeed_mps,
            input.track_heading_deg,
            input.glide_ratio,
            &self.store.airspaces,
            qnh,
            terrain,
            10_000.0,
        );
        let mut unresolved = false;
        let mut first = None;
        for hit in intersections {
            let Some((idx, candidate)) = self
                .store
                .airspaces
                .iter()
                .enumerate()
                .find(|(_, a)| a.id == hit.airspace_id)
            else {
                continue;
            };
            if !bounds_resolved(candidate, qnh, terrain) {
                unresolved = true;
                continue;
            }
            if !hit.will_penetrate {
                continue;
            }
            // The legacy projector reports the horizontal entry. Find the first actual 3D
            // entry with its same 100 m samples, including entry through the ceiling.
            let step = 100.0;
            for i in (hit.entry_distance_m / step) as u32..=(hit.exit_distance_m / step) as u32 {
                let distance = f64::from(i) * step;
                let alt = altitude - distance / input.glide_ratio.clamp(3.0, 15.0);
                if (hit.floor_msl_m..=hit.ceiling_msl_m).contains(&alt)
                    && point_in_polygon(
                        geodesic_destination(pos, distance, input.track_heading_deg.to_radians()),
                        &candidate.polygon,
                    )
                {
                    let entry = (distance, idx);
                    if first.is_none_or(|current| entry < current) {
                        first = Some(entry);
                    }
                    break;
                }
            }
        }
        if let Some((distance, idx)) = first {
            output.projection_status = AirspaceProjectionStatus::Intersection;
            output.projected_candidate_index = idx as u32 + 1;
            output.projected_entry_distance_m = distance;
            output.projected_time_to_entry_s = distance / input.groundspeed_mps;
        } else if !unresolved {
            output.projection_status = AirspaceProjectionStatus::NoIntersection;
        }
    }
}

fn bounds_resolved(airspace: &Airspace, qnh: f64, terrain: f64) -> bool {
    let (floor, ceiling) =
        resolve_airspace_vertical_bounds_meters(airspace.floor, airspace.ceiling, qnh, terrain);
    floor.is_finite()
        && floor <= ceiling
        && (ceiling.is_finite() || airspace.ceiling.is_unlimited())
}

/// The legacy parser recovers from malformed records, silently drops incomplete blocks and
/// defaults missing vertical limits. Production must not turn a partial parse into a clear.
fn parse_configured_openair(text: &str) -> Option<Vec<Airspace>> {
    let text = text.trim_start_matches('\u{feff}');
    let mut normalized = String::new();
    let mut blocks = 0;
    let mut floor = false;
    let mut ceiling = false;
    let mut center = false;
    let mut direction = false;
    for line in text.lines() {
        let line = line.split('*').next()?.trim();
        if line.is_empty() {
            continue;
        }
        let mut fields = line.splitn(2, char::is_whitespace);
        let tag = fields.next()?.to_ascii_uppercase();
        let value = fields.next().unwrap_or_default().trim();
        match tag.as_str() {
            "AC" => {
                if value.is_empty() || (blocks != 0 && !(floor && ceiling)) {
                    return None;
                }
                blocks += 1;
                floor = false;
                ceiling = false;
                center = false;
                direction = false;
            }
            "AL" | "AH" => {
                if blocks == 0 || !valid_limit(value) {
                    return None;
                }
                let seen = if tag == "AL" {
                    &mut floor
                } else {
                    &mut ceiling
                };
                if std::mem::replace(seen, true) {
                    return None;
                }
            }
            "V" if value.to_ascii_uppercase().starts_with("X=") => {
                if blocks == 0 || std::mem::replace(&mut center, true) {
                    return None;
                }
            }
            "V" if value.to_ascii_uppercase().starts_with('D') => {
                if blocks == 0
                    || !matches!(value.to_ascii_uppercase().as_str(), "D=+" | "D=-")
                    || std::mem::replace(&mut direction, true)
                {
                    return None;
                }
            }
            "DC" | "DA" => {
                // Bound radii and angles before calling the legacy geometry compiler.
                let mut values = value.split(',');
                let radius: f64 = values.next()?.trim().parse().ok()?;
                if !center || !(0.0 < radius && radius <= 10_800.0) {
                    return None;
                }
                if tag == "DA" {
                    for _ in 0..2 {
                        let angle: f64 = values.next()?.trim().parse().ok()?;
                        if !(0.0..=360.0).contains(&angle) {
                            return None;
                        }
                    }
                }
                if values.next().is_some() {
                    return None;
                }
            }
            "DB" if !center => return None,
            "DP" | "AN" if blocks == 0 => return None,
            _ => {}
        }
        normalized.push_str(line);
        normalized.push('\n');
        if tag == "AC" {
            normalized.push_str("V D=+\n");
        }
    }
    if blocks == 0 || !(floor && ceiling) {
        return None;
    }
    let result = parse_openair(&normalized);
    if !result.warnings.is_empty()
        || result.airspaces.len() != blocks
        || !result.airspaces.iter().all(|a| {
            a.polygon.len() >= 4
                && a.polygon
                    .iter()
                    .all(|c| c.latitude.is_finite() && c.longitude.is_finite())
                && a.polygon
                    .windows(2)
                    .map(|p| {
                        (p[0].longitude - a.polygon[0].longitude)
                            * (p[1].latitude - a.polygon[0].latitude)
                            - (p[1].longitude - a.polygon[0].longitude)
                                * (p[0].latitude - a.polygon[0].latitude)
                    })
                    .sum::<f64>()
                    .abs()
                    > 0.0
                && !a.floor.is_unlimited()
                && (limit_reference(a.floor) != limit_reference(a.ceiling)
                    || bounds_resolved(a, STANDARD_PRESSURE_HPA, 0.0))
        })
    {
        return None;
    }
    Some(result.airspaces)
}

fn limit_reference(limit: VerticalLimit) -> u8 {
    match limit {
        VerticalLimit::FeetAgl(_) | VerticalLimit::MetersAgl(_) | VerticalLimit::Surface => 1,
        VerticalLimit::FlightLevel(_) => 2,
        _ => 0,
    }
}

fn valid_limit(value: &str) -> bool {
    match parse_vertical_limit(value) {
        Ok(
            VerticalLimit::FeetMsl(n)
            | VerticalLimit::MetersMsl(n)
            | VerticalLimit::FeetAgl(n)
            | VerticalLimit::MetersAgl(n),
        ) => {
            let suffix = value
                .trim_start_matches(|c: char| c.is_ascii_digit() || c == '.')
                .to_ascii_uppercase();
            n.is_finite()
                && matches!(
                    suffix
                        .split_whitespace()
                        .collect::<Vec<_>>()
                        .join(" ")
                        .as_str(),
                    "" | "FT"
                        | "M"
                        | "MSL"
                        | "AMSL"
                        | "ALT"
                        | "AGL"
                        | "FT MSL"
                        | "FT AMSL"
                        | "FT ALT"
                        | "FT AGL"
                        | "M MSL"
                        | "M AMSL"
                        | "M ALT"
                        | "M AGL"
                        | "FTMSL"
                        | "FTAMSL"
                        | "FTALT"
                        | "FTAGL"
                        | "MMSL"
                        | "MAMSL"
                        | "MALT"
                        | "MAGL"
                )
        }
        Ok(_) => true,
        Err(_) => false,
    }
}

// Keep raw pointer handling isolated from the evaluator and the rest of flight_core.
#[allow(unsafe_code)]
mod native {
    use super::{AirspaceLoadStatus, AirspaceRuntime, AirspaceRuntimeInput, AirspaceRuntimeOutput};

    /// Creates an empty evaluator for use by a single serial worker.
    #[unsafe(no_mangle)]
    pub extern "C" fn airspace_runtime_open() -> *mut AirspaceRuntime {
        Box::into_raw(Box::new(AirspaceRuntime::default()))
    }

    /// # Safety
    /// `runtime` must be null or a live handle from `airspace_runtime_open`, not in use elsewhere.
    /// A non-null handle becomes invalid after this call.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn airspace_runtime_close(runtime: *mut AirspaceRuntime) {
        if !runtime.is_null() {
            // SAFETY: The caller transfers the handle back exactly once.
            drop(unsafe { Box::from_raw(runtime) });
        }
    }

    /// Replaces the dataset from UTF-8 bytes; null/zero means missing selection or read failure.
    ///
    /// # Safety
    /// `runtime` must be null or a live handle from `airspace_runtime_open` in exclusive use.
    /// Non-null `data` must point to `len` initialized readable bytes (at most `isize::MAX`),
    /// not aliasing the runtime, and remain valid until this call returns.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn airspace_runtime_replace_openair(
        runtime: *mut AirspaceRuntime,
        data: *const u8,
        len: usize,
    ) -> AirspaceLoadStatus {
        // SAFETY: The caller owns exclusive use of the live handle.
        let Some(runtime) = (unsafe { runtime.as_mut() }) else {
            return AirspaceLoadStatus::Unavailable;
        };
        if len > isize::MAX as usize || (data.is_null() && len != 0) {
            runtime.clear();
            return AirspaceLoadStatus::Rejected;
        }
        // SAFETY: The caller keeps non-null input readable, non-aliasing and live for this call.
        let bytes = (!data.is_null()).then(|| unsafe { std::slice::from_raw_parts(data, len) });
        runtime.replace_openair(bytes)
    }

    /// # Safety
    /// `runtime` must be null or a live handle from `airspace_runtime_open` in exclusive use.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn airspace_runtime_clear(runtime: *mut AirspaceRuntime) {
        // SAFETY: The caller owns exclusive use of the live handle.
        if let Some(runtime) = unsafe { runtime.as_mut() } {
            runtime.clear();
        }
    }

    /// # Safety
    /// `runtime` must be null or a live handle from `airspace_runtime_open` in exclusive use.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn airspace_runtime_evaluate(
        runtime: *mut AirspaceRuntime,
        input: AirspaceRuntimeInput,
    ) -> AirspaceRuntimeOutput {
        // SAFETY: The caller owns exclusive use of the live handle.
        unsafe { runtime.as_mut() }
            .map_or_else(AirspaceRuntimeOutput::default, |r| r.evaluate(input))
    }

    /// Returns required UTF-8 byte length (no terminator), or zero for an invalid identity.
    /// Copies all bytes only if `buffer` is non-null and `capacity` is sufficient.
    ///
    /// # Safety
    /// `runtime` must be null or a live handle from `airspace_runtime_open`, not being mutated.
    /// Non-null `buffer` must be writable for `capacity` bytes and not alias runtime memory.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn airspace_runtime_candidate_text(
        runtime: *const AirspaceRuntime,
        generation: u64,
        index: u32,
        field: u8,
        buffer: *mut u8,
        capacity: usize,
    ) -> usize {
        // SAFETY: The caller keeps the runtime live and unmutated for this call.
        let Some(text) =
            (unsafe { runtime.as_ref() }).and_then(|r| r.candidate_text(generation, index, field))
        else {
            return 0;
        };
        if !buffer.is_null() && capacity >= text.len() {
            // SAFETY: The destination is writable and non-overlapping per the caller contract.
            unsafe { std::ptr::copy_nonoverlapping(text.as_ptr(), buffer, text.len()) };
        }
        text.len()
    }
}

pub use native::{
    airspace_runtime_candidate_text, airspace_runtime_clear, airspace_runtime_close,
    airspace_runtime_evaluate, airspace_runtime_open, airspace_runtime_replace_openair,
};

#[cfg(test)]
mod tests {
    use super::*;

    const NEARBY_OPENAIR: &str = "\
AC R
AN Nearby West
AL 100 M MSL
AH 1000 M MSL
DP -0.01 -0.02
DP -0.01 -0.003
DP 0.01 -0.003
DP 0.01 -0.02
";
    const AHEAD_OPENAIR: &str = "\
AC CTR
AN Ahead East
AL 100 M MSL
AH 1000 M MSL
DP -0.01 0.012
DP -0.01 0.026
DP 0.01 0.026
DP 0.01 0.012
";

    const TERRAIN_OPENAIR: &str = "\
AC R
AN Terrain Boundary
AL GND
AH 1000 M AGL
DP -0.01 -0.007
DP -0.01 0.007
DP 0.01 0.007
DP 0.01 -0.007
";

    fn runtime_input() -> AirspaceRuntimeInput {
        AirspaceRuntimeInput {
            // At (0, 0), just east of Nearby West and heading toward Ahead East.
            altitude_m: 800.0,
            altitude_reference: 1,
            track_heading_deg: 90.0,
            groundspeed_mps: 10.0,
            glide_ratio: 10.0,
            present: AirspaceRuntimeInput::POSITION
                | AirspaceRuntimeInput::ALTITUDE
                | AirspaceRuntimeInput::TRACK
                | AirspaceRuntimeInput::GROUNDSPEED
                | AirspaceRuntimeInput::GLIDE,
            ..AirspaceRuntimeInput::default()
        }
    }

    fn assert_runtime_unavailable(output: AirspaceRuntimeOutput) {
        assert_eq!(output.proximity_available, 0, "{output:?}");
        assert_eq!(output.alert_level, AlertLevel::None as u8);
        assert_eq!(output.candidate_index, 0);
        assert_eq!(
            output.projection_status,
            AirspaceProjectionStatus::Unavailable
        );
        assert_eq!(output.projected_candidate_index, 0);
    }

    #[test]
    fn runtime_replacement_and_clear_invalidate_candidate_generation() {
        let mut runtime = AirspaceRuntime::default();
        let input = runtime_input();
        assert_runtime_unavailable(runtime.evaluate(input));

        assert_eq!(
            runtime.replace_openair(Some(NEARBY_OPENAIR.as_bytes())),
            AirspaceLoadStatus::Loaded
        );
        let old = runtime.evaluate(input);
        assert_eq!(old.proximity_available, 1);
        assert_eq!(old.alert_level, AlertLevel::Level2Warning as u8);
        assert_eq!(old.candidate_index, 1);
        assert_eq!(
            runtime.candidate_text(old.dataset_generation, old.candidate_index, 1),
            Some("Nearby West")
        );

        assert_eq!(
            runtime.replace_openair(Some(AHEAD_OPENAIR.as_bytes())),
            AirspaceLoadStatus::Loaded
        );
        let new = runtime.evaluate(input);
        assert_eq!(new.proximity_available, 1);
        assert_eq!(new.alert_level, AlertLevel::None as u8);
        assert_ne!(new.dataset_generation, old.dataset_generation);
        assert_eq!(new.candidate_index, old.candidate_index);
        assert_eq!(
            runtime.candidate_text(old.dataset_generation, old.candidate_index, 1),
            None
        );
        assert_eq!(
            runtime.candidate_text(new.dataset_generation, new.candidate_index, 1),
            Some("Ahead East")
        );

        runtime.clear();
        let cleared = runtime.evaluate(input);
        assert_runtime_unavailable(cleared);
        assert_ne!(cleared.dataset_generation, new.dataset_generation);
        assert_eq!(
            runtime.candidate_text(new.dataset_generation, new.candidate_index, 1),
            None
        );
    }

    #[test]
    fn runtime_missing_or_malformed_selection_invalidates_loaded_dataset() {
        // A valid first record must not hide a second record with malformed geometry.
        let malformed =
            format!("{NEARBY_OPENAIR}AC R\nAN Broken\nAL 100 M MSL\nAH 1000 M MSL\nDP invalid\n");
        let mut runtime = AirspaceRuntime::default();
        let input = runtime_input();
        for (replacement, expected) in [
            (None, AirspaceLoadStatus::Unavailable),
            (Some(malformed.as_bytes()), AirspaceLoadStatus::Rejected),
        ] {
            assert_eq!(
                runtime.replace_openair(Some(NEARBY_OPENAIR.as_bytes())),
                AirspaceLoadStatus::Loaded
            );
            let old = runtime.evaluate(input);
            assert_eq!(old.proximity_available, 1);
            assert_ne!(old.candidate_index, 0);

            assert_eq!(runtime.replace_openair(replacement), expected);
            let unavailable = runtime.evaluate(input);
            assert_runtime_unavailable(unavailable);
            assert_ne!(unavailable.dataset_generation, old.dataset_generation);
            assert_eq!(
                runtime.candidate_text(old.dataset_generation, old.candidate_index, 1),
                None
            );
        }
    }

    #[test]
    fn runtime_normalizes_pressure_altitude_but_leaves_msl_unchanged() {
        let mut runtime = AirspaceRuntime::default();
        assert_eq!(
            runtime.replace_openair(Some(NEARBY_OPENAIR.as_bytes())),
            AirspaceLoadStatus::Loaded
        );
        let input = runtime_input();
        let pressure = AirspaceRuntimeInput {
            longitude: -0.01,
            altitude_m: 970.0,
            altitude_reference: 2,
            qnh_hpa: 1023.0,
            present: input.present | AirspaceRuntimeInput::QNH,
            ..input
        };
        let converted = runtime.evaluate(pressure);
        assert_eq!(converted.proximity_available, 1);
        assert_eq!(converted.alert_level, AlertLevel::Level2Warning as u8);
        assert_eq!(converted.is_inside_vertical, 0);
        // 970 + (1023 - 1013.25) * 8.43 = 1052.1925 m MSL, above the 1000 m ceiling.
        assert!((converted.vertical_separation_m - 52.1925).abs() < 1e-6);

        let msl = AirspaceRuntimeInput {
            altitude_reference: 1,
            ..pressure
        };
        let msl_without_qnh = AirspaceRuntimeInput {
            present: msl.present & !AirspaceRuntimeInput::QNH,
            ..msl
        };
        for input in [msl, msl_without_qnh] {
            let output = runtime.evaluate(input);
            assert_eq!(output.proximity_available, 1);
            assert_eq!(output.alert_level, AlertLevel::Level3Violation as u8);
            assert_eq!(output.is_inside_vertical, 1);
        }

        for input in [
            AirspaceRuntimeInput {
                altitude_reference: 0,
                ..msl
            },
            AirspaceRuntimeInput {
                present: msl.present & !AirspaceRuntimeInput::ALTITUDE,
                ..msl
            },
            AirspaceRuntimeInput {
                present: pressure.present & !AirspaceRuntimeInput::QNH,
                ..pressure
            },
            AirspaceRuntimeInput {
                qnh_hpa: 0.0,
                ..pressure
            },
        ] {
            assert_runtime_unavailable(runtime.evaluate(input));
        }
    }

    #[test]
    fn runtime_resolves_flight_level_limits_only_with_qnh() {
        let dataset = NEARBY_OPENAIR
            .replace("AL 100 M MSL", "AL FL 025")
            .replace("AH 1000 M MSL", "AH FL 100");
        let mut runtime = AirspaceRuntime::default();
        assert_eq!(
            runtime.replace_openair(Some(dataset.as_bytes())),
            AirspaceLoadStatus::Loaded
        );
        let input = runtime_input();
        let with_qnh = AirspaceRuntimeInput {
            longitude: -0.01,
            qnh_hpa: 1023.0,
            present: input.present | AirspaceRuntimeInput::QNH,
            ..input
        };
        let adjusted = runtime.evaluate(with_qnh);
        assert_eq!(adjusted.proximity_available, 1);
        assert_eq!(adjusted.alert_level, AlertLevel::Level2Warning as u8);
        // The aircraft is at 800 m MSL; both FL limits shift up by 82.1925 m.
        assert!((adjusted.floor_msl_m - 844.1925).abs() < 1e-6);
        assert!((adjusted.ceiling_msl_m - 3130.1925).abs() < 1e-6);
        assert!((adjusted.vertical_separation_m - 44.1925).abs() < 1e-6);

        let standard = runtime.evaluate(AirspaceRuntimeInput {
            qnh_hpa: 1013.25,
            ..with_qnh
        });
        assert_eq!(standard.proximity_available, 1);
        assert_eq!(standard.alert_level, AlertLevel::Level3Violation as u8);
        assert_runtime_unavailable(runtime.evaluate(AirspaceRuntimeInput {
            present: input.present,
            ..with_qnh
        }));
    }

    #[test]
    fn runtime_distinguishes_zero_terrain_from_unresolved_floor_or_ceiling() {
        let input = runtime_input();
        let zero_terrain = AirspaceRuntimeInput {
            terrain_elevation_msl: 0.0,
            present: input.present | AirspaceRuntimeInput::TERRAIN,
            ..input
        };
        // Exercise each terrain-dependent limit with the other limit fixed in MSL.
        for dataset in [
            TERRAIN_OPENAIR.replace("AH 1000 M AGL", "AH 1000 M MSL"),
            TERRAIN_OPENAIR.replace("AL GND", "AL 0 M MSL"),
        ] {
            let mut runtime = AirspaceRuntime::default();
            assert_eq!(
                runtime.replace_openair(Some(dataset.as_bytes())),
                AirspaceLoadStatus::Loaded
            );
            let resolved = runtime.evaluate(zero_terrain);
            assert_eq!(resolved.proximity_available, 1);
            assert_eq!(resolved.alert_level, AlertLevel::Level3Violation as u8);
            assert_eq!(resolved.floor_msl_m, 0.0);
            assert_eq!(resolved.ceiling_msl_m, 1000.0);
            assert_eq!(
                resolved.projection_status,
                AirspaceProjectionStatus::Intersection
            );
            // Same numeric elevation, but the terrain presence bit is absent.
            assert_runtime_unavailable(runtime.evaluate(input));
        }
    }

    #[test]
    fn runtime_mixed_dataset_reports_resolved_warning_without_claiming_clear() {
        let dataset = format!("{TERRAIN_OPENAIR}{NEARBY_OPENAIR}");
        let mut runtime = AirspaceRuntime::default();
        assert_eq!(
            runtime.replace_openair(Some(dataset.as_bytes())),
            AirspaceLoadStatus::Loaded
        );
        let input = runtime_input();
        // Nearby West is clear at 1200 m, but Terrain Boundary cannot be assessed.
        assert_runtime_unavailable(runtime.evaluate(AirspaceRuntimeInput {
            altitude_m: 1200.0,
            ..input
        }));

        // At 800 m, Nearby West can warn independently. Treating terrain as zero
        // would incorrectly rank Terrain Boundary first as a violation.
        let warning = runtime.evaluate(input);
        assert_eq!(warning.proximity_available, 1);
        assert_eq!(warning.alert_level, AlertLevel::Level2Warning as u8);
        assert_eq!(
            runtime.candidate_text(warning.dataset_generation, warning.candidate_index, 1),
            Some("Nearby West")
        );
    }

    #[test]
    fn runtime_reports_current_and_projected_identity_independently() {
        let dataset = format!("{AHEAD_OPENAIR}{NEARBY_OPENAIR}");
        let mut runtime = AirspaceRuntime::default();
        assert_eq!(
            runtime.replace_openair(Some(dataset.as_bytes())),
            AirspaceLoadStatus::Loaded
        );
        let input = runtime_input();
        let hit = runtime.evaluate(input);
        assert_eq!(hit.proximity_available, 1);
        assert_eq!(hit.alert_level, AlertLevel::Level2Warning as u8);
        assert_eq!(
            hit.projection_status,
            AirspaceProjectionStatus::Intersection
        );
        assert_ne!(hit.candidate_index, hit.projected_candidate_index);
        let current_text =
            |field| runtime.candidate_text(hit.dataset_generation, hit.candidate_index, field);
        assert_eq!(current_text(0), Some("nearby_west-2"));
        assert_eq!(current_text(1), Some("Nearby West"));
        assert_eq!(current_text(2), Some("Restricted"));
        assert_eq!(
            runtime.candidate_text(hit.dataset_generation, hit.projected_candidate_index, 1),
            Some("Ahead East")
        );
        assert!((1_300.0..1_500.0).contains(&hit.projected_entry_distance_m));
        let expected_time = hit.projected_entry_distance_m / input.groundspeed_mps;
        assert!((hit.projected_time_to_entry_s - expected_time).abs() < 1e-6);

        let miss = AirspaceRuntimeInput {
            track_heading_deg: 0.0,
            ..input
        };
        // Retain usable numeric values to check that each presence bit gates projection.
        let without = |bit: u32| AirspaceRuntimeInput {
            present: input.present & !bit,
            ..input
        };
        let unusable_glide = AirspaceRuntimeInput {
            glide_ratio: 1.0,
            ..input
        };
        for (input, expected) in [
            (miss, AirspaceProjectionStatus::NoIntersection),
            (
                without(AirspaceRuntimeInput::TRACK),
                AirspaceProjectionStatus::Unavailable,
            ),
            (
                without(AirspaceRuntimeInput::GROUNDSPEED),
                AirspaceProjectionStatus::Unavailable,
            ),
            (
                without(AirspaceRuntimeInput::GLIDE),
                AirspaceProjectionStatus::Unavailable,
            ),
            (unusable_glide, AirspaceProjectionStatus::Unavailable),
        ] {
            let output = runtime.evaluate(input);
            assert_eq!(output.projection_status, expected);
            assert_eq!(output.projected_candidate_index, 0);
            assert_eq!(output.proximity_available, 1);
            assert_eq!(output.candidate_index, hit.candidate_index);
            assert_eq!(output.alert_level, hit.alert_level);
        }
    }

    #[test]
    fn test_ffi_lifecycle_and_evaluation() {
        assert_eq!(airspace_init_store(), 1);
        let count = airspace_load_dach_fixture();
        assert_eq!(count, 7);
        assert_eq!(airspace_count(), 7);

        // Aircraft inside Innsbruck CTR (lat 47.233 to 47.300, lon 11.166 to 11.583)
        let input = AirspaceEvaluationInput {
            latitude: 47.26,
            longitude: 11.25,
            altitude_msl: 800.0,
            groundspeed_mps: 12.0,
            track_heading_deg: 90.0,
            glide_ratio: 8.0,
            qnh_hpa: 1013.25,
            terrain_elevation_msl: 580.0,
            timestamp_ms: 1000,
        };

        let output = airspace_evaluate(input);
        assert_eq!(output.alert_level, 3); // Violation
        assert_eq!(output.is_inside_horizontal, 1);
        assert_eq!(output.is_inside_vertical, 1);

        assert_eq!(airspace_clear_store(), 0);
        assert_eq!(airspace_count(), 0);
    }
}
