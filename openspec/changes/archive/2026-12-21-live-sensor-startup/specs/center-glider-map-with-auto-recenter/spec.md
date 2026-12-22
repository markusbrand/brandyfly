# Glider map centering delta

## ADDED Requirements

### Requirement: Initial live centering requires a valid fix
At live startup and on return from replay, BrandyFly SHALL center and follow the pilot once a fresh valid live fix is available, even if the barometric/vario domain is unavailable. Before that fix, it SHALL permit map browsing without a live pilot marker. Loss of a usable fix SHALL NOT present a stale or fabricated position as current.

#### Scenario: First fix arrives without a barometer
- **WHEN** the app launches with no fix and later receives a fresh valid fix while the barometer remains unavailable
- **THEN** the pilot marker appears and the map automatically follows it at its orientation anchor
- **AND** ordinary pan and recenter behavior applies thereafter.

#### Scenario: Fix becomes stale while the map is following
- **WHEN** a valid fix is no longer available from any active source
- **THEN** the map remains browsable and does not display a live marker at stale or placeholder coordinates.

## MODIFIED Requirements

### Requirement: Continuous Glider Centering
The application SHALL keep the paraglider position marker anchored at the target screen position as flight telemetry coordinates update, moving the camera continuously at display frame rate between fixes rather than in one step per fix.

#### Scenario: Telemetry coordinate stream update
- **WHEN** valid live coordinates or recorded replay positions arrive
- **AND** the map is center-locked
- **THEN** the map moves its camera so that the glider marker remains anchored at the designated screen coordinates.
- **AND** the camera follows the smoothed pilot position on every rendered frame, without a visible step when a fix arrives.

#### Scenario: In-flight zoom adjustments
- **WHEN** the pilot zooms in or out using the HUD buttons or pinch gestures while centered
- **THEN** the map zooms relative to the glider anchor position rather than drifting away.
