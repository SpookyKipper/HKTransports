# Proprietary upstream scan rules

Status: design note for the estimated-bus map position. The new scan rules
described here are **not implemented yet** unless marked otherwise.

This document covers the KMB and Citybus proprietary ETA flows, the shared
ETA-pair checks, and the map-position fallbacks.

## Terminology

Identifiers are case-insensitive; `N` is the expanded stop.

| Symbol | Meaning |
|---|---|
| `a(x)` | First ETA-row time at stop `x` |
| `c(x)` | Second ETA-row time at stop `x` |
| `d(x)` | First ETA-row distance from the bus to stop `x` |
| `h(x)` | Second ETA-row distance from the bus to stop `x` |
| `g(A, B)` | Along-route waypoint distance between stops `A` and `B` |

Distances are in kilometres. `abs(x)` means absolute value.

ETA rows are ordered as returned by the source: first row is index `0`, second
row is index `1`. A missing row is `null`.

## Distance tolerances

| Operator | Distance tolerance |
|---|---:|
| KMB | `0.0005 km` = `0.5 m` |
| Citybus | `0.05 km` = `50 m` |

The Citybus tolerance is only a comparison tolerance. The Citybus distance
must be used **without** the former `-0.05 km` adjustment.

## Shared ETA-pair correctness

This applies to every ETA-based upstream scan, whether the ETA source is
open data or proprietary:

- KMB
- Citybus
- NLB
- GMB, MTR, and other ETA-based operators

It does **not** apply to the Citybus distance-only scan.

A pair `x` and `x + 1` is correct when:

```text
a(x) < a(x + 1)
AND
(
  c(x) is unavailable
  OR c(x + 1) is unavailable
  OR abs((a(x + 1) - a(x)) - (c(x + 1) - c(x))) <= 1 minute
)
```

If either second-row ETA is missing, the second-row comparison is treated as
true.

A pair is a mismatch when any of these is true:

```text
a(x) > a(x + 1)
a(x) == a(x + 1)
the pair is not correct by the rule above
```

The upstream scan walks from `N-1` towards the origin, using the first time
mismatch as the scan boundary.

## KMB proprietary flow

Preconditions:

- KMB proprietary ETA is enabled.
- Upstream scanning is enabled.

### 1. Find the ETA mismatch

Use the KMB **open-data** route ETA request once for the whole route, keyed by
the open-data stop sequence. Do not use the proprietary ETA request to find the
time mismatch.

Starting at `N-1`, walk upstream and find the first ETA mismatch using the
shared ETA-pair rules.

For the purposes of this document:

```text
N-4 = first mismatched stop
N-3 = currently matched stop immediately downstream of N-4
```

The exact pair is whatever the shared mismatch rule returns; the `N-4` /
`N-3` labels describe the usual case.

### 2. Fetch proprietary distances

Fetch the proprietary first-row distances for:

```text
N-3, N-4, N-5, N-6
```

Use the proprietary route-level response where possible. Do not make a
per-stop proprietary request for this scan.

### 3. Validate candidates

A stop `X` is a valid next stop when:

```text
d(X) is available
d(N) is available
d(X) < d(N)
AND
abs((d(N) - d(X)) - g(N, X)) <= 0.0005 km
```

Check candidates in this order:

```text
N-6
N-5
N-4
```

Use the first valid candidate and its first-row distance for the marker.

If `N-6`, `N-5`, and `N-4` all fail, use `N-3`.

If `g(N, X)` cannot be computed from the route waypoint path, the candidate is
invalid.

### 4. Apply the previous-stop pin

After selecting the candidate, apply the previous-stop rules described below.

## Citybus proprietary flow

Preconditions:

- Citybus proprietary ETA is enabled.
- Upstream scanning is enabled.

Remove the `-0.05 km` adjustment from all Citybus distance calculations:
marker position, trail, at-stop checks, candidate validation, and previous-stop
pinning.

