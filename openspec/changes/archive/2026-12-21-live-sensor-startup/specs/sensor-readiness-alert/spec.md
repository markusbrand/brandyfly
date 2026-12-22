# Sensor readiness delta

## ADDED Requirements

### Requirement: Actionable live sensor status and unavailable values
The live alert liner SHALL identify each unavailable required domain and distinguish known missing hardware, disabled location services, denied location permission, a pending initial fix or sample, and interrupted or stale data when the cause is known. Instruments SHALL display unavailable values without substituting generated or idle numbers.

#### Scenario: Phone has no barometer and GPS is acquiring
- **WHEN** a phone without a barometer opens BrandyFly with location enabled but no initial fix and no usable external vario
- **THEN** the liner reports the missing barometer/vario and that GPS is waiting for a fix
- **AND** unavailable flight instruments display an unavailable state rather than a numeric placeholder.

#### Scenario: Location is denied but a vario still supplies climb
- **WHEN** location permission is denied and no external fix is available, but a fresh external climb rate is present
- **THEN** the liner identifies the location permission issue and offers a route to resolve it
- **AND** the climb indication remains available while location-dependent values do not.

#### Scenario: External loss with a usable phone barometer
- **WHEN** an external vario disconnects but a fresh phone reading still satisfies the barometric/vario domain
- **THEN** no missing-barometer warning is shown merely because Bluetooth disconnected.

### Requirement: Live alert suppressed only during recorded flight replay
The live insufficient-sensor alert SHALL be hidden while a recorded flight replay session is active, including while paused. Exiting replay SHALL immediately re-evaluate live readiness from current live data without counting replay samples.

#### Scenario: Recorded flight replay with unavailable live sensors
- **WHEN** the pilot opens a recorded flight for replay while live sensors are insufficient
- **THEN** the liner stays hidden during replay, including when paused
- **AND WHEN** the pilot exits replay and the sensors are still insufficient, the liner immediately reappears.

## REMOVED Requirements

### Requirement: Suppression During Mock Flight and IGC Replay Modes
**Reason**: The app no longer has a mock flight mode.
**Migration**: Use the recorded flight replay suppression requirement above.
