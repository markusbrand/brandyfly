# Thermal assistant test inputs delta

## MODIFIED Requirements

### Requirement: Simulated wind drift in synthetic telemetry
The automated thermal-assistant fixture SHALL apply a configurable wind vector (default 0 km/h) to its ground track so simulated thermals drift with the wind, and SHALL NOT emit fabricated wind fields in its telemetry samples. The fixture SHALL NOT be exposed as an app telemetry provider.

#### Scenario: Mock thermal with wind
- **WHEN** the automated fixture flies the thermal-climb manoeuvre with a configured wind of 20 km/h from 270°
- **THEN** the ground track SHALL drift east by approximately 5.6 m/s
- **AND** after 2 complete turns the thermal assistant SHALL estimate the wind within ±10° and ±4 km/h of the configured value
