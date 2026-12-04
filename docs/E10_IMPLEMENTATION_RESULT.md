# FuelPilot E10 handoff

Date: 16 November 2026. Working branch: `codex/fuelpilot-e10`.

## Flow and implementation

- iOS `FuelType` is the picker source (`CaseIterable`) and its `rawValue` is also Codable in `vehicle.v2`. Adding `.e10 = "E10"` therefore adds the `E10` label and persisted preference without changing the `.u91` default or the existing stored values. Selecting it passes through `selectFuel` → `savePreferences` → `refresh` and creates a fresh `/api/stations?...&fuel=E10...` request.
- iOS requests use reload-ignoring-local-cache policy and cancel/invalidate prior queries on refresh. Cached response data is keyed by the full request URL (including fuel); stale fallback is available only for that same key. Before publishing a response, iOS checks every station's `fuel` against the current preference. A delayed U91 response cannot be published into E10 state.
- `backend/fuelcheck.ts` already accepts `E10` in `fuelSchema` in the starting HEAD. The provider fetches one statewide raw snapshot and shares/coalesces it across fuel searches; `normalize` then matches `price.fueltype === query.fuel`, joins by station code, and applies the location radius. The API response labels each station with the requested code. No U91 substitution was added. Invalid query codes return HTTP 400 before `service.search`.
- Browser settings are separate: `domain.js` already knows E10 as a label and valid setting, but `app.js` renders only U91/P95/P98/DL in its selector. The web selector remains unchanged as requested; E10 is currently exposed in the iOS flow only.

## Evidence

- Provider code: see [e10-provider-evidence.md](e10-provider-evidence.md). The live FuelCheck price-trend route accepts `fuelTypeCode=E10`; no mapping is needed between the iOS/app code and FuelCheck's app-facing code.
- Backend tests: one fixture uses station 1 with U91 199.9 and E10 187.9; exact-code filtering returns the latter for E10. An E10 request with only U91 data returns zero stations. Invalid `fuel=BAD` returns 400, while valid E10 reaches the configured-provider check (503 only because credentials are not passed to that unit-test API). The normalizer ignores rows for other fuels.
- Simulator fixture test: the local fixture assigns `near-1` different prices (U91 219.9; E10 189.9 c/L), logs actual query parameters, can hold/release a U91 response, and can return empty or deliberately cross-fuel payloads. The E10 UI test taps the E10 selector, verifies the API request has `fuel=E10`, confirms the card price for `near-1` is `$1.899/L`, holds a later U91 response while returning to E10, relaunches with E10 saved, refreshes, and confirms a U91 payload is rejected. **This is fixture evidence, not a live-provider UI run.**
- Live provider check (separate from fixtures): using API.NSW's public trial, a Canberra E10 request returned 24 stations, not stale. `METRO PETROLEUM FYSHWICK`, station code `20254`, returned E10 209.9 c/L and U91 216.9 c/L from the same retrieved snapshot (`2026-11-16T00:57:29.565Z`).

## Commands and results

- `npm test` — passed, 20 tests.
- `npm run typecheck` — passed.
- `npm run build` — passed.
- Focused simulator UI test:

  ```sh
  xcodebuild test -quiet -project FuelPilotIOS/FuelPilotIOS.xcodeproj -scheme FuelPilotIOS \
    -configuration Debug \
    -destination 'platform=iOS Simulator,id=FCEFB6A6-5911-400E-A6A7-309E3ACD49C6' \
    -derivedDataPath /tmp/fuelpilot-e10-dd \
    -resultBundlePath /tmp/fuelpilot-e10-focused3.xcresult \
    -only-testing:FuelPilotIOSUITests/StationSelectionUITests/testE10SelectionRefreshPersistenceAndLateU91ResponseStayFuelSpecific \
    CODE_SIGNING_ALLOWED=NO
  ```

  Result: **1 passed, 0 failed** on iPhone 17 Pro, iOS 26.5, UDID `FCEFB6A6-5911-400E-A6A7-309E3ACD49C6`. The scheme built, installed, launched and drove the app in the simulator. Result bundle: `/tmp/fuelpilot-e10-final.xcresult`.
- The full UI suite was stopped after it remained active for several minutes alongside other Xcode UI-test processes already running on the host. It has **no complete result**. The focused E10 UI test passed separately after the fixture reset was added; existing selection UI cases are **Not verified in this run**.

To reproduce the simulator check, run the local fixture server on port 8766, then run the focused `xcodebuild test` command above. The test sets preferences and fixture state itself. The fixture server source is `docs/ios-station-selection/fixture-server.mjs`.

## Integration coordination

The local candidate already contains a substantial station-selection fix. This E10 work is on `codex/fuelpilot-e10`, created from the same dirty checkout so none of that work was stashed, reset, or overwritten. Shared/touching files that need coordination when integrating the candidate are:

- `FuelPilotIOS/FuelPilotIOS/FuelPilotModels.swift` — selection candidate and E10 model/preference/debug state.
- `FuelPilotIOS/FuelPilotIOS/ContentView.swift` — candidate UI and the existing fuel picker, with an accessibility identifier added for E10 verification.
- `FuelPilotIOSUITests/StationSelectionUITests.swift` — existing selection cases and the E10 fixture scenario.
- `docs/ios-station-selection/fixture-server.mjs` — existing station-selection fixture extended with fuel-specific responses and query controls.
- `tests/fuelcheck.test.ts` — existing backend tests extended with exact E10 and no-substitution fixtures.

Several other repository files were already modified or untracked before this E10 work (App Attest, server/runtime, project/scheme, and other documentation). Their changes remain in the branch's working tree and are not part of the E10 additions; review them with the existing selection candidate when preparing an integration diff. No unrelated changes were reset or discarded.
