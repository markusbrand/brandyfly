# flight-time-and-rtl-instruments Specification

## Purpose
Computes real-time flight duration and return-to-launch navigation telemetry (distance, bearing, required glide ratio, and launch altitude margin), providing pilots with dedicated cockpit flight clock and return glide instruments.

## Requirements

### Requirement: Flight Duration and Takeoff Time Tracking
The telemetry subsystem SHALL calculate elapsed airborne flight duration from the confirmed takeoff timestamp to the current telemetry timestamp, updating at least once per second, and preserve the initial takeoff timestamp throughout active tracking and replay.

#### Scenario: Elapsed duration during active flight
- **WHEN** flight tracking detects a confirmed takeoff or replay progresses past takeoff
- **THEN** the system SHALL compute elapsed flight duration as `current_time - takeoff_time` formatted as `hh:mm:ss` or `mm:ss` with zero drift.

#### Scenario: Pre-takeoff standby state
- **WHEN** the flight state is in pre-takeoff ground standby
- **THEN** elapsed flight duration SHALL indicate `00:00` or `--:--` and takeoff time SHALL be represented as standby.

#### Scenario: Flight replay duration synchronization
- **WHEN** an IGC flight recording is replayed
- **THEN** the telemetry system SHALL derive takeoff time from the initial flight point and synchronize elapsed duration to the active playback index timestamp.

#### Scenario: Stale telemetry or gap handling
- **WHEN** incoming GPS or telemetry packets are flagged as stale or cease for more than 5 seconds
- **THEN** the flight clock SHALL freeze elapsed duration progression and display a visual stale indicator until fresh telemetry arrives.

### Requirement: Return to Launch Navigation Calculation
The telemetry subsystem SHALL compute distance and true bearing to the confirmed launch location from a usable position. In live mode it SHALL compute altitude margin and required glide only when current and takeoff altitudes have known, compatible vertical references. Recorded replay SHALL retain its existing calculations from recorded points.

#### Scenario: In-flight return glide calculation
- **WHEN** the aircraft is airborne at an altitude higher than the takeoff point, the altitudes are comparable, and the aircraft is at a non-zero distance from launch
- **THEN** required glide ratio SHALL be computed as `horizontal_distance / (current_altitude - takeoff_altitude)` and bearing SHALL reflect the true heading from the pilot to launch.

#### Scenario: Below launch altitude safety fallback
- **WHEN** comparable altitude inputs show that the aircraft is below takeoff elevation
- **THEN** required glide ratio SHALL display `---` and the altitude margin SHALL display the negative deficit (e.g. `-120 m`) without throwing a divide-by-zero error.

#### Scenario: At or adjacent to launch position
- **WHEN** the aircraft is within 15 meters horizontal distance of launch
- **THEN** required glide ratio SHALL display `---` and distance SHALL indicate `0 m`.

#### Scenario: Pre-takeoff or uninitialized launch location
- **WHEN** no confirmed takeoff position has been recorded
- **THEN** all return-to-launch fields SHALL render as unavailable (`---`) until takeoff is confirmed.

#### Scenario: Live altitude reference unavailable after handover
- **WHEN** a live altitude is missing or stale, or the selected source's altitude cannot be compared to the takeoff altitude (for example a handover from a SkyDrop with an unverified reference to standard phone pressure altitude)
- **THEN** the altitude margin and required glide SHALL be unavailable, with no retained margin or deficit from the previous source
- **AND** distance and bearing SHALL remain available from the fresh position where geometrically defined, without resetting takeoff or the active recording.

#### Scenario: Comparable live altitude returns
- **WHEN** fresh altitude becomes available again on a known reference compatible with the original takeoff altitude
- **THEN** altitude margin and required glide SHALL resume where defined, using the original takeoff altitude and the current measurement.

### Requirement: Flight Time Cockpit Instrument Widget
The application SHALL provide a placeable `flightTime` instrument widget displaying elapsed flight duration, current local clock time, and takeoff timestamp across responsive size tiers on the 16x32 virtual grid.

#### Scenario: Regular tier presentation
- **WHEN** `flightTime` is rendered in regular size tier
- **THEN** it SHALL display the elapsed flight duration prominently with primary emphasis, alongside secondary readouts for local clock time and takeoff timestamp.

#### Scenario: Compact tier presentation
- **WHEN** `flightTime` is rendered in compact size tier
- **THEN** it SHALL display the elapsed flight duration alongside a `FLIGHT TIME` label or current time.

#### Scenario: Tiny tier presentation
- **WHEN** `flightTime` is rendered in tiny size tier
- **THEN** it SHALL render the elapsed duration digits scaled to fit the slot without labels or secondary clocks.

#### Scenario: Pre-takeoff visual indication
- **WHEN** the aircraft is awaiting takeoff on the ground
- **THEN** the widget SHALL display `00:00` with a subtle standby badge while showing the current local clock time.

### Requirement: Return to Launch Cockpit Instrument Widget
The application SHALL provide a placeable `returnGlide` instrument widget displaying distance to launch, required glide ratio, altitude margin above launch, and directional bearing back to launch across responsive size tiers.

#### Scenario: Standard return glide presentation in regular tier
- **WHEN** `returnGlide` renders in regular size tier while airborne above launch
- **THEN** it SHALL display the required glide ratio (e.g. `L/D 6.2`), distance to launch (e.g. `4.8 km`), altitude margin above takeoff (e.g. `+450 m`), and a directional bearing indicator pointing toward launch.

#### Scenario: Sinking below launch presentation
- **WHEN** `returnGlide` renders while the aircraft is below launch elevation
- **THEN** it SHALL display the negative altitude deficit in prominent warning styling and replace required glide ratio with `---`.

#### Scenario: Compact and tiny tier scaling
- **WHEN** `returnGlide` renders in compact or tiny tier
- **THEN** it SHALL prioritize required glide ratio and distance to launch, omitting secondary margin and bearing details in tiny tier.

#### Scenario: Standby mode before takeoff
- **WHEN** `returnGlide` renders prior to takeoff confirmation
- **THEN** it SHALL display `RTL` with `---` indicators indicating launch position will be set on takeoff.
