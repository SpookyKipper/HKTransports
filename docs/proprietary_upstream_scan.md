# Bus position and upstream scan rules

Status: implemented. This note describes what the app runs, not what was
planned: `lib/bus/eta/upstream_walk.dart` reads one route's rows and resolves
the stop, `lib/bus/eta/bus_position_resolver.dart` holds the rules it applies,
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
| `g(A, B)` | Along-route waypoint distance between stops `A` and `B` | `_routeGapMeters`, which only ever computes `g(N, N - 1)` |

Distances are in kilometres, `g` in metres. `abs(x)` means absolute value.

Open-data route ETAs are keyed by the **1-based** stop sequence the feed uses;
the app's own indexes are 0-based route positions. Both appear below, so read
the key with the source.

## Rows that are not departures

Two shapes carry no departure. Neither is ever compared or shown as a time,
but neither is thrown away either: a notice is drawn as its own text when the
stop has nothing else, and a placeholder row stays in the list with its flag
set.

- service notices (`eta: null` with a remark, e.g. 690S
  `服務只限於星期一至五 (公眾假期除外)`, `沒有預定班次`, `尾班車已過本站`);
- the KMB proprietary `23:59:59` placeholder, once its neighbours confirm it.

The row readers skip both: `_firstEta`, `_rowsForStop`, `_rowsForOpenStop` and
`isDisplayableEtaRow`.

### The `23:59:59` placeholder

Only the **KMB proprietary** feed sends `23:59:59` for a stop with no
departure. KMB open data sends a null `eta` with a remark instead, and its
times are left untouched, so a lone `23:59:59` stays a real last departure.

A genuine `23:59:59` departure moves with the route: it can only repeat at the
origin and the next stop of a circular route. The placeholder repeats
everywhere, so a middle stop needs both immediate neighbours to show it:

```text
placeholder(x) =
    a(x) == 23:59:59
    AND a(x - 1) == 23:59:59
    AND a(x + 1) == 23:59:59
```

The ends of the route have only one neighbour, so the check reaches two stops
instead, and tolerates a missing nearer one:

```text
placeholder(origin) =
    a(origin) == 23:59:59
    AND a(origin + 2) == 23:59:59
    AND (a(origin + 1) == 23:59:59 OR origin + 1 has no usable time)

placeholder(terminus) = the same reading -1 and -2
```

Indexes are 0-based route positions.

`isPlaceholderClock` describes a raw `23:59:59`; `isPlaceholderAtStop` applies
the comparison in the right direction. A confirmed row gets
`BusEta.placeholderEta`, which makes `usableEta` null, so the row is never
displayed as a time and never bounds a scan.

## Pairing two neighbouring stops

The feeds do not label rows by bus: the first row at one stop can belong to a
later bus than the first row at the other stop. `compareStopPair` therefore
tries the first/first, first/second and second/first pairings.

`upstream` is the stop nearer the origin, `downstream` the stop nearer the
expanded stop. The stop pair carries two rows each, and a pairing is one row
from each stop. It counts when its own rows move forward in that order and the
two **first** rows move by the same amount within `etaRowTolerance`:

```text
paired:     paired(downstream)  - paired(upstream)  > 0
counter:    first(downstream)   - first(upstream)   > 0
agreement:  abs(paired move - counter move) <= 10 s
```

The counter is always the first/first pair, whichever pairing is being tried:
`agrees(pairedUpstream, pairedDownstream, upstreamFirst, downstreamFirst)`.
That is what holds a pairing to the row the list shows.

- The first/first pairing is its own counter, so it reduces to the first rows
  moving forward. When both stops carry two rows it additionally has to satisfy
  the same tolerance against the second/second pair.
- Everything else is a mismatch, including equal times and a counter row that
  does not move forward.
- The tolerance is a parameter. Ten seconds fits the feeds that publish
  seconds; the Citybus proprietary popup publishes `HH:mm`, so a walk reading
  it passes `minuteRowTolerance` instead.

## The walk towards the origin

`resolveUpstreamTarget` starts at `N` and moves towards the origin while each
pair of neighbouring stops belongs to the same bus. The answer is:

- **the stop below a stop with no rows** - nothing is known about the stop
  above, so the low end of the confirmed run is the next stop. With nothing
  confirmed at all the answer falls on `N` itself, which is not a bus coming:
  `UpstreamTarget.placed` is false and the banner stays away;
- **the stop below a disagreeing pair** - the next stop lies between them;
- **never below a stop the distance column proved reached** - the bus cannot be
  heading for a stop before one it has already passed.

