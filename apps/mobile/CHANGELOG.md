# Changelog

## [0.18.1](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.18.0...brandyfly-v0.18.1) (2026-12-22)


### Bug Fixes

* **ci:** float local brandyfly_native path dependency ([#294](https://github.com/markusbrand/brandyfly/issues/294)) ([0928529](https://github.com/markusbrand/brandyfly/commit/09285292004cdb5bd1228e5a8e2b56a72ba0fb53))

## [0.18.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.17.3...brandyfly-v0.18.0) (2026-12-22)


### Features

* **mobile,native:** persistent insufficient-sensor alert liner ([#287](https://github.com/markusbrand/brandyfly/issues/287)) ([5b2c2ab](https://github.com/markusbrand/brandyfly/commit/5b2c2ab0856c4ebd3708ada0eafeb423645024b4))
* **sensors:** live sensor startup and replay-only cockpit ([#292](https://github.com/markusbrand/brandyfly/issues/292)) ([a354add](https://github.com/markusbrand/brandyfly/commit/a354addc0a3c76b2d57eea7cc135359c0eaab0b8))

## [0.17.3](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.17.2...brandyfly-v0.17.3) (2026-11-14)


### Bug Fixes

* **mobile,map-pipeline:** fix Android release R8 MapLibre crash and offline region PMTiles downloads ([#285](https://github.com/markusbrand/brandyfly/issues/285)) ([0cec0c6](https://github.com/markusbrand/brandyfly/commit/0cec0c61873b36f84a53c2586de539447629e9c2))

## [0.17.2](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.17.1...brandyfly-v0.17.2) (2026-10-23)


### Performance Improvements

* **mobile:** optimize telemetry hot-path, airspace side-cut queries, and overlay blur ([#280](https://github.com/markusbrand/brandyfly/issues/280)) ([aebb029](https://github.com/markusbrand/brandyfly/commit/aebb029c6fd8064de8560b14d000542e4d626f3a))

## [0.17.1](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.17.0...brandyfly-v0.17.1) (2026-10-23)


### Bug Fixes

* **screens:** reliable thermal screen auto-switch ([#274](https://github.com/markusbrand/brandyfly/issues/274)) ([afab77b](https://github.com/markusbrand/brandyfly/commit/afab77b3974cea6989acb7be1717b4d0a6a91f48))

## [0.17.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.16.0...brandyfly-v0.17.0) (2026-10-19)


### Features

* flight duration and return-to-launch (RTL) widgets ([#273](https://github.com/markusbrand/brandyfly/issues/273)) ([5a3b4af](https://github.com/markusbrand/brandyfly/commit/5a3b4af31903c55ce1705e59f6b782728e8e7d3b))
* **instruments:** dual-indicator vario bar and dedicated thermal stats widget ([#268](https://github.com/markusbrand/brandyfly/issues/268)) ([620c480](https://github.com/markusbrand/brandyfly/commit/620c480896284b9f2fb441c6a7576ddb81483d0c))

## [0.16.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.15.0...brandyfly-v0.16.0) (2026-10-10)


### Features

* **map:** implement native airspace map layer ([#266](https://github.com/markusbrand/brandyfly/issues/266)) ([58a5c29](https://github.com/markusbrand/brandyfly/commit/58a5c29e9da72461505b0f1ca4b5d748279193de))

## [0.15.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.14.0...brandyfly-v0.15.0) (2026-10-10)


### Features

* **map:** smooth display-rate camera follow and native flight track layers ([#261](https://github.com/markusbrand/brandyfly/issues/261)) ([e6625cf](https://github.com/markusbrand/brandyfly/commit/e6625cf11995ffc5b4f81ceb6be8f572ab92deb1))

## [0.14.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.13.0...brandyfly-v0.14.0) (2026-10-09)


### Features

* **audio:** continuous FM audio vario synthesizer engine ([#255](https://github.com/markusbrand/brandyfly/issues/255)) ([263d6b7](https://github.com/markusbrand/brandyfly/commit/263d6b74e7df93a5f93cbff200f090bde17c7fa1))
* **thermal:** live thermal assistant coupled to telemetry ([#258](https://github.com/markusbrand/brandyfly/issues/258)) ([0758b59](https://github.com/markusbrand/brandyfly/commit/0758b5996b26409ae7d044ad3c18b06ebb0c648d))


### Bug Fixes

* **map:** add bundled catalog fallback and thermal prefetch bounds guard ([#252](https://github.com/markusbrand/brandyfly/issues/252)) ([96390d5](https://github.com/markusbrand/brandyfly/commit/96390d5ff4f51bf15399f3f7b705de547da446ab))

## [0.13.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.12.0...brandyfly-v0.13.0) (2026-10-08)


### Features

* **airspace:** implement deterministic OpenAir parser, 3D proximity engine, and UI visualization ([#92](https://github.com/markusbrand/brandyfly/issues/92)) ([#250](https://github.com/markusbrand/brandyfly/issues/250)) ([de3b583](https://github.com/markusbrand/brandyfly/commit/de3b583e3c7096fc3d9aa6bc38b8402b73c46c68))
* **mobile:** implement ElevationService and live HAG telemetry from DEM ([#248](https://github.com/markusbrand/brandyfly/issues/248)) ([5d592cb](https://github.com/markusbrand/brandyfly/commit/5d592cb06d923a275e0a9251e956399076d80777))

## [0.12.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.11.0...brandyfly-v0.12.0) (2026-10-05)


### Features

* **map:** KK7 thermal probability heatmap with offline region prefetch ([#241](https://github.com/markusbrand/brandyfly/issues/241)) ([4ccb751](https://github.com/markusbrand/brandyfly/commit/4ccb751f06005ea3b90627117f55140180e86f37))
* **ui:** granular 16x32 grid, placeable map controls, layered UI architecture ([#237](https://github.com/markusbrand/brandyfly/issues/237)) ([99e960b](https://github.com/markusbrand/brandyfly/commit/99e960bc54ef9d92e49fc1d2e1e028b54276e42c))


### Bug Fixes

* **ui:** do not hide vertical vario bar in tiny widget slots ([#239](https://github.com/markusbrand/brandyfly/issues/239)) ([1824317](https://github.com/markusbrand/brandyfly/commit/1824317ffa8d55a451a3d3befeaad2b49abae2ee))

## [0.11.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.10.0...brandyfly-v0.11.0) (2026-10-01)


### Features

* **ux:** add tooltips and semantics to interactive elements (revert mass formatting churn) ([#231](https://github.com/markusbrand/brandyfly/issues/231)) ([a18d59a](https://github.com/markusbrand/brandyfly/commit/a18d59a4c909a9d745e58361635d31329311364b))


### Performance Improvements

* Avoid list allocation in map airspace drawing ([#232](https://github.com/markusbrand/brandyfly/issues/232)) ([d2e56bb](https://github.com/markusbrand/brandyfly/commit/d2e56bbddb0e69fffee31238248ecddabe778585))
* **flight:** optimize redundant coordinate transformations in map track loop ([#229](https://github.com/markusbrand/brandyfly/issues/229)) ([13f91e5](https://github.com/markusbrand/brandyfly/commit/13f91e5fd36a3e9183aaf790f5dd1a5b20c2c654))

## [0.10.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.9.0...brandyfly-v0.10.0) (2026-09-24)


### Features

* **mobile:** Add Semantics wrapper to Airmass/Ground toggle ([#221](https://github.com/markusbrand/brandyfly/issues/221)) ([3cb511f](https://github.com/markusbrand/brandyfly/commit/3cb511ff5039efd94110eaed1ec6c0cc2e8f6c40))

## [0.9.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.8.0...brandyfly-v0.9.0) (2026-09-23)


### Features

* implement dynamic thermal assistant with wind drift compensation ([#202](https://github.com/markusbrand/brandyfly/issues/202)) ([930d129](https://github.com/markusbrand/brandyfly/commit/930d12977b24623c44d97f711217e871d5bd6b9b))


### Bug Fixes

* UI interactions and stack layering ([#203](https://github.com/markusbrand/brandyfly/issues/203)) ([88baecf](https://github.com/markusbrand/brandyfly/commit/88baecf51012f5b7f09629bf74271d2c64ba7358))

## [0.8.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.7.0...brandyfly-v0.8.0) (2026-09-23)


### Features

* **mobile:** add widget stack layer ordering and edit mode elevation ([#184](https://github.com/markusbrand/brandyfly/issues/184)) ([74d6b7d](https://github.com/markusbrand/brandyfly/commit/74d6b7db270607011396e6ebabc1f2bf6557b830))
* **openspec:** sync backend specs and apply flight telemetry & map bug fixes ([#198](https://github.com/markusbrand/brandyfly/issues/198)) ([77ede6d](https://github.com/markusbrand/brandyfly/commit/77ede6ddfae77617ba26ad9dfc41c832a3af26f2))

## [0.7.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.6.1...brandyfly-v0.7.0) (2026-09-18)


### Features

* **layout:** add accessibility semantics to drag and resize handles ([#180](https://github.com/markusbrand/brandyfly/issues/180)) ([264f3b7](https://github.com/markusbrand/brandyfly/commit/264f3b7cb8e8f7334aae36f930574a7b64e4351e))
* **ui:** harden layout ergonomics, eliminate overflows, optimize rendering, and add dense tests ([#183](https://github.com/markusbrand/brandyfly/issues/183)) ([093c029](https://github.com/markusbrand/brandyfly/commit/093c029ad55ff53b62688c6805ebe7eaed12bd2a))

## [0.6.1](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.6.0...brandyfly-v0.6.1) (2026-09-16)


### Bug Fixes

* **map:** anchor mock airspace and thermal hotspots to static coordinates ([#178](https://github.com/markusbrand/brandyfly/issues/178)) ([f7275e7](https://github.com/markusbrand/brandyfly/commit/f7275e7a76de1f8cfc85d418f5cb2644f696b81d))

## [0.6.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.5.0...brandyfly-v0.6.0) (2026-09-16)


### Features

* **map:** embed local PMTiles vector tile server and authentic OpenStreetMap styling ([#169](https://github.com/markusbrand/brandyfly/issues/169)) ([94cf2b3](https://github.com/markusbrand/brandyfly/commit/94cf2b3661a9d7f242472c27ea4d3172aa490066))
* **map:** implement offline data pipeline, online fallback proxy, and camera pan tracking ([#177](https://github.com/markusbrand/brandyfly/issues/177)) ([a04f03b](https://github.com/markusbrand/brandyfly/commit/a04f03b6347fa21debf00db2e793ffd06a006ca0))

## [0.5.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.4.0...brandyfly-v0.5.0) (2026-09-10)


### Features

* **flight-screen:** add vario colorized flight track ([#163](https://github.com/markusbrand/brandyfly/issues/163)) ([0361833](https://github.com/markusbrand/brandyfly/commit/0361833071b11fc3f60c55e330dde51c50b99c1e))

## [0.4.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.3.0...brandyfly-v0.4.0) (2026-09-10)


### Features

* **openspec:** establish two-tier workflow (Epics -&gt; Sub-Specs) synced to GitHub Issues ([#135](https://github.com/markusbrand/brandyfly/issues/135)) ([f148518](https://github.com/markusbrand/brandyfly/commit/f148518d4a11a58eb921aa3e689c837d1705386b))

## [0.3.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.2.0...brandyfly-v0.3.0) (2026-08-31)


### Features

* replace InkWell with IconButton for better accessibility and tooltips ([#109](https://github.com/markusbrand/brandyfly/issues/109)) ([01c2300](https://github.com/markusbrand/brandyfly/commit/01c23005bcbeb7abf025577617138c51d7aae2c2))


### Bug Fixes

* **mobile:** initialize WidgetsFlutterBinding before SemanticsBinding on startup ([#110](https://github.com/markusbrand/brandyfly/issues/110)) ([714271e](https://github.com/markusbrand/brandyfly/commit/714271ecf0da0c9e4e1df7b48dcf93597a5ff804))

## [0.2.0](https://github.com/markusbrand/brandyfly/compare/brandyfly-v0.1.0...brandyfly-v0.2.0) (2026-08-26)


### Features

* **apps/mobile:** add Linux desktop platform target ([#9](https://github.com/markusbrand/brandyfly/issues/9)) ([8f0b4c6](https://github.com/markusbrand/brandyfly/commit/8f0b4c65bf663d66a0766cfc880df71a1f850e08))
* implement MVP UI architecture and user-configurable screens ([#31](https://github.com/markusbrand/brandyfly/issues/31)) ([03777c9](https://github.com/markusbrand/brandyfly/commit/03777c9303e1e6ebe50d38369705aec932586cd7))
* integrate worktree changes for OpenSpec and UI enhancements ([#27](https://github.com/markusbrand/brandyfly/issues/27)) ([3b36372](https://github.com/markusbrand/brandyfly/commit/3b3637233d59f6e139e015fd39869bced129217a))
* map engine benchmark suite, telemetry abstraction, stage-0 specs, and native flight pipeline ([#94](https://github.com/markusbrand/brandyfly/issues/94)) ([efe093c](https://github.com/markusbrand/brandyfly/commit/efe093cb027b7ede2e3484904ef0daa41098bd63))
* **ui:** add tooltips to extended floating action buttons for accessibility ([#73](https://github.com/markusbrand/brandyfly/issues/73)) ([5399361](https://github.com/markusbrand/brandyfly/commit/539936197c5334ac1d27ce76e3eb1c56eb36863b))
* **ux:** Add tooltips to IconButtons for better accessibility ([#49](https://github.com/markusbrand/brandyfly/issues/49)) ([4d5d89b](https://github.com/markusbrand/brandyfly/commit/4d5d89bf7c01f0781a8752f0c570f84cf6934d00))


### Bug Fixes

* add error handling for generic exceptions and missing platform channels ([#29](https://github.com/markusbrand/brandyfly/issues/29)) ([73ae97b](https://github.com/markusbrand/brandyfly/commit/73ae97b0cbcbc2f270e7ebeb6793f9d5a27b8d21))
* **mobile:** prevent layout overflows in flight dashboard widgets ([#54](https://github.com/markusbrand/brandyfly/issues/54)) ([9cd9f3c](https://github.com/markusbrand/brandyfly/commit/9cd9f3c70565b7fe19583b18437e2102f0efa5f6))


### Performance Improvements

* Cache CustomPainter Paint objects to reduce GC overhead ([#74](https://github.com/markusbrand/brandyfly/issues/74)) ([02e9de1](https://github.com/markusbrand/brandyfly/commit/02e9de198b3fc631bf990640e1901397b9a35f65))
* **flutter:** hoist Paint objects out of CustomPainter paint methods ([#67](https://github.com/markusbrand/brandyfly/issues/67)) ([c424939](https://github.com/markusbrand/brandyfly/commit/c4249398caca3db956e6dfdd1815935ad6e6aaac))
