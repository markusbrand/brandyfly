# live-sensor-acquisition Specification

## Purpose
Defines how BrandyFly starts real sensor collection, reconnects to known Bluetooth varios, and selects usable live readings without waiting for an accessory.

## Requirements

### Requirement: Live acquisition on foreground startup
BrandyFly SHALL start in live mode and begin acquiring available phone location and barometer readings without waiting for Bluetooth or internet access. It SHALL request needed while-in-use location permission when requestable and resume eligible acquisition when permission or system availability changes.

#### Scenario: Offline startup with a known vario out of range
- **WHEN** BrandyFly opens offline with phone sensors available and the last selected vario out of range
- **THEN** the phone readings reach the live cockpit while accessory reconnection is still pending.

#### Scenario: Permission granted after startup
- **WHEN** the pilot grants a previously missing location permission and returns to BrandyFly
- **THEN** acquisition starts without an app restart and the first fresh valid fix is used.

### Requirement: Automatic reconnection to known supported varios
BrandyFly SHALL attempt the last explicitly selected supported vario first, followed by other supported varios previously connected successfully in BrandyFly, newest successful connection first. Attempts SHALL be bounded and non-blocking. Automatic fallbacks SHALL NOT overwrite the explicit preference or pair with unknown devices. Device preference and connection history SHALL be stored locally.

#### Scenario: Preferred vario is available
- **WHEN** the last explicitly selected vario connects and produces usable telemetry
- **THEN** it is used without attempting another known vario.

#### Scenario: Preferred vario is unavailable or gives no usable readings
- **WHEN** the preferred vario is out of range, errors, or supplies no fresh usable readings within the connection attempt window
- **THEN** the app tries the next previously successful supported vario
- **AND** if none is usable, phone sensors remain the live source.

#### Scenario: Bluetooth becomes unavailable or returns
- **WHEN** Bluetooth is disabled or access is denied
- **THEN** the phone remains usable without busy retries
- **AND WHEN** Bluetooth access returns in the foreground, the app retries eligible known devices without an app restart.

#### Scenario: Unfamiliar or unsupported accessory
- **WHEN** an accessory has never connected in BrandyFly and was not explicitly selected, or is unsupported on the current platform
- **THEN** it is not automatically connected, and an explicitly selected unsupported accessory is reported as unsupported.

### Requirement: Fresh readings selected independently by sensor domain
BrandyFly SHALL prefer fresh, valid readings from the selected external vario for each of the location and barometric/vario domains independently. It SHALL use fresh, valid phone readings where external data is absent, invalid, or stale. If neither source is usable, the domain SHALL be unavailable; samples from one domain SHALL NOT refresh another domain.

#### Scenario: Vario supplies climb rate but no position
- **WHEN** the external vario delivers valid climb-rate samples and the phone has a valid fix
- **THEN** BrandyFly uses external climb rate and phone location without inventing pressure or barometric altitude from climb rate alone.

#### Scenario: Vario interrupts during use
- **WHEN** the external link disconnects or an external domain crosses the configured freshness limit
- **THEN** BrandyFly stops treating the affected external data as current, immediately uses eligible phone data if present, and otherwise marks the domain unavailable
- **AND** while no usable external vario remains, the reconnect order is retried in the foreground.

#### Scenario: One domain stops while the other continues
- **WHEN** valid pressure or climb-rate events continue after the last location fix becomes stale
- **THEN** the barometric/vario domain remains usable and location is unavailable unless another source has a fresh fix.

### Requirement: Preserve live altitude references
BrandyFly SHALL preserve the reference and source of selected altitude readings, including when a reference is unknown. A numeric altitude alone SHALL NOT make it usable for calculations that compare it to a different altitude. Lack of a compatible reference SHALL NOT suppress independently usable position, measured climb, or vario audio.

#### Scenario: Phone reports standard pressure altitude
- **WHEN** the phone reports barometric altitude referenced to standard pressure (1013.25 hPa)
- **THEN** the system preserves it as pressure altitude, not as terrain-referenced elevation or calibrated altitude above mean sea level.

#### Scenario: Accessory reports altitude without a verified reference
- **WHEN** the selected accessory reports altitude with no verified reference
- **THEN** the handoff preserves the measurement and its unknown reference without assigning a datum or assuming compatibility with a replacement source.

#### Scenario: Measured climb remains usable through handover
- **WHEN** a handover changes the selected altitude reference but fresh measured climb remains available
- **THEN** the vario indication and audio continue to use measured climb without treating the altitude step as climb or sink.