Use raw proprietary distances.

### Distance scan

Start at `N-1` and walk upstream.

For each stop `X`, define:

```text
valid(X) =
    d(X) is available
    AND d(N) is available
    AND d(X) < d(N)
    AND abs((d(N) - d(X)) - g(N, X)) <= 0.05 km
```

Scan order:

```text
N-1, N-2, N-3, ...
```

Continue while each stop is valid. Stop at the first invalid stop and use the
last valid stop before it.

Examples:

```text
N-1 valid
N-2 valid
N-3 invalid
-> use N-2
```

```text
N-1 invalid
-> use N
```

If every stop down to the origin is valid, use the origin/terminus.

If `g(N, X)` is unavailable, that stop is invalid.

## Previous-stop pin

Immediate previous stop is always `N-1`.

### Arrived-at-previous pin

If:

```text
N-1 reports arrived / 0.0 km
AND
d(N) > g(N, N-1)
```

then place the bus at `N-1`.

### Next-stop correction pin

If the selected distance candidate is `N-1` and:

```text
g(N, N-1) < d(N)
```

then pin the bus at `N-1` even though the candidate's first-row distance might
otherwise place it between stops.

This handles the case where the expanded stop is the bus's next stop, but the
reported distance is inconsistent with the route gap.

## Terminus

If upstream resolution selects the route origin/terminus:

- place the estimated bus at the route's starting stop coordinates
- mark it as at-stop
- do not draw the trail

A mid-route at-stop pin still draws the trail from that stop to the expanded
stop.

## Stale first ETA and second ETA row

The ETA list is not reordered or rewritten for display.

If the expanded stop's first ETA is at least 15 seconds in the past:

```text
now - a(N) >= 15 seconds
```

then:

- If the first row also reports the bus at the stop (`0.0 km`, arrived, or
  leaving), use the **second ETA row** for distance calculation.
- Otherwise keep using the first row.
- Do not run upstream scanning for this decision.

`h(x)` is not used by the new distance-candidate rules. The second-row distance
is used only where a specific fallback calls for it.

## Operators with no proprietary distance

- MTR must never scan upstream, even when the upstream setting is enabled.
- The normal ETA display is unchanged.
- ETA-based upstream scanning behaviour when proprietary APIs are disabled is
  otherwise unchanged.

## Data-source notes

### Citybus current proprietary API

The current implementation uses the older `nwp3` Citybus popup path. Its ETA
text is only `HH:mm`; there are no dates or seconds in the proprietary status
rows.

The newer Citybus `getEta.php` response includes full second-level timestamps,
but it is **not implemented in the app yet**.

### Citybus open data

Citybus open data exposes ETA per stop and route:

```text
/v2/transport/citybus/eta/CTB/{stopId}/{route}
```

There is no KMB-style all-stops route ETA endpoint. A route-wide scan requires
fetching the route stop list and then requesting ETA for each stop.

### KMB open data

KMB provides a route-level ETA endpoint:

```text
/v1/transport/kmb/route-eta/{route}/{service_type}
```

This is used for the KMB timing scan.

## Map behaviour affected by this logic

Implemented separately from the pending scan rules:

- Only the first matching ETA row is used for the estimated bus position.
- The position is projected along route waypoints.
- The camera includes every waypoint between the bus and expanded stop.
- The camera does not refit after the user moves the map.
- The trail is animated only when a bus position is available.
- The trail is hidden at the terminus.
- Mid-route pinned stops keep the trail.
- At-stop positions hide only the zero-length trail; a mid-route pin still
  trails to the expanded stop.

## Rows that are not departures (implemented)

Some routes answer with a service notice instead of an ETA. Two shapes occur:

- `eta: null` with a remark, e.g. 690S
  `服務只限於星期一至五 (公眾假期除外)`.