The last rule is a floor, not a guess: the answer is
`max(confirmed, reachedBound + 1)`, capped at `N`. With nothing proved reached
there is no floor at all.

Index 0 bounds the walk at the origin.

### The bus the walk follows

The pair rule asks whether two stops hold one bus. When the caller can also give
every arrival at every stop (`arrivalsAt`, one `DateTime` per answer, sorted) the
walk follows **one bus by its own clock** instead, and the pair rule is what
answers a stop the clocks cannot:

```text
followed:   the first arrival at N the clock has not left behind
each stop:  the latest arrival at that stop that is not after the rung below it
break:      no arrival that early - the bus does not call there
            or the rung is at most a minute behind the wall clock while the row
            above this stop is further behind it - the bus has left that stop
```

The clock only breaks a hop when the stop below it is still at the clock; a walk
holding rows hours old - a stopped feed, a test fixture - is not judged against
the wall clock at all, and the pair rule answers instead.

KMB answers the whole route from one request, so a per-stop pair is not the only
way to identify a bus: `690` towards 康盛花園 at 22:26 ran one to three minutes a
stop while the timetable behind it ran two to four, which the pair rule read as
two different buses at every stop and answered "the bus is coming here" for the
whole route.

The clock has a granularity of its own, `clockTolerance`, which is not the pair
rule's ten seconds. The KMB proprietary answer and the rows it relays for
Citybus are `HH:mm`, so each stop rounds on its own and one bus can be read a
minute apart from itself. `690` towards 康盛花園 at 22:53 read `23:00` at
景林邨景榕樓 for the Citybus bus and `22:59` for the same bus a stop above; with
ten seconds the first step failed and the walk jumped onto another bus twelve
kilometres back, naming 杜老誌道. A walk reading a minute-rounded answer passes
`minuteRowTolerance`.

`imminentRowTolerance` is the other clock allowance: a row a minute behind the
wall clock is a bus rolling up to its stop, not one that has gone.

### The rows KMB relays for Citybus

On a jointly operated line KMB lists the 城巴 buses it answers for, with the clock
it was told, and open data answers those stops with a null `eta`. `690` towards
康盛花園 at 22:02 had no time at all at stops 20 to 28 in either KMB answer -
its own rows there are 城巴's - so the walk found nothing above and named every
one of those stops the bus's next stop. `walkKmbRoute` therefore takes
`relayedRouteEtas` (from the same proprietary request) as a third time source
next to open data and the proprietary rows, and a stop's arrivals are the merge
of all three.

## Stops the route does not serve

A diversion takes stops off the route, and the feeds say so in place of a
departure: `臨時改道暫停預報` (`Temporary diversion, ETA suspended`) or
`臨時停用` (`This stop is temporarily suspended`). Those stops are not stops of
the route while it lasts, so the walk steps over them — the pair above them is
compared with the last stop the route does serve, and they are left out of the
ladder, the reached walk and the origin traceback alike, through one rule,
`stopIsSkipped`.

Live 296D towards 九龍站 at 18:47: seven stops from 將軍澳隧道轉車站 answered
`臨時改道暫停預報`, open data answered them a row with no time, and the walk read
that row as the end of the chain. Expanding a stop below the block named the
stop just above it as the next one while the bus was still at 尚德總站.

Skipping is safe for the pair rule because that rule asks whether two rows are
one bus, and one bus reaches two stops by the same clock whether or not a third
stop lies between them.

Only the diversion and closed-stop words do it. `尾班車已過本站` is a stop the
route still serves with no more buses tonight, and `沒有預定班次` is a stop whose
bus dropped out of the feed; both stay in the walk. A stop the feed says nothing
about at all is not skipped either — nothing is known there, so the walk still
ends on it rather than stepping over a stop that may be served.

## One walk per operator

`upstream_walk.dart` owns how the rows arrive; everything after that is shared,
so the two operators cannot apply different rules.

| Operator | Rows for the walk | What it costs |
|---|---|---|
| KMB | one route-wide open-data response, keyed by the 1-based stop sequence | one request per scan, reused by the banner and the marker |
| Citybus | one stop at a time, because there is no route-wide ETA | one request per stop read |
| Every other operator | one stop at a time, same as Citybus | one request per stop read |

`walkKmbRoute` and `walkStopByStop` both end with the same four steps: pair the
stops, apply the distance bound, resolve with `resolveUpstreamTarget`, and apply
the previous-stop pin. The per-stop walk stops reading as soon as a pair
disagrees or a stop answers nothing at all, steps over a stop the route skips,
and reads at most `maxUpstreamStops` stops.

The banner, the notice's ETA and the map marker all read the one answer, so a
pinned bus is named by all three instead of the banner pointing at a stop the
dot has already left.

