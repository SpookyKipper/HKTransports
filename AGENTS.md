# AGENTS

## Following the request

- Do what the request says, exactly. Never widen it, narrow it, or replace it with a rule you think is better: a rule that names one operator, one page, one field or one case applies there and nowhere else.
- Ask before building on a gap. If the request is unclear, two requests conflict, or the live data or the screen does not match what I describe, stop and ask which reading is right — do not pick one and implement it.
- Check the case I named. When I point at a route, a stop or a screen, verify that exact one before saying it works.

## Building

Build release APKs with the repository script:

```sh
./buildRelease.sh [full|foss|gplay]
```

Do not call `flutter build apk --release` directly; the script applies the required release flags and debug-info output.

- `full` and `gplay` read the KMB secret from `secrets/kmb_eta.json` (overridable with `KMB_ETA_SECRET_FILE`). `foss` builds without it.
- The KMB proprietary seed reaches Dart as `--dart-define=KMB_ETA_SEED`; it is never committed.
- Version and build number come from `version:` in `pubspec.yaml`. Debug builds must pass `APP_VERSION`/`APP_BUILD` at or above that, or the app shows the "update required" gate.
- The script signs the APK a second time for APK Signature Scheme v3.2: Gradle signs with the `rotation` key alone, then `apksigner` adds the hybrid `classic` + `pqc` (ML-DSA) block. It needs build-tools 37.0.0 or later and JDK 24 or later, and it fails the build unless `apksigner verify` reads `Verified using v3.2 scheme: true`. Both hybrid lineages grant `ROLLBACK` to `rotation` while `allowRollback` is true, which is what lets a build signed by that key alone replace a hybrid one. Aliases, lineages and that command line are in `docs/apk_signing.md`.

## Testing

```sh
flutter test
flutter analyze
```

Both must be clean before a commit. `dart format` only the files you touched — running it over `lib/` reformats unrelated files.

## Verifying on a device

Behaviour that depends on live feeds cannot be judged from tests alone. Install and look:

```sh
./buildRelease.sh full
adb install -r build/app/outputs/flutter-apk/HKTransports-v<version>-full.apk
```

For anything involving ETA rows, upstream scanning or the map, drive the app on the device and read the screen, not just the logs — release builds drop `debugPrint`. When a debug build is needed for logging, gate extra output behind a `bool.fromEnvironment` flag rather than leaving it on.

The app's ETA list, upstream notice and map marker are separate widgets; a bug in one does not show in the others, so check all three.

## Commiting
Sign every git commit with key 4286A5099F2D636F.

## Domain rules

These come from live KMB and Citybus data and are not negotiable by convenience.

### ETA rows

- Feeds do not label rows by bus. The first row at one stop can belong to a later bus than the first row at another, so compare rows in every pairing, not by index.
- A pair of neighbouring stops is the same bus only when its times move forward and the first and second rows move by the same amount within **10 seconds**.
- A row is not a departure when it is a service notice (`只於…提供服務`, `沒有預定班次`, `尾班車已過本站`) or the KMB proprietary `23:59:59` placeholder. The placeholder is only the placeholder when the same clock repeats on neighbouring stops; a lone 23:59:59 is a real last departure.
- Rows can be stale. When the first row is 15 s or more past and the bus is at the stop, the next row is the bus still coming.
- A line that runs special trips labels every row `常規班` / `特別班`, on the regular page and the special one alike. A row takes the trip from the KMB proprietary `bus_service_type`, which is that bus's own. Citybus never reports one, and its variant is a separate entry of the same number and bound, so a Citybus-only line shows no label at all rather than the trip of the page it was opened on. On a jointly operated line KMB marks the Citybus buses it answers for as well (`101X` reads 2, `606X` reads 3, `R8` reads 2, while the regular buses on the same answer read 1), so a Citybus row is named from the KMB row announcing the same departure at that stop: the nearest unclaimed row within four minutes, because Citybus' board answers minutes remaining while KMB sends the timetable instant (101 at 士美菲路 read `15:17` against `15:19:09`), and it keeps no label when no KMB row matches. Show the labels only where the line has a variant in that direction: another entry of the same number and bound, of a different service type, sharing the first stop, the last stop or a terminal name (`BusDatabase.hasServiceVariant`).

