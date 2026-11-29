# tamalpais

A watch-only cycling app for Christopher's Apple Watch Series 9, mounted on the handlebars. His iPhone rides in a pocket and provides the network.

**Phase 1:** ride screen (GPS speed, distance, time), map with GPX routes and haptic turn alerts, a now-playing page that controls Spotify on the iPhone, and rides saved to Health.
**Phase 2:** group pings and voice notes through a small relay server. Live voice stays with Apple's Walkie-Talkie.
**Phase 3:** social ride games.

## Build
The Xcode project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen), so it stays plain text and reviewable:
```
brew install xcodegen && xcodegen generate && open Tamalpais.xcodeproj
```
CI builds and unit-tests every PR on a GitHub macOS runner in the watchOS simulator.

## Install on the watch (Christopher)
Use Xcode on the Mac Mini, signed into a free Apple ID (Personal Team). Select the Tamalpais scheme, choose the Series 9 as the run destination, set Signing → Team to the Personal Team, and click Run. A free account's install expires after 7 days; re-run from Xcode to renew it.