## The distance bound

Distances only confirm a stop the bus has reached. A positive distance never
proves the bus is still approaching, because the feeds keep reporting it at
stops already passed.

### KMB

The proprietary feed reports a distance to every stop, so `furthestReachedStop`
walks `N-1`, `N-2` and up: each stop above must read a **positive distance
smaller** than the stop below it. The walk ends at the first stop that is
missing, zero, or not smaller, and the last stop it accepted is the furthest
one proved reached. Every stop at or below that bound counts as arrived.

### Citybus

There is no route-wide proprietary distance, so the bound is walked over the
stops the per-stop loop already read: each stop's first proprietary row reports
how far the bus still has to go, and the same `furthestReachedStop` turns that
column into the stops it has certainly passed. Without the proprietary feed
there is no distance at all, so the walk is times only.

### A distance that cannot be this departure's

A stop's board answers where the bus it last saw at that stop is, so a departure
still ten minutes out can come back `0 公里` — the bus in front, already at the
stop. Taken as this row's own, that number proves the stop reached and the banner
waves at it for a bus ten minutes away.

`etaDistanceIsStale` is the one place that decides: a reading under
`unarrivedDistanceKm` on a departure `staleDistanceMinutes` or more out belongs to
another bus, and a bus a few streets away keeps its number. The minutes come from
the row itself (`etaSecondsAway`, and `etaMinutesAway` from it) — its own clock
when the feed sends one, and the `9 分鐘` words of a popup that sends no clock at
all.

One such row takes the whole stop with it (`stopDistancesAreStale`): the board
printed its other rows beside that same answer, so none of them can place a bus
either. The stop then has no column at all — the ladder gets no rung there, the
reached rule proves nothing, the stop above has nothing to compare, and the marker
is not drawn from it — because every distance the scan reads arrives through
`etaDistanceKm`, which reads this rule.

At the viewed stop the answer is blunter: nothing upstream is read at all. The
page asks for no stop above, and the banner and the marker have no column to come
from, so the row's own times are all there is. A walk there would only be the
times of this stop compared with a column that cannot place a bus.

### The ladder the column shows

The reached rule cannot see a bus that is several stops below the expanded stop:
every stop between it and `N` still has its time to come, so `_reachedDistanceKm`
drops those rows and the walk ends on its first step. `distanceLadder` reads the
column the other way round and looks for the shape only one bus can produce: the
stops it has not served yet, whose distance climbs towards `N` while their times
never run later towards the origin. Its lowest stop is the stop that bus reaches
first, so the answer cannot be further along than it, and inside the run the
column also confirms the pairs the times alone split.

A stop the reached rule already proved served starts nothing: its row belongs to
whatever bus is next there, and its distance was measured on that bus's road.

The column belongs to the bus the walk follows, so `distanceLadder` starts from
the departure the walk anchors on (`from`) rather than from whichever row the
list happens to open with, and a row within `imminentRowTolerance` of that
departure counts as its own because open data carries seconds and the
proprietary answer the minute. `690` towards 康盛花園 at 22:57 showed a Citybus
departure three minutes out and, behind it, a KMB trip 24 minutes out whose rows
are the only ones carrying distances. Read from the row the list opened with,
the ladder's lowest stop was 11 and every stop down to 4 named 11 while the
Citybus bus was already at 20; read from the bus the walk follows there is no
column at all, and the clocks answer 21.

The lowest stop is a **ceiling**, unless it reads zero. A bus standing there has
left it, so the answer is the next stop, which is a floor as well, next to the
floor the reached bound gives.

Live `290A` towards 彩明 at 22:09, distances and times from the proprietary feed,
read at 秀茂坪邨秀安樓 (23). 秀茂坪邨秀逸樓 (22) read `0 公里`, so the bus stood
there and the answer was 23:

| Stop | Distance | First row | Second row |
|---|---|---|---|
| 21 秀茂坪邨秀樂樓 | 4.660 km | 22:27 | 22:42 |
| 22 秀茂坪邨秀逸樓 | **0 km** | 22:11 | 22:28 |
| 23 秀茂坪邨秀安樓 | 0.322 km | 22:11 | 22:28 |
| 24 上秀茂坪 | 1.857 km | 22:14 | 22:31 |

The same capture read at 秀茂坪邨秀樂樓 itself (21) shows a ladder with no zero
in it, and the bus 584 m short of stop 12:

