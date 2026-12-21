# Return-to-launch altitude reference delta

## MODIFIED Requirements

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
