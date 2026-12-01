# Bus position and upstream scan rules

Status: implemented. This note describes what the app runs, not what was
planned: `lib/bus/eta/bus_position_resolver.dart` decides the stop,
`lib/bus/eta/upstream_eta_scan.dart` turns that answer into the banner, and
`lib/pages/route.dart` feeds both and draws the marker. Rules that were
designed but never shipped are listed under
[Not implemented](#not-implemented) so they are not mistaken for behaviour.

Every rule below comes from live KMB and Citybus data. The code comments quote
the reading that forced the rule.

## Terminology

`N` is the expanded stop, counted from the origin. The formulas use short
letters; the code does not (see `AGENTS.md`).

| Symbol | Meaning | Code |
|---|---|---|
| `a(x)` | First ETA-row time at stop `x` | `StopEtaRows.first` |
| `c(x)` | Second ETA-row time at stop `x` | `StopEtaRows.second` |
| `d(x)` | First ETA-row distance from the bus to stop `x` | `BusEta.distanceKm` |
| `g(A, B)` | Along-route waypoint distance between stops `A` and `B` | `_routeGapMeters` |

Distances are in kilometres, `g` in metres. `abs(x)` means absolute value.

Open-data route ETAs are keyed by the **1-based** stop sequence the feed uses;
the app's own indexes are 0-based route positions. Both appear below, so read
the key with the source.

## Rows that are not departures

They are dropped before anything is compared or drawn:

- service notices (`eta: null` with a remark, e.g. 690S
  `服務只限於星期一至五 (公眾假期除外)`, `沒有預定班次`, `尾班車已過本站`);
- the KMB proprietary `23:59:59` placeholder, once its neighbours confirm it.

### The `23:59:59` placeholder

Only the **KMB proprietary** feed sends `23:59:59` for a stop with no
departure. KMB open data sends a null `eta` with a remark instead, and its
times are left untouched, so a lone `23:59:59` stays a real last departure.

A genuine `23:59:59` departure moves with the route: it can only repeat at the
origin and the next stop of a circular route. The placeholder repeats
everywhere, so it is confirmed by looking two stops away:

```text
placeholder(expanded) =
    a(expanded) == 23:59:59
    AND a(expanded - 2) == 23:59:59
    AND (a(expanded - 1) == 23:59:59 OR expanded - 1 has no usable time)
```

Indexes are 0-based route positions.

- A middle stop needs **both** neighbours to show the clock.
- The origin has nothing before it, so it reads `expanded + 1` and
  `expanded + 2`.
- The terminus reads `expanded - 1` and `expanded - 2`.

`isPlaceholderClock` describes a raw `23:59:59`; `isPlaceholderAtStop` applies
the comparison in the right direction. A confirmed row gets
`BusEta.placeholderEta`, which makes `usableEta` null, so the row is never
displayed as a time and never bounds a scan.

## Pairing two neighbouring stops

The feeds do not label rows by bus: the first row at one stop can belong to a
later bus than the first row at the other stop. `compareStopPair` therefore
tries the first/first, first/second and second/first pairings. A pairing is
the same bus when:

```text
a(downstream) > a(upstream)
AND c(downstream) > c(upstream)
AND abs((a(downstream) - a(upstream)) - (c(downstream) - c(upstream))) <= 10 s
```

`upstream` is the stop nearer the origin, `downstream` the stop nearer the
expanded stop, so every time must move forward in that order.

- The 10 s tolerance is `etaRowTolerance`. It holds in both directions: a
  second row that moves by a different amount also fails the pairing.
- A row that exists on only one side has no second opinion, so it is not
  compared; one row on each side compares on `a` alone.
- Everything else is a mismatch, including equal times.

## The walk towards the origin

`resolveUpstreamTarget` starts at `N` and moves towards the origin while each
pair of neighbouring stops belongs to the same bus. The answer is:

- **the stop below a stop with no rows** - nothing is known about the stop
  above, so the low end of the confirmed run is the next stop;
- **the stop below a disagreeing pair** - the next stop lies between them;
- **never below a stop the distance column proved reached** - the bus cannot be
  heading for a stop before one it has already passed.

The last rule is a floor, not a guess: the answer is
`max(confirmed, reachedBound + 1)`, capped at `N`. With nothing proved reached
there is no floor at all.

`stopCount` and index 0 bound the walk at the origin.

## The distance bound

Distances only confirm a stop the bus has reached. A positive distance never
proves the bus is still approaching, because the feeds keep reporting it at
stops already passed.

### KMB

The proprietary feed reports a distance to every stop, so `furthestReachedStop`
walks `N-1`, `N-2` and up: each stop above must read a **positive distance
smaller** than the stop below it. The walk ends at the first stop that is
missing, zero, or not smaller, and the last stop it accepted is the furthest
one proved reached. Every stop at or below that bound counts as arrived for
the walk above.

### Citybus

There is no route-wide proprietary distance, so a stop counts as arrived when
its own first row reports the bus at the stop (see below).

### When there is nothing to bound with

Both scans fall back to the expanded stop's own row rather than guess:

- KMB: when the expanded row has no time, or either route-level feed (open data
  times, proprietary distances) is unavailable.
- Citybus: when the expanded row carries no distance.

The marker then draws only if that row has something to place it with.

## At stop

`_isAtStop` accepts any of:

- a KMB proprietary distance below `0.05 km` (`etaArrivedAtStop`);
- a status text saying so: `已到達`, `已到站`, `arrived`, `正在離`, `leaving`,
  `departing`;
- a distance of `0 km` or less.

Citybus distances are used raw. The old `-0.05 km` adjustment pushed the
marker short of the stop and must not come back.

## Previous-stop pin

`pinnedAtPreviousStop` holds the bus at `N-1` when either:

```text
N-1 reports arrived
OR
d(N) * 1000 < g(N, N-1)
```

The second case is the inconsistent one: the expanded stop still reads a
distance, but it is shorter than the road between the two stops, which the bus
cannot cover instantly. The expanded stop's own distance is ignored in every
other case because, again, a positive distance proves nothing.

The pin needs `g`, so a route without waypoints can only pin on an arrival. It
reads the stop above, so it only exists while upstream scanning is on.

## Stale first row

The list is not reordered or rewritten for display. When the first row is
15 seconds or more in the past (`_staleEta`) and that bus is at the stop, the
second row is the bus still coming, so `_currentEta` follows the second row.

That switch happens before the scan. If the row the app follows is itself
15 seconds past, the marker uses that row's distance at the expanded stop and
no scan runs at all: there is no bus left to place.

## Terminus

When the walk resolves to the origin, the bus is placed at the starting stop,
marked at-stop, and no trail is drawn. A mid-route at-stop pin still trails
from that stop to the expanded stop.

## Toggles

- **Every function that reads, fetches or resolves an upstream stop checks the
  upstream toggle itself.** No caller is trusted to have checked it.
- Upstream off: the expanded stop's own row and distance are the only inputs.
  No neighbouring stop is read, so the pin has nothing to check either.
- Proprietary off, upstream on: the ETA walk still runs, but no distance means
  no marker. Only `kmb` and `ctb` can carry a marker at all.
- The proprietary endpoints and upstream scanning are independent settings.
- MTR never scans upstream; its ETA is route-level only.

## One answer

The banner and the marker come from the same `resolveUpstreamTarget` result:
`_scanUpstreamEta` resolves once and passes the same target to
`upstreamEtaNoticeFrom` and `_setMapTargetFromUpstream`. They cannot point at
different stops.

The marker then uses the resolved stop's own row and distance, so the banner,
the notice and the dot agree even when the expanded stop's row says something
else.

## What the map draws

- The estimated bus sits at the distance the resolved row reports, projected
  along the route waypoints.
- The camera fits every waypoint between the bus and the expanded stop, and
  does not refit once the user moves the map.
- The trail runs from the bus to the expanded stop and needs at least 5 m of
  road ahead; anything shorter is the stop itself and draws no trail.
- The trail is animated unless the bus is at the terminus, and is drawn over a
  halo in the map background tone so it reads as a raised band against the
  route line.
- Dot and trail colours come from `bus_brand_colors.dart`:

  | Brand | Colour |
  |---|---|
  | KMB | `#ED1D24` |
  | Citybus | `#F7DE07` |
  | Cityflyer (Citybus `A`/`NA`) | `#B11116` |
  | LWB (Long Win) | `#F74D00` |

  Citybus yellow takes a dark ring because a white one disappears on a pale
  map; the others keep white.

## Data sources

### KMB open data

```text
/v1/transport/kmb/route-eta/{route}/{service_type}
```

One request per route for every stop, keyed by the 1-based stop sequence. This
is what the KMB time walk compares.

### KMB proprietary

The AES-signed v3 route ETA response, keyed by the 0-based route stop index,
carrying `dis` (distance), `eta_seq`, and the `ex` timestamps that produce the
`23:59:59` placeholder. The seed arrives as `--dart-define=KMB_ETA_SEED` and is
never committed. One route-level request serves the whole scan; the scan never
makes a per-stop proprietary request.

### Citybus proprietary

The `nwp3` popup path, session-registered. It reports a status text and a
distance per row, but only an `HH:mm` clock: no date and no seconds.

### Citybus open data

```text
/v2/transport/citybus/eta/CTB/{stopId}/{route}
```

Per stop and route; there is no KMB-style route-wide endpoint, so a Citybus
walk fetches each neighbouring stop. Citybus open data carries the times, its
proprietary feed the distances.

## Not implemented

These were part of earlier revisions of this note and are **not** in the code:

- **Waypoint-gap candidate validation.** Comparing
  `abs((d(N) - d(X)) - g(N, X))` against a `0.0005 km` (KMB) or `0.05 km`
  (Citybus) tolerance, with the candidate order `N-6`, `N-5`, `N-4`, then
  `N-3`, does not exist. No code path compares a feed distance with a waypoint
  gap at those tolerances. The shipped rule proves only reached stops, from
  monotonic distance growth, and lets the times decide the next stop.
- **A distance scan down to `N-1`, `N-2`, `N-3` for Citybus.** The Citybus walk
  is time-based like the KMB one; the previous-stop pin is the only distance
  comparison it makes against a waypoint gap, and it has no tolerance.
- **Second-level Citybus timestamps.** The newer Citybus `getEta.php` response
  would give them, but the app still reads `nwp3`.