| Stop | Distance | First row | Second row |
|---|---|---|---|
| 11 | 4.240 km | 22:25 | 22:45 |
| 12 | 0.584 km | 22:12 | 22:28 |
| 13 | 1.432 km | 22:13 | 22:29 |
| 14 | 1.993 km | 22:15 | 22:31 |
| 19 | 3.994 km | 22:24 | 22:39 |
| 20 | 4.225 km | 22:25 | 22:41 |
| 21 | 4.660 km | 22:27 | 22:42 |

Stop 11 reads 4240 m for the bus ahead, at 22:25 against the 22:12 of the run, so
the run starts at 12 and 12 is the answer. The first rows move 60, 60 and 120 s a
hop while the second rows move 120, 60 and 60 s, so the pair rule splits stops 19,
20 and 21, so the times alone stop on the walk's first step and name 秀茂坪邨秀樂樓
itself, nine stops past the bus.

### Another trip's bus

KMB marks every proprietary row with the service type of the bus serving it
(`bus_service_type`), and on a special trip that is usually not the page's own.
Live `290A` from `上秀茂坪`, the service type 2 page, at 15:30:

| Stop | `bus_service_type` | Rows |
|---|---|---|
| 1 `上秀茂坪總站` | 2 | `16:20 尾班車`, no distance |
| 2 `秀茂坪邨秀明樓` | 1 | 15:32 at 0.6 km, 15:56 at 7.8 km |
| 3 `秀茂坪邨秀富樓` | 1 | 15:33 at 0.9 km, 15:58 at 8.1 km |
| 4 `秀茂坪商場` | 1 | 15:36 at 1.1 km, 16:00 at 8.3 km |

Only the trip's own first stop answers with a type 2 bus. Everything below it is
a regular `彩明` trip passing through, and that trip's road begins about six
kilometres before this page does, which is why those rows carry 0.6 to 8.3 km to
a stop that is under a kilometre from the first one.

So a row from another service type is a bus on another trip (`otherServiceBus`),
and its distance says nothing about this route: it neither places the marker nor
confirms a stop reached in the column. The times are still shown, because those
buses do arrive at these stops.

### The trip type on every row

