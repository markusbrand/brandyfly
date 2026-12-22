# Simulation overlay retirement

## REMOVED Requirements

### Requirement: Free-Floating Overlay Repositioning
**Reason**: The app no longer exposes a procedural simulation controller.
**Migration**: Use the recorded flight replay overlay; its drag behavior remains specified in `flight-tracking-logbook-and-replay`.

### Requirement: Viewport and Safe Area Boundary Clamping
**Reason**: The simulation controller is removed.
**Migration**: Keep safe-area clamping for the replay and recording overlays under `flight-tracking-logbook-and-replay`.

### Requirement: Interaction Precedence for Child Controls
**Reason**: There are no procedural scenario controls in the cockpit.
**Migration**: Use the recorded flight replay controls; preserve existing interaction behavior for shared cockpit overlays.
