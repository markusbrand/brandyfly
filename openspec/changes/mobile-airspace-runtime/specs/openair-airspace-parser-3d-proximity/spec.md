# Mobile airspace runtime delta

## ADDED Requirements

### Requirement: Offline mobile airspace evaluation uses configured data
On supported Android and iOS builds, the mobile runtime SHALL load configured local OpenAir data and evaluate it with the flight core without internet access. Only successful evaluation against a valid loaded dataset SHALL produce a clear result. Missing, rejected, or inaccessible data and evaluator failures SHALL be reported as unavailable, not clear.

#### Scenario: Configured dataset evaluates without internet
- **WHEN** a locally configured OpenAir dataset is loaded and valid active telemetry arrives on Android or iOS with network access disabled
- **THEN** the runtime reports the highest applicable 3D proximity result for that dataset, including clear when no alert applies
- **AND** the cockpit uses the evaluated airspace's identity and severity for its visual and audio warnings.

#### Scenario: Production engine or dataset is unavailable
- **WHEN** the evaluator cannot initialize, rejects the dataset, or fails to deliver a result for the active inputs
- **THEN** the app shows airspace evaluation as unavailable, suppresses warning output from that failed evaluation, and preserves navigation and flight instruments.

### Requirement: Mobile warnings use the active telemetry handoff
Mobile airspace evaluation SHALL consume the active telemetry handoff and SHALL NOT substitute coordinates, barometric altitude, or an unknown vertical reference. Loss of required inputs or a change of live/replay session SHALL invalidate pending results and current warnings. Missing terrain SHALL NOT be substituted with sea level to produce a terrain-dependent warning.

#### Scenario: Sensor loss or replay exit during an evaluation
- **WHEN** the position or altitude becomes unavailable, or replay exits while its evaluation is pending
- **THEN** the old result cannot update the current warning, audio or profile
- **AND** the next evaluation uses only eligible inputs for the new active state.

#### Scenario: Missing terrain near an AGL boundary
- **WHEN** a candidate's vertical limits depend on terrain elevation that is not available
- **THEN** the unresolved candidate does not produce a warning or a definitive clear result based on guessed elevation
- **AND** independently resolvable candidates can still report valid alerts.

### Requirement: Projection requires usable motion and glide inputs
The mobile runtime SHALL distinguish unavailable projection from an evaluated path with no intersection. Missing track, groundspeed, or a usable glide estimate SHALL suppress glide-path prediction without suppressing valid current 3D proximity results.

#### Scenario: Pressure and fix are usable but glide is missing
- **WHEN** the active position and altitude are valid and no usable glide estimate is available
- **THEN** the app continues evaluating current proximity without rendering an inferred path or a projected warning.

#### Scenario: Usable projection intersects a configured boundary
- **WHEN** the active inputs include usable track, groundspeed and glide estimate and the evaluated path intersects a configured boundary
- **THEN** the cockpit exposes the projected intersection and time to entry independently of current proximity.

### Requirement: Mobile evaluation stays off the cockpit rendering thread
With eligible changing inputs, mobile proximity and projection SHALL run off the UI thread at 1–2 Hz. Processing SHALL be bounded and SHALL NOT queue work for every sensor event. Display and audio SHALL consume only the latest valid results for the active flight state.

#### Scenario: Sensor events arrive faster than evaluations finish
- **WHEN** live or replay telemetry arrives faster than the evaluator can consume it
- **THEN** pending input is replaced by the latest eligible input instead of accumulating evaluations
- **AND** the cockpit remains responsive without waiting for the evaluator.