A line that runs both kinds says which trip each row belongs to: `常規班` /
`Regular` or `特別班` / `Special`, on every row, on the regular page and on the
special one alike. The number is kept on the row (`busServiceType`) rather than
only turned into [another trip](#another-trips-bus), because the reader needs to
see which trip an arrival is.

The labels are shown only where the line actually has a variant in the direction
being read. A special trip either starts later or ends early, so it shares one of
the line's two ends, and `BusDatabase.hasServiceVariant` looks for another entry
of the same number and bound, of a different service type, that shares the first
stop, the last stop, or a terminal name when the terminus answers with another
stop id. `290A` outbound qualifies (`彩明` to `荃灣西站` and `上秀茂坪` to the same
`荃灣西站`); `290A` inbound has no special trip, so its rows say nothing.

Rows from the open-data feed and from Citybus carry no service type, so they show
no label rather than claiming to be regular.

### A stop still waiting for its bus

The column can also describe a different bus than the row the app is announcing
while both run the same trip, and a feed without a service type (Citybus) has no
other way to say so. A stop whose own row is still ahead of the clock has not
been served, and `_reachedDistanceKm` returns nothing for it: the walk stops
there and no stop above it counts as reached.

Live `290A` 特別班, stop 4 `秀茂坪商場` at 14:55, with the distances read as the
column used to read them:

| Stop | Row the app follows | Distance |
|---|---|---|
| 1 `上秀茂坪總站` | nothing published | none |
| 2 `秀茂坪邨秀明樓` | 15:16 | 6.253 km |
| 3 `秀茂坪邨秀富樓` | 15:18 | 6.482 km |
| 4 `秀茂坪商場` | 15:19 | 6.734 km |

The distances fall towards the origin, which is the shape of a stop the bus has
passed, but every row was served by a regular trip and the row the list followed
had not even left the origin. Read on its own the column claimed stops 2 and 3
reached and pulled the banner one stop past `秀明樓`; the times name `秀明樓` and
that is the answer.

The same stop reads `0 km` while its row is ahead only when the position has
dropped out, which is what the traceback in
[A trip that has not left](#a-trip-that-has-not-left) is for.

### When there is nothing to scan with

There is one fallback and it belongs to the marker: with no row to place it, or
no distance on that row, the dot is simply not drawn. The banner and the notice
still report the stop the times named.

- KMB: when the route-wide open-data response fails, the walk falls back to
  reading stops one at a time, so the banner keeps working.
- Citybus: without its proprietary feed the walk runs, the banner shows, and
  nothing is drawn on the map.

## At stop

`etaBusAtStop` accepts any of:

- a KMB proprietary distance below `0.05 km` (`etaArrivedAtStop`);
- a status text saying so: `已到達`, `已到站`, `arrived`, `正在離`, `leaving`,
  `departing`;
- a distance of `0 km` or less.

Citybus distances are used raw. The old `-0.05 km` adjustment pushed the
marker short of the stop and must not come back.

## A trip that has not left

Citybus answers `未開出` and KMB `預定班次` on every stop of a trip that is still
waiting at the starting stop. Its times then repeat up the route, and the pair
rule reads two neighbouring stops that show the same clock as two buses, so a
walk led by times alone names a stop the bus has never reached.

The mark is not proof on its own: a bus whose position has dropped out reports
the timetable at every stop too, and that bus left long ago. So the mark only
tells the walk to keep reading towards the origin, and the traceback decides:

```text
a row at every stop on the way           (a missing stop confirms nothing past it)
times never go backwards towards the origin
the origin's departure has not passed
```

All three hold: the origin is the answer, the banner takes its `開出` wording
with the origin's time, and the dot sits there, marked at-stop. Fail any of
them and the answer stays where the times put it.

The per-stop loop keeps reading past a disagreeing pair while the mark is set,
which is what lets the traceback reach the origin at all; it is still bounded by
`maxUpstreamStops`, so a stop further than that from the origin is not confirmed.
KMB's route-wide response already holds every stop.

### When the first stop is not the origin

The answer that lands on the list's first stop says the bus is still standing
there, ready to leave it, so `originAnswerIsUnconfirmed` takes it back when
either fact about that item contradicts it:

- **the item does not print `1`.** Citybus numbers a line's two directions on
  from each other, so route 14's 赤柱炮台 departures open at `24` and the
  twenty-three stops above them are in no list the scan reads. The walk cannot
  have reached the line's own origin, so it never confirmed one.
- **the item reports a distance.** That number is road between the first stop and
  the second, so a bus measured there has left the origin and the row is one
  pulling in, not a departure.

Either way the app says nothing — neither the banner nor the marker — rather than
name a departure it cannot place, and the rows underneath keep counting down
whatever is on its way. A distance at any other stop changes nothing.

## Previous-stop pin

The pin is a fallback for a stop whose own row cannot say the bus is coming.
`_stopWaitsForItsBus` reads that row: a positive distance and a time that has not
passed means the bus is on its way to `N`, so `pinnedAtPreviousStop` returns
false whatever the stop above reports. A row with no distance at all is read
from its clock instead — a feed that reports distances reports one at every stop
its bus is still to call at, so a row without one is a times-only row, not a bus
that has arrived, and one still ahead keeps the pin. A row already past, a row
with a zero distance, and a row served by another trip do not count, and the pin
may hold the bus above.

KMB 290A at 銀澳路·新寶城 read `16:21 · 5 分鐘 · 1.4 公里` while 將軍澳廣場, the
stop above, still reported its own earlier bus arrived. The feeds keep a row at
a stop just served, so that arrival belonged to the bus that had already left,
and the pin named a stop this bus had passed. The row with a time to come is
this stop's own bus, and the banner follows it.

A row can do more than keep the pin off. `_stopIsImminent` reads the expanded
stop's row and asks for a distance plus an arrival within `imminentArrival`, one
minute. That row is this stop's own bus rolling up to it, so the answer becomes
`N` however the rows above agree with each other, and the banner says
`準備揚手啦`. The minute is the feed's own resolution: a row the page shows as
`<1 分鐘` carries `HH:mm`, so it can be a minute behind the clock while the bus
is still short of the stop, which is why the clock alone is not the test
(`etaWaitsForItsBus`).

Two rules hold the bus, and they differ in what they move.

`previousStopHasRoadLeft` caps the answer at the stop above:

```text
d(N-1) >= 0.1 km  and  the row at N-1 still waits for its bus
    ->  the answer is at most N-1
```

The bus reaches `N` through `N-1`, so a stop above that still reports a tenth of
a kilometre or more is a stop the bus has not got to, and `N` cannot be the next
one whatever `N`'s own row says. Under 50 m is a bus standing on the stop and
under 100 m is inside the feed's rounding, so neither counts as road left. The
cap is a cap and not a force: a walk that placed the bus further back keeps its
own answer.

KMB 296D towards 九龍站 read M+ as `0.4 公里` at `13:20` while 香港故宮文化博物
館, the stop below it, read `0.7 公里` at the same minute. One bus, both stops
still to come, and the minute had already reached the clock — which the reached
rule read as M+ served and pushed the answer onto the expanded stop, so the
banner waved at a stop the bus was 400 m short of. The row at `N-1` is the bus
the walk follows, not the one the list prints first: a stop's rows are not
ordered by bus, and reading a later bus's 5.6 km made the stop above look
further away than `N` (`followedRowAt`). M+ is the next stop, one stop left.

The row's clock decides whether that stop still holds the bus: a row a minute in
the past is the bus that has gone, and the answer then moves on to `N`.

`pinnedAtPreviousStop` is the answer's: when `N-1` reports arrived and nothing at
`N` says a bus is coming, the bus stands on `N-1`, so `N` is the stop it calls at
next. The answer is `N` and the banner reads it as `準備揚手啦`; the dot goes to
`N-1` and is drawn marked at-stop, because a stop the bus is standing on cannot
be its next one.

`distanceOverflowsTheLeg` is the marker's alone:

```text
d(N) * 1000 > g(N, N-1)
```

The bus reaches `N` from `N-1`, so the road it has left to `N` is that leg. A row
asking for more road than the leg puts the bus at or behind `N-1`, and the dot is
drawn on `N-1`, marked at-stop, instead of being interpolated somewhere up the
route the walk has not placed it. A row asking for less is a bus inside the leg,
and the distance draws it there on its own. The answer the walk reached is what
the times said and does not move; a walk that placed the bus further back than
`N-1` keeps its own answer and the dot the distance draws.

Neither rule applies while the expanded stop's own row still waits for its bus
([`_stopWaitsForItsBus`](#a-stop-still-waiting-for-its-bus)), and neither applies
while the expanded stop is the nearer of the two.

Neither case applies while the expanded stop is the nearer of the two:

```text
d(N) < d(N-1)   ->   N is the stop the bus is heading for
```

`d(N-1)` is not proof the bus is still at the stop above, because the column
keeps a positive distance at stops already passed. When `N` reads the lower of
the two numbers, the bus is closer to `N`, so the walk's answer becomes `N`, the
banner names it and the dot sits on the way to it. `expandedStopIsNearest` is
that comparison, `pinnedAtPreviousStop` and `_pinIfPreviousStopHoldsTheBus` read
it, and both outputs take the result from the one answer.

Both distances are read from the row of the bus the walk follows at each stop
(`followedRowAt`, then `etaDistanceKm`), so the comparison is between two stops
rather than between two different rows of one stop. A missing distance on either
side leaves the comparison undecided.

The pin needs `g`, so a route without waypoints can only pin on an arrival. It
reads the stop above, so it only exists while upstream scanning is on.

### A board that says the bus is here

`已到達` and `即將到達` are the board's words for a bus at the stop, and beside a
clock for the same bus they only hold for the minute they describe: from
`staleArrivedStatusSeconds` (61 s) out they belong to the bus in front, and the
row drops them (`etaStatusLabel`) and counts down from its own clock
(`citybusWaitLabel`). A `即將到達` in the minutes field is judged the same way.
Under the minute the words stay, because a board that says the bus is at the stop
and a clock that says twenty seconds is one moment read two ways.

### A stop shown as arrived

A row whose stop is already reached cannot be the next stop, and the page draws
that row as `已到達`. So the answer walks past every stop whose own row says the
bus is there, up to the expanded stop, whichever rule above put it there
(`_pastArrivedStops`). The same predicate backs the label, the stale-row switch
and the pin: `etaBusAtStop` reads a KMB distance under `0.05 km`, the Citybus
popup's `已到達` / `正在離開` / `departing`, and a distance of `0 km` or less.

Only a proprietary feed can say a bus is at a stop at all, because it is the
distance that marks the arrival. Open data carries neither a distance nor a
status, so a times-only walk has nothing to move past, and a stop reading
`0.04 km` still ends the walk where the ordinary rules put it.

## The banner at the viewed stop

`N` can be the answer itself: the rows disagree on the leg between `N-1` and
`N`, the distance column puts the bus nearer `N`, or the bus has already
reached `N-1`. The banner has something to say there as well, and
`_UpstreamEtaBanner` carries the wording for it (`準備揚手啦`,
`Get ready to wave!`; the rail and ferry versions replace it).

`upstreamEtaNoticeFrom` therefore only refuses a stop *below* `N`. A row whose
time has already passed is refused too, because the banner could only repeat a
bus that is gone; a row still to come keeps its banner, including one that
reports the bus standing at the stop, where `準備揚手啦` is exactly right.

The one other way to be told `N` is the answer is the stop above holding the bus
(`busAtPrevious`). A bus standing at `N-1` calls at `N` next whatever `N`'s own
row says, so the banner says to wave even when that row is a minute behind the
clock or carries no distance at all.

Making this a `>=` comparison is what removed the banner on live data: KMB 290A
at 將軍澳廣場 with a bus six minutes out resolved to the viewed stop, the notice
was thrown away, and nothing was drawn above the rows. Suppressing it again on
an arrival took the banner off a stop whose bus was standing there.

## The reload press and the cycle

The refresh cycle and the reload button both re-read the expanded stop, and both
read nothing from before them: `_fetch` drops the KMB route answer and the
Citybus popup memory whenever it is asked for a cycle's rows, and hands the same
`useUpstreamCache: false` to `_resolveMapBusTarget` so the marker's walk cannot be
placed from rows fetched before it. A press also clears this page's own memory of
a stop.

The popup memory used to outlive the cycle, on a flat ninety seconds: at the
default thirty second interval two cycles out of three redrew the same rows, so
the countdown ran out and the list did not move. Every memory now follows
`cycleCacheTtl`, one cycle less a second — the tick lands a request's latency
after the answer was stored, so an answer kept for a whole interval is still
inside it when the next tick asks. That memory is still what keeps the banner and
the marker from reading one stop twice, because a scan reads a stop within a
second or two of itself.

The banner follows the same fetch: `_scanUpstreamEta` runs after the rows are in
hand, so a press or a cycle recalculates the answer from the route-wide KMB
response and the Citybus popup as they stand now.

Answers with no memory are always this cycle's: Citybus and KMB open data, NLB,
GMB, MTR and the ferries keep nothing between reads. The MTR Bus schedule is the
one client with a memory of its own, and it is handed the same cycle length.

## Stale first row

`_normalise` sorts and de-duplicates every fetched list once, by usable time.
Nothing is reordered afterwards, so a stale first row is not moved to the back
by the page. When the first row is 15 seconds or more in the past (`_staleEta`)
and that bus is at the stop, the second row is the bus still coming, so
`_currentEta` follows the second row instead.

That switch happens before the scan. If the row the app follows is itself
15 seconds past, the marker uses that row's distance at the expanded stop and
no scan runs at all: there is no bus left to place.

## Terminus

When the walk resolves to the origin, the bus is placed at the starting stop,
marked at-stop, and no trail is drawn. A mid-route at-stop pin still trails
from that stop to the expanded stop.

## Toggles

- **The entry points check the upstream toggle themselves**: `walkKmbRoute`,
  `walkStopByStop`, `resolveUpstreamTarget`, `findUpstreamEtaNotice`,
  `_resolveUpstream`, `_scanUpstreamEta` and `_resolveMapBusTarget`. No caller of
  those is trusted to have checked it. The helpers below them
  (`furthestReachedStop`, `_rowsForStop`, `_upstreamStopEtas`,
  `_rowReportsAtStop`, `_fetchRouteStopEtas`) take no toggle and are only
  reached through those entry points.
- Upstream off: the expanded stop's own row and distance are the only inputs.
  The walk and the pin read no neighbouring stop, so the pin has nothing to
  check either. The `23:59:59` check is the one exception: it reads cached rows
  one or two stops away, because it has to know whether the expanded stop's own
  clock is the placeholder before anything is drawn.
- Proprietary off, upstream on: the ETA walk still runs, but no distance means
  no marker. Only `kmb` and `ctb` can carry a marker at all.
- The proprietary endpoints and upstream scanning are independent settings.
- MTR never scans upstream; its ETA is route-level only.

## One answer

`_resolveUpstream` resolves once per expanded stop and both the banner and the
marker read that answer: `upstreamEtaNoticeFrom` for the text, `_mapTargetForWalk`
for the dot. Neither re-resolves on its own, so they cannot name different stops.

The previous-stop pin is part of the walk, not a correction applied afterwards:
when the stop above holds the bus, the answer is that stop and
`UpstreamTarget.pinnedAtPrevious` is set, so the banner says the bus is at the
stop above and the dot is drawn there as at-stop.

## What the map draws

- The estimated bus sits at the distance the resolved row reports, projected
  along the route waypoints. A row whose bus runs another service type is not
  drawn at all (see [Another trip's bus](#another-trips-bus)): its distance was
  measured on that trip's road, which can begin before this route does, so no
  point on this line stands for the bus and the dot is left off.
- Expanding a stop centres the camera on that stop alone; the bus is not pulled
  into view, and the camera does not refit once the user moves the map.
- The bus button beside the favourite star fits the expanded stop and the bus
  together, including every waypoint between them, so the reader sees how far
  the bus still has to come. The button is hidden while the map has no dot to
  fit, which the map itself reports: it is the only place that knows whether a
  distance lands on this route's road. Pressing it can then only refit the stop
  that is already centred, so nothing offers that press.
- The page still answers `沒有可顯示的巴士位置` / `No bus position to show` if the
  dot goes missing between the press and the camera move. This is the case with
  no row to place: no waypoints for the route, an operator whose rows carry no
  distance, a row the app cannot use as a departure, or a bus on another service
  type, whose distance this route cannot hold.
- The estimated bus is only drawn when the reader turns the setting on: it is
  off by default, and turning it on warns that bus distance information may be
  delayed, so the position is for reference and the reader should reach the stop
  early. The dot is placed from a distance the feed publishes in steps, so it
  can sit behind a bus that has left or ahead of one still coming.
- The trail runs from the bus to the expanded stop and needs at least 5 m of
  road ahead; anything shorter is the stop itself and draws no trail.
- The trail is animated unless the bus is at the terminus, and is drawn over a
  halo in the theme's surface colour so it reads as a raised band against the
  route line.
- The trail is dropped while the camera moves, whether the reader drags, zooms
  or the page fits the map itself, and comes back when the camera reports itself
  idle. Its segments are laid along the route for one camera, so a pan or a zoom
  under them slides the band over the map. The dot stays: a point needs no fixed
  camera to sit still.
- Idle is not the only way back. A gesture can end on the frame the page starts
  a fit, and the idle that follows belongs to neither move, so 400 ms without a
  camera event counts as stopped too; without that, the band stayed off until
  the next pan.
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
is where the KMB walk gets its times, for the banner and the marker alike: the
comparison must see every stop, and the proprietary feed answers one stop at a
time. A failed route request falls back to reading stops one at a time.

### KMB proprietary

The AES-signed v3 route ETA response, keyed by the 0-based route stop index. It
carries `dis` distances (metres, divided by 1000 into kilometres), the `ex`
timestamps that produce the `23:59:59` placeholder, `ol` occupancy and `wifi`;
`eta_seq` is not part of the payload, the app derives it from row order. The
seed arrives as `--dart-define=KMB_ETA_SEED` and is never committed.

The sequence list is `0` to `stops - 2` plus a `999` entry for the terminus,
chunked 32 at a time: `ceil(stops / 32)` signed POSTs, retried once on `403`.
There is never a per-stop proprietary request.

### Citybus proprietary

The `nwp3` popup path, session-registered. It reports a status text and a
distance per row, but only an `HH:mm` clock: no date and no seconds.

### Citybus open data

```text
/v2/transport/citybus/eta/CTB/{stopId}/{route}
```

Per stop and route; there is no KMB-style route-wide endpoint, so a Citybus
walk fetches each neighbouring stop. With the proprietary feed on, the rows
come from the `nwp3` popup and carry both the minute clock and the distance;
with it off, the times come from open data and there is no distance, so nothing
is drawn on the map.

Citybus drops a stop's rows while it re-publishes them, so an answer with no
Citybus row is not a stop with no bus. `shouldRetryCitybusShortly` asks again
`citybusShortRetry` (one second) later, twice per visit, and then leaves the
stop to the user's interval: a stop that stays empty is a stop with no bus, and
a second is what catches the next publication. The count belongs to the visit
and starts again when the page or the stop on it changes, so every newly opened
stop gets its two tries. The route page, the home tiles and the pinned stops
bar call the same function, so a stop is never treated differently because of
where it is shown; the bar keeps one count per pin, because one pinned stop can
be publishing while another is not.

## Not implemented

These were part of earlier revisions of this note and are **not** in the code:

- **Waypoint-gap candidate validation.** Comparing
  `abs((d(N) - d(X)) - g(N, X))` against a `0.0005 km` (KMB) or `0.05 km`
  (Citybus) tolerance, with the candidate order `N-6`, `N-5`, `N-4`, then
  `N-3`, does not exist. No code path compares a feed distance with a waypoint
  gap at those tolerances. The walk proves reached stops from monotonic
  distance growth and lets the times decide the next stop; the only gap
  comparison left is the previous-stop pin, which has no tolerance.
- **Second-level Citybus times on the proprietary feed.** The `nwp3` rows carry
  an `HH:mm` clock only, so when that feed is on the Citybus walk compares at
  `minuteRowTolerance` and cannot see a departure that moved by less than a
  minute. Reading Citybus open data for the times and the popup only for
  distances would fix that, at one extra request per stop; it is not done.
- **Citybus distances past the expanded stop.** The bound walks the stops the
  scan already read, so it is capped by `maxUpstreamStops` rather than by the
  whole route, unlike KMB's route-wide distance column.