- a placeholder clock `23:59:59` with the same notice. KMB's proprietary feed
  sends `ex = 2026-11-29 23:59:59` with
  `此路線只於星期一至五提供服務 (公眾假期除外)`.

Neither is an arrival.

A lone `23:59:59` is **not** enough: a real last departure can be due then. This
placeholder only comes from the **KMB proprietary API**; KMB open data sends a
null `eta` with a remark instead, and its times are left untouched.

The placeholder is identified by repeating across the route. A genuine 23:59:59
departure moves with the route and can only repeat at the origin and the next
stop of a circular route, so the app checks one more stop:

```text
placeholder(expanded) =
    a(expanded) == 23:59:59
    AND a(expanded - 2) == 23:59:59
    AND (a(expanded - 1) == 23:59:59 OR expanded - 1 has no usable time)
```

Indexes are 0-based positions in route order, so the origin is `0` and the
terminus is the last entry.

- A middle stop needs **both** neighbours to show 23:59:59. A real departure
  only reaches the stop just after and just before the origin, so it never has
  two matching neighbours.
- The origin has nothing before it, so it reads `expanded + 1` and `+ 2`.
- The terminus reads `expanded - 1` and `- 2`.
- An empty neighbour does not count as matching.

A 23:59:59 that is not confirmed this way stays a real departure.

Rules:

- `isPlaceholderClock` describes a raw `23:59:59`; `isPlaceholderAtStop`
  applies the comparison above in the right direction.
- Only rows from the proprietary feed are checked (`BusEta.kmbProprietary`).
- When the comparison holds, the matching row gets `placeholderEta`, and
  `BusEta.usableEta` is then null. Display and the map use `usableEta`, so a
  flagged row is never drawn as 23:59 and never bounds the scan.
- An unflagged `23:59:59` stays a normal ETA and is shown.
- `BusEta.isNoDeparture` marks notice rows; the clients drop those.

## Bus location (implemented)

`lib/bus/eta/bus_position_resolver.dart` decides which stop the bus is heading
for. The rules come from live KMB and Citybus data.

### Which rows are compared

Rows that are not departures are dropped first: service notices, and the KMB
proprietary `23:59:59` placeholder confirmed by its neighbours (see below).

### Pairing two neighbouring stops

The feeds do not label rows by bus, and the first row at one stop can belong to
a later bus than the first row at the other. `compareStopPair` therefore tries
the first/first, first/second and second/first pairings. A pairing counts when:

```text
a(downstream) > a(upstream)
AND c(downstream) > c(upstream)
AND |(a(downstream) - a(upstream)) - (c(downstream) - c(upstream))| <= 10 s
```

A row that exists on only one side is not compared with anything; it simply has
no second opinion. One row on each side compares as `a`/`c` only.

### Walking towards the origin

The walk starts at the stop above the expanded stop and moves towards the
origin while each pair belongs to the same bus. It ends at:

- **a stop with no rows** - the stop below it is the next stop;
- **a pair that disagrees** - the next stop is the stop just below the break;
- **the furthest stop the distance column reports reached** - the bus cannot be
  heading for a stop before one it has already passed.

### Distance

Distances are raw for every operator; the old Citybus `-0.05 km` adjustment is
gone.

KMB proprietary distances confirm the stops already reached by walking `N-1`,
`N-2` and up: each stop above must read a smaller distance than the one below
it, and the walk ends at the first stop that is missing, zero, or not smaller.
That furthest confirmed stop bounds the answer from below.

A positive distance alone never proves the bus is still approaching a stop,
because the feed keeps it at stops already passed. The bound therefore only
moves the answer towards the terminus, never towards the origin.

### One answer

The map marker and the upstream notice both come from the same
`resolveUpstreamTarget` call, so they cannot point at different stops. With
upstream scanning off, the marker simply uses the expanded stop.

### Operators

- MTR never scans upstream; its ETA is route-level only.
- Citybus uses open data for times and its proprietary feed for distances.