### Bus position

- Times decide which stop the bus is heading for; distances confirm a stop it has reached, and decide the next stop when they put the bus nearer it.
- A positive distance proves nothing — the feeds keep it at stops already passed. Only `0 km` / arrived / leaving counts.
- The stops one bus still has to call at read a distance that climbs towards `N` while the times never run later towards the origin; that run is the column's ladder, and its lowest stop is the stop that bus reaches first. The answer cannot be further along than it, and inside the run the column carries the walk across the pairs the times alone split when their second rows drift apart. A stop the reached rule already proved served starts nothing, because its row belongs to whatever bus is next there: `290A` towards 彩明 at 22:09 read 584 m at 12, 1432 at 13 and up to 4660 at 21, while 11 read 4240 m for the bus ahead at a later clock, so the bus was heading for 12, and the times alone named 19.
- A stop reading `0 km` holds the bus there, so the answer is the next one and the times above cannot pull it back. Only that zero counts this way, and it counts only inside a ladder, which is what separates the standing bus's row from a zero another bus left further along: `290A` towards 彩明 at 21:47, expanded at 上秀茂坪, `秀茂坪商場` read `0 公里` while 0.4 to 3.1 公里 climbed above it and 5.5 公里 sat below it for the next bus.
- A stop whose own row is still to come has not been reached, whatever its distance reads. The column can describe another bus than the row being announced (`290A` 特別班: 7.0 km at a stop 26 minutes away, and a decreasing ladder above it, while the bus was eight stops further on). The times win; the walk stops at that stop and nothing above it counts as reached.
- Pin the bus at the previous stop only when the expanded stop's own row cannot say the bus is coming. It is a row with no distance, a row already past, or another trip's bus; a row with a distance and a time still to come means the bus is heading for `N`, and nothing at `N-1` pulls the answer back (`290A` at 銀澳路·新寶城: `5 分鐘 · 1.4 公里` while 將軍澳廣場 still reported its own earlier bus arrived).
- Then hold the bus at the previous stop when that stop reports arrived. The hold moves the marker, not the answer: the answer stays `N`, the stop that bus calls at next.
- Hold the marker at the previous stop too when the distance still read to `N` is longer than the road between the two stops (`d(N) > g(N, N-1)`): the bus reaches `N` from `N-1`, so more road than that leg puts it at or behind `N-1`, and the dot is drawn there and marked at-stop instead of interpolated up the route. This one never moves the answer, and it does not apply while the expanded stop's own row still says a bus is coming.
- A stop whose own row shows `已到達` is never the next stop, because the bus is on it; the answer moves on to the stop that bus calls at after it. Only a proprietary distance can show that label (under 50 m on KMB, `已到達` / `正在離開` on the Citybus popup), so a times-only read has no arrived stop to move past.
- A row at `N` that is a minute out with a distance is `N`'s own bus rolling up to it, so `N` is the answer and the banner says `準備揚手啦`, whatever the rows above agree on. The feed answers `HH:mm`, so that row may already be a minute behind the clock; the distance is what says the bus is still coming.
- The expanded stop `N` is the next stop when it reads the lower distance of the two (`d(N) < d(N-1)`). Nothing is pinned back then: the banner names `N` and the marker follows, because the column puts the bus closer to `N` than to the stop above it.
- The answer is at most `N-1` when the stop above still reads `d(N-1) >= 0.1 km` and its row has not passed: a tenth of a kilometre is road the bus has yet to drive, so it cannot already be at or past that stop. Only when that row is in the past has the bus gone and the answer moves on to `N`. Read that row as the bus the walk follows, not as the first row the stop prints — a stop's rows are not ordered by bus. `296D` towards 九龍站 read M+ `0.4 公里` at `13:20` against `0.7 公里` at 香港故宮文化博物館, both still to come, and the banner waved at the second stop; it is M+, one stop left.
- `未開出` / `預定班次` is not proof on its own (a bus with a broken position reports the timetable too). Trace the ETA back to the origin and confirm it there: a row at every stop on the way, times never going backwards towards the origin, and the origin's departure not yet passed. Only then is the first stop the answer, named as departing with its own time, with the dot there.
- That origin answer is shown only where the list's first item prints `1` and reports no distance, because those are the only cases where the first item is the line's own first stop. Citybus numbers a line's two directions on from each other — route 14's 赤柱炮台 departures open at `24` with twenty-three stops the scan never reads — and a distance at the first item is road between it and the second, where the bus has already left. Hide the result, banner and marker alike; a distance at any other stop changes nothing.
- Citybus distances are used raw. The old `-0.05 km` adjustment is wrong and must not come back.
- KMB marks each proprietary row with the service type of the bus serving it (`bus_service_type`). A row from another type is a bus on another trip, whose road can begin before this route does: its distance neither places the marker nor confirms a stop reached. `290A` 特別班: only `上秀茂坪總站` answers with type 2, everything below is a regular `彩明` trip reading 0.6 to 8.3 km at stops under a kilometre from the first one.

### Upstream scanning

- **Every function that reads, fetches or resolves an upstream stop checks the upstream toggle itself.** Do not rely on a caller having checked it; that is how the walk leaked into the toggle-off path before.
- With the toggle off, the expanded stop's own row and distance are the only inputs.
- MTR never scans upstream.

### Refresh cycles

- The countdown promises that everything on screen was read for the cycle it belongs to. No fetched answer may be reused past it: `cycleCacheTtl` (one cycle less a second, so the next tick never reuses an answer its own request stored after it) is the one rule for every memory — KMB route ETAs, the Citybus popup, the MTR Bus schedule — and the route page drops the KMB and Citybus answers outright when a cycle starts.
- The Citybus popup memory was a flat 90 seconds, so at the default 30 second interval two cycles out of three redrew the same rows behind a countdown that had run out. It still exists, because one scan reads a stop for both the banner and the marker; it just no longer outlives the cycle.

### Toggles

- Upstream scanning and the proprietary endpoints are independent.
- Proprietary on, upstream off: expanded stop, its own distance.
- Upstream on, proprietary off: the ETA walk still runs; no distance means no marker.
- Proprietary endpoints default to off and remote config can hide the toggle while the stored value stays on.

### Stop codes

- KMB's code (`TK915`) is on the pole but in no bundled data: the route-fare list names a stop without it, and the slim route database keeps only the address lines. It comes from KMB's own route-stop feed, which appends it to the name, and is read with `stopCodeInName`.
- The code belongs to KMB's own route data, so the KMB route data toggle owns it: with the toggle off no code is shown and no request is made.
- The terminus arrives as `Seq` 999, and KMB truncates a long name, which drops the code with it, so a stop with no code is normal and shows no chip.

## Code conventions

- Descriptive names, never `a`, `c`, `d`, `g`, `h` or `n`. Those letters are only for documentation formulas; code uses `first`, `second`, `distance`, `gap`, `upstream`, `downstream`, `expandedIndex`.
- One rule, one function, one place. If the map, the banner and the list need the same decision, they call the same function — never a second copy.
- Shared decisions live in `lib/bus/eta/` (`bus_position_resolver.dart`, `upstream_eta_scan.dart`, `eta_models.dart`); `lib/pages/route.dart` is where they are wired to widgets.
- Operator-specific presentation (brand colour, label, fare text) is derived once — e.g. `RouteEntry.brandOf` — and read everywhere else.
- Comments explain why a rule exists and what breaks without it, quoting the live data that forced it.

## References

- `docs/proprietary_upstream_scan.md` — the bus position and upstream scan rules as implemented, the live-data findings behind the tolerances, and the designs that did not ship.
