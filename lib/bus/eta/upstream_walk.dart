/// One upstream answer per route, shared by the banner and the map marker.
///
/// KMB and Citybus answer differently: KMB sends every stop from one request,
/// Citybus one stop at a time. The walk itself is the same for both, so the
/// two operators differ only in how the rows arrive. See
/// `docs/proprietary_upstream_scan.md`.
library;

import 'package:hktransports/bus/eta/bus_position_resolver.dart';
import 'package:hktransports/bus/eta/eta_display.dart';
import 'package:hktransports/bus/eta/eta_models.dart';

/// How many stops above the expanded one a per-stop walk may read.
///
/// Citybus has no route-wide ETA, so every step is a request. Ten covers the
/// gaps between buses the app has seen on live data, and caps the traffic when
/// a route answers with rows at every stop.
const int maxUpstreamStops = 10;

/// How far two rows may drift apart and still describe the same bus when the
/// feed reports minutes rather than seconds.
///
/// Citybus' proprietary popup answers `HH:mm`, so two neighbouring stops can be
/// rounded a minute apart by nothing more than when each was published. Reading
/// that feed with the ten second rule would split one bus into two.
const Duration minuteRowTolerance = Duration(minutes: 1);

/// What one walk found: the stop the bus is heading for, the rows it compared,
/// and the raw rows those came from.
class UpstreamWalk {
  const UpstreamWalk({
    required this.target,
    required this.rows,
    required this.stopRows,
    required this.originDistanceKm,
  });

  final UpstreamTarget target;

  /// The two rows compared at each stop the walk read.
  final Map<int, StopEtaRows> rows;

  /// The rows the marker reads at each stop: the proprietary rows when that
  /// feed answered, because they are the ones that carry a distance.
  final Map<int, List<BusEta>> stopRows;

  /// How far the list's first stop says the bus the walk follows still has to go
  /// to it, or null when that stop reports no distance — or when the walk never
  /// read it.
  ///
  /// A number here is road between the first stop and the second, so a bus
  /// measured there has left the origin and the row is one pulling in: the
  /// answer cannot name the first stop as the one the bus departs from. See
  /// [originAnswerIsUnconfirmed].
  final double? originDistanceKm;
}

/// The distance a row may be read as, or null when the number cannot be this
/// departure's.
///
/// Every distance the scan reads comes through here — the ladder, the stops the
/// column proved reached, the pin above the answer and the marker — so
/// [etaReadableDistanceKm]'s judgement is one rule in one place: a reading that
/// belongs to another bus leaves the row read by its times alone.
///
/// Used as reported for every operator. Citybus distances used to be shortened
/// by 0.05 km; the live data showed that adjustment pushing the marker short of
/// the stop, so it must not come back.
double? etaDistanceKm(BusEta? eta) =>
    eta == null ? null : etaReadableDistanceKm(eta);

/// The earliest two arrivals among the rows each answer holds for a stop.
///
/// The feeds overlap and none of them is the whole list: open data answers a KMB
/// trip, the proprietary answer adds the clock of the bus KMB is tracking, and
/// the relayed rows carry the Citybus buses KMB answers for. The walk follows
/// the bus the list opens with, and that bus may come from any of the three.
StopEtaRows? _earliestArrivals(Iterable<List<BusEta>?> answers) {
  final List<DateTime> times = <DateTime>[
    for (final List<BusEta>? rows in answers)
      for (final BusEta row in rows ?? const <BusEta>[])
        if (row.usableEta case final DateTime time) time,
  ]..sort();
  if (times.isEmpty) return null;
  return StopEtaRows(
    first: times.first,
    second: times.length > 1 ? times[1] : null,
  );
}

/// Every arrival at a stop, in the order the buses reach it.
///
/// A stop's rows are not in that order: KMB lists a trip at a time, and 690 read
/// 柯布連道 as `21:49:34` before `20:59:40`. The walk follows the bus the list
/// opens with, so it reads them sorted.
List<DateTime> arrivalsAt(List<BusEta>? etas) {
  return <DateTime>[
    for (final BusEta row in etas ?? const <BusEta>[])
      if (row.usableEta case final DateTime time) time,
  ]..sort();
}

/// The arrival the walk follows at a stop: the earliest one still to come.
///
/// A row the feed leaves a minute behind the clock is a bus rolling up to the
/// stop, not one that has gone, so [imminentRowTolerance] keeps it. When every
/// row at the stop is behind the clock, the earliest is still the row the list
/// opens with.
DateTime? followedArrival(List<DateTime> arrivals, DateTime now) {
  final DateTime cutoff = now.subtract(imminentRowTolerance);
  for (final DateTime arrival in arrivals) {
    if (!arrival.isBefore(cutoff)) return arrival;
  }
  return arrivals.isEmpty ? null : arrivals.first;
}

/// The two rows the walk compares at a stop, from one route-wide ETA list.
///
/// A row that carries no departure time is not a time at all, so it takes no
/// part in the comparison.
StopEtaRows? stopRowsFromRouteEtas(List<BusEta>? etas) {
  if (etas == null) return null;
  DateTime? first;
  DateTime? second;
  for (final BusEta row in etas) {
    final DateTime? time = row.usableEta;
    if (time == null) continue;
    if (first == null) {
      first = time;
    } else {
      second = time;
      break;
    }
  }
  if (first == null) return null;
  return StopEtaRows(first: first, second: second);
}

/// The first row at a stop that carries a departure time, else that stop's
/// first row.
///
/// The proprietary feeds answer with notice rows that have no time but do have
/// a distance, and the distance is what places the marker.
BusEta? firstRowWithTime(List<BusEta>? etas) {
  if (etas == null || etas.isEmpty) return null;
  for (final BusEta eta in etas) {
    if (eta.hasUsableEta) return eta;
  }
  return etas.first;
}

/// The first row at a stop that is a departure.
BusEta? firstDepartureRow(List<BusEta>? etas) {
  for (final BusEta eta in etas ?? const <BusEta>[]) {
    if (!eta.isNoDeparture && eta.hasUsableEta) return eta;
  }
  return null;
}

/// Whether the feed says this route does not call at a stop.
///
/// A diverted route leaves the stops it no longer calls at with a notice in
/// place of a departure: 296D towards 九龍站 at 18:47 answered `臨時改道暫停預報`
/// at seven stops between 唐明街公園 and 將軍澳隧道轉車站, which is `Temporary
/// diversion, ETA suspended` in English. Those stops are not stops of the route
/// while the diversion runs, so the walk passes over them instead of ending on
/// them: ending there named 唐明街公園 as the stop the bus was heading for while
/// the bus was really at 將軍澳隧道轉車站.
///
/// A stop the feed says nothing about at all is a different thing and is not
/// skipped: nothing is known there, so the walk still ends on it rather than
/// stepping over a stop it may be serving.
bool stopIsSkipped(List<BusEta>? rows) {
  for (final BusEta row in rows ?? const <BusEta>[]) {
    if (isRouteSkipRemark(row.remarkEn, row.remarkZh)) return true;
  }
  return false;
}

/// [stopIsSkipped] for the stops a walk has already read.
bool Function(int index) servedStops(Map<int, List<BusEta>> stopRows) {
  return (int index) => !stopIsSkipped(stopRows[index]);
}

/// The nearest stop below [expandedIndex] that the route serves, or -1.
///
/// The pin and the imminent check compare the expanded stop with the stop
/// above it, and a skip means that stop is one the route does not call at, so
/// the comparison moves to the first stop it does.
int nearestServedStopBelow(Map<int, List<BusEta>> stopRows, int expandedIndex) {
  for (int index = expandedIndex - 1; index >= 0; index--) {
    if (!stopIsSkipped(stopRows[index])) return index;
  }
  return -1;
}

/// The row at a stop that belongs to the bus the walk is following.
///
/// The feeds do not label rows by bus, and a stop's list is not always in
/// arrival order, so the row a stop opens with can belong to another bus than
/// the one the walk follows. The row wanted is the last one whose clock is not
/// after the clock the walk follows at the expanded stop: going towards the
/// origin that bus arrives earlier than the one below it, and every bus ahead of
/// it arrives earlier still. The feed rounds to the minute, so a row up to a
/// minute after the followed clock still counts as that bus's own.
///
/// Without a followed clock, or without times at all, the stop's first row that
/// carries a time is the only one to go on.
BusEta? followedRowAt(
  Map<int, List<BusEta>> stopRows,
  int index,
  DateTime? anchor,
) {
  final List<BusEta>? rows = stopRows[index];
  if (rows == null || rows.isEmpty) return null;
  final BusEta? first = firstRowWithTime(rows);
  if (anchor == null) return first;
  final DateTime limit = anchor.add(minuteRowTolerance);
  BusEta? best;
  for (final BusEta row in rows) {
    final DateTime? time = row.usableEta;
    if (time == null) continue;
    if (time.isAfter(limit)) continue;
    if (best == null || time.isAfter(best.usableEta!)) best = row;
  }
  return best ?? first;
}

/// Whether a stop's board reports a distance that cannot be the departure beside
/// it, which leaves the whole stop without a distance (see
/// [stopDistancesAreStale]).
bool _stopDistancesAreStale(Map<int, List<BusEta>> stopRows, int index) =>
    stopDistancesAreStale(stopRows[index] ?? const <BusEta>[]);

/// The distance the row of the followed bus at one stop reports, read the way
/// the marker reads it.
///
/// The stop above is compared with the expanded stop, so both have to be read
/// through the same rule and from the same bus, or the comparison is between two
/// different rows of one stop.
double? _stopDistanceKm(
  Map<int, List<BusEta>> stopRows,
  int index,
  DateTime? anchor,
) => _stopDistancesAreStale(stopRows, index)
    ? null
    : etaDistanceKm(followedRowAt(stopRows, index, anchor));

/// The column's rows at a stop, as the ladder reads them.
///
/// A row from another trip's bus measured its distance on that trip's road, and
/// a row with no distance cannot be a rung, so both are left out here.
List<ColumnRow> _columnRows(Map<int, List<BusEta>> stopRows, int index) {
  // A stop whose board answered with another bus has no distance for any of its
  // rows, so the run ends there rather than climbing a column built from it.
  final bool stale = _stopDistancesAreStale(stopRows, index);
  return <ColumnRow>[
    for (final BusEta row in stopRows[index] ?? const <BusEta>[])
      if (!row.otherServiceBus)
        ColumnRow(
          time: row.usableEta,
          distanceKm: stale ? null : etaDistanceKm(row),
        ),
  ];
}

/// The ladder the column shows above a stop, read from the rows already in hand.
DistanceLadder? _columnLadder(
  Map<int, List<BusEta>> stopRows,
  int expandedIndex, {
  int lowest = 0,
  DateTime? from,
}) {
  return distanceLadder(
    expandedIndex: expandedIndex,
    lowest: lowest,
    rowsAt: (int index) => _columnRows(stopRows, index),
    servedAt: servedStops(stopRows),
    from: from,
  );
}

/// Whether the column read so far shows one bus's road from [above] up to the
/// expanded stop, which keeps the walk reading towards the origin across a pair
/// the times alone cannot hold together.
bool _columnKeepsThePair(
  Map<int, List<BusEta>> stopRows,
  int above,
  int expandedIndex,
  int lowest,
) {
  final DistanceLadder? ladder = _columnLadder(
    stopRows,
    expandedIndex,
    lowest: lowest,
  );
  return ladder != null && above >= ladder.headingFor;
}

/// The distance that may prove a stop reached, or null when that stop's distance
/// says nothing about this route.
///
/// Two facts take a distance out of the column:
///
/// - the bus serving the row runs another service type than the page, so the
///   distance was measured on that trip's road rather than this one;
/// - the stop's own row is still to come, so the stop has not been served.
///
/// KMB 290A 特別班 at 秀茂坪商場: the expanded stop read 7.0 km while its own
/// row was 26 minutes away, and the stops above read 6.7, 6.5 and 6.3 km, the
/// shape of a ladder the bus had already passed. Every one of those rows was
/// `bus_service_type` 1: a bus on the regular 彩明 trip, 6 km of whose road runs
/// before this page's first stop. Read as this route's own column it pulled the
/// banner one stop past 秀明樓, the stop the 15:16 departure still had to reach.
double? _reachedDistanceKm(
  Map<int, List<BusEta>> stopRows,
  int index,
  DateTime now,
) {
  if (_stopDistancesAreStale(stopRows, index)) return null;
  final BusEta? row = firstRowWithTime(stopRows[index]);
  if (row == null || row.otherServiceBus) return null;
  final DateTime? time = row.usableEta;
  if (time != null && time.isAfter(now)) return null;
  return etaDistanceKm(row);
}

/// Whether a row still waits for its bus at the stop it is announcing.
///
/// A distance is the strongest answer: a positive one says the bus is still on
/// its way, and zero says it is standing there. A feed with a minute's
/// resolution hands over a row that is already behind the clock while the bus
/// is short of the stop, so within [imminentRowTolerance] the clock cannot be
/// used against the distance.
///
/// A row with no distance is not evidence that its bus has arrived. A feed that
/// reports distances reports one for every stop a bus is still to call at, so a
/// row without one speaks of a bus whose distances are missing, not one that is
/// here: there the clock decides, and a row still ahead is a bus still coming.
/// A row served by another trip measured its distance on another road, so it
/// says nothing about a bus coming here either way.
bool etaWaitsForItsBus(BusEta? row, DateTime now) {
  if (row == null || row.otherServiceBus) return false;
  final DateTime? time = row.usableEta;
  if (time == null) return false;
  final bool stillToCome = !time.isBefore(now.subtract(imminentRowTolerance));
  final double? distance = etaDistanceKm(row);
  if (distance == null) return stillToCome;
  if (distance <= 0) return false;
  return stillToCome;
}

/// [etaWaitsForItsBus] for a stop the walk has already read.
bool _stopWaitsForItsBus(
  Map<int, List<BusEta>> stopRows,
  int index,
  DateTime now,
) {
  return etaWaitsForItsBus(firstRowWithTime(stopRows[index]), now);
}

/// Whether a stop's own row puts its bus there.
///
/// The row is read the way the list reads it, so the two cannot disagree about
/// a stop shown as `已到達`.
bool _stopReportsArrived(Map<int, List<BusEta>> stopRows, int index) {
  final BusEta? row = firstRowWithTime(stopRows[index]);
  return row != null && etaBusAtStop(row);
}

/// The answer, moved past the stops whose own rows put the bus there.
///
/// A stop the bus has reached cannot be the stop it is heading for: the list
/// underneath the banner draws that row as `已到達`, so naming it would
/// contradict the row and be wrong about the bus. Its next stop is the one after
/// it, and within one column that is where the answer goes. The walk only reads
/// towards the origin, so it never moves past the expanded stop, and only a
/// proprietary feed can say a bus is at a stop at all (see [etaBusAtStop]).
UpstreamTarget _pastArrivedStops({
  required UpstreamTarget target,
  required int expandedIndex,
  required Map<int, List<BusEta>> stopRows,
}) {
  int stopIndex = target.stopIndex;
  while (stopIndex < expandedIndex &&
      _stopReportsArrived(stopRows, stopIndex)) {
    stopIndex++;
  }
  if (stopIndex == target.stopIndex) return target;
  return UpstreamTarget(
    stopIndex: stopIndex,
    reachedBound: target.reachedBound,
    heldAt: target.heldAt,
    placed: target.placed,
  );
}

/// How soon the expanded stop's own row has to arrive for that stop to be the
/// one the bus is heading for, whatever the rows above it agree on.
///
/// The feed answers in minutes, so a row that reads `<1 分鐘` can be one minute
/// either side of the clock.
const Duration imminentArrival = Duration(minutes: 1);

/// Whether the expanded stop's own row is a bus rolling up to it.
///
/// The bus has then already left the stop above, so the leg the times describe
/// is behind it and the next stop is this one.
bool _stopIsImminent(Map<int, List<BusEta>> stopRows, int index, DateTime now) {
  final BusEta? row = firstRowWithTime(stopRows[index]);
  if (!etaWaitsForItsBus(row, now)) return false;
  final DateTime? time = row?.usableEta;
  if (time == null) return false;
  return !time.isAfter(now.add(imminentArrival));
}

/// Whether the feed's own ladder puts a trip the feed has not sent out at the
/// origin.
///
/// `未開出` and `預定班次` are not proof on their own: a bus whose position has
/// dropped out reports the timetable at every stop too, and that bus has left.
/// The mark therefore only says to keep tracing; this traceback decides.
///
/// A trip still standing at the origin has a row at every stop on the way, a
/// ladder whose times never go backwards towards the origin, and a departure
/// that has not passed yet. Anything less leaves the answer where the times put
/// it, because a broken position is not evidence of a bus at the origin.
bool ladderReachesTheOrigin({
  required Map<int, StopEtaRows> rows,
  required int expandedIndex,
  required DateTime now,

  /// Whether the route serves a stop at all, see [stopIsServed]. A diverted
  /// route has no row at the stops it skips, and that is not a hole in the
  /// traceback.
  bool Function(int index)? servedAt,
}) {
  DateTime? below;
  for (int index = expandedIndex; index >= 0; index--) {
    if (servedAt != null && !servedAt(index)) continue;
    final DateTime? time = rows[index]?.first;
    // A stop the walk could not read breaks the chain, so nothing is confirmed
    // past it.
    if (time == null) return false;
    if (below != null && time.isAfter(below)) return false;
    below = time;
  }
  final DateTime? origin = rows[0]?.first;
  return origin != null && !origin.isBefore(now);
}

/// Settles the stop the walk names, once the times have had their say.
///
/// The banner and the marker both read this answer, so they cannot disagree
/// about the stop the bus is at. Three facts move it, in this order:
///
/// - a row at the expanded stop that is a minute away, with a distance, is that
///   stop's own bus rolling up to it, so the answer is this stop;
/// - a trip the feed has not sent out yet, with a ladder that reaches the origin
///   and a departure still ahead, leads from the origin (see
///   [ladderReachesTheOrigin]);
/// - a shorter distance at the expanded stop than at the stop above makes this
///   stop the one it is heading for, because the column puts the bus nearer it;
/// - otherwise the stop above holds the bus when it reports arrived, and this
///   stop is the one that bus calls at next ([heldAt] then says where the bus
///   stands);
/// - or, when the distance left to this stop is longer than the road from the
///   stop above, the bus is at or behind that stop and the dot is drawn there
///   without moving the answer ([distanceOverflowsTheLeg]).
///
/// [expandedStopWaits] is the expanded stop's own row saying a bus is coming;
/// it keeps the stop above from moving the answer back.
///
/// One fact caps whatever comes out of those rules: a stop above the expanded
/// stop that still has road left to it is a stop the bus has not reached (see
/// [previousStopHasRoadLeft]), so the answer cannot be the expanded stop or
/// beyond. KMB 296D towards 九龍站: 香港故宮文化博物館 expanded, M+ above it
/// reading `0.4 公里` at `13:20` against `0.7 公里` here. Both rows are one bus
/// and both were still to come, and the banner waved at 香港故宮文化博物館 for a
/// bus 400 m short of M+.
UpstreamTarget _settleTarget({
  required UpstreamTarget target,
  required int expandedIndex,

  /// The stop above the expanded stop that the route serves, or -1.
  required int previousIndex,
  required bool atOrigin,
  required bool previousArrived,
  required double? previousGapMeters,
  required double? expandedDistanceKm,
  required double? previousDistanceKm,

  /// Whether the row at [previousIndex] still waits for its bus, and reports a
  /// distance for it: the bus has not got there yet.
  required bool previousWaits,
  required bool expandedStopWaits,
  required bool expandedStopImminent,
}) {
  if (expandedIndex <= 0) return target;
  // The column puts the bus nearer this stop than the one above, so this stop is
  // the one it is heading for and nothing pulls it back.
  if (expandedStopIsNearest(
    previousDistanceKm: previousDistanceKm,
    expandedDistanceKm: expandedDistanceKm,
  )) {
    return UpstreamTarget(
      stopIndex: expandedIndex,
      reachedBound: target.reachedBound,
      placed: target.placed,
    );
  }
  final UpstreamTarget settled = _settledBelowTheNearestStop(
    target: target,
    expandedIndex: expandedIndex,
    atOrigin: atOrigin,
    previousArrived: previousArrived,
    previousGapMeters: previousGapMeters,
    expandedDistanceKm: expandedDistanceKm,
    previousDistanceKm: previousDistanceKm,
    expandedStopWaits: expandedStopWaits,
    expandedStopImminent: expandedStopImminent,
  );
  if (previousIndex < 0 ||
      !previousStopHasRoadLeft(
        previousDistanceKm: previousDistanceKm,
        previousWaits: previousWaits,
      )) {
    return settled;
  }
  // The bus is still short of the stop above, so it is that stop the bus calls
  // at next and not this one. An answer the walk placed further back is left
  // where it is: only the stops at or past the one above are ruled out here.
  final int stopIndex = settled.stopIndex < previousIndex
      ? settled.stopIndex
      : previousIndex;
  return UpstreamTarget(
    stopIndex: stopIndex,
    reachedBound: settled.reachedBound,
    // A dot held on the stop above would mark the bus standing on the stop it is
    // still driving to; the row's own distance draws it on the leg instead.
    heldAt: settled.heldAt == stopIndex ? null : settled.heldAt,
    placed: settled.placed,
  );
}

/// [settleTarget] for the case where the expanded stop is not the nearer of the
/// two, before the stop above caps it.
UpstreamTarget _settledBelowTheNearestStop({
  required UpstreamTarget target,
  required int expandedIndex,
  required bool atOrigin,
  required bool previousArrived,
  required double? previousGapMeters,
  required double? expandedDistanceKm,
  required double? previousDistanceKm,
  required bool expandedStopWaits,
  required bool expandedStopImminent,
}) {
  if (expandedStopImminent) {
    return UpstreamTarget(
      stopIndex: expandedIndex,
      reachedBound: target.reachedBound,
      placed: target.placed,
    );
  }
  if (atOrigin) {
    return UpstreamTarget(
      stopIndex: 0,
      reachedBound: target.reachedBound,
      placed: target.placed,
    );
  }
  final bool pinned = pinnedAtPreviousStop(
    previousArrived: previousArrived,
    previousDistanceKm: previousDistanceKm,
    expandedDistanceKm: expandedDistanceKm,
    expandedStopWaits: expandedStopWaits,
  );
  if (pinned) {
    // The bus stands on the stop above, so this stop is the one it calls at next
    // and the dot is held where the bus is.
    return UpstreamTarget(
      stopIndex: expandedIndex,
      reachedBound: target.reachedBound,
      heldAt: expandedIndex - 1,
      placed: target.placed,
    );
  }
  // More road left to this stop than the leg from the stop above can hold: the
  // bus is at or behind that stop, so the dot is drawn on it. The answer the walk
  // reached is what the times said and does not move, and a walk that placed the
  // bus further back keeps the dot its distance draws.
  if (target.stopIndex >= expandedIndex - 1 &&
      !expandedStopWaits &&
      distanceOverflowsTheLeg(
        gapMeters: previousGapMeters,
        expandedDistanceKm: expandedDistanceKm,
      )) {
    return UpstreamTarget(
      stopIndex: target.stopIndex,
      reachedBound: target.reachedBound,
      heldAt: expandedIndex - 1,
      placed: target.placed,
    );
  }
  return target;
}

/// Walks one KMB route from its route-wide open-data response.
///
/// KMB answers every stop from a single request, so there is no loop: the rows
/// are already in hand, keyed by the 1-based stop sequence the feed uses. Times
/// come from open data; when the proprietary feed is on, its distances only
/// confirm the stops the bus has already reached.
UpstreamWalk? walkKmbRoute({
  required int expandedIndex,
  required int stopCount,
  required List<BusEta> expandedRows,
  required Map<int, List<BusEta>>? openRouteEtas,
  required Map<int, List<BusEta>>? proprietaryRouteEtas,

  /// The Citybus departures KMB's answer relays, by route stop index.
  ///
  /// On a jointly operated line KMB lists the buses 城巴 runs with the clock it
  /// was told, and open data answers those stops with a null `eta`. 690 towards
  /// 康盛花園 had no time at all at stops 20 to 28 in either KMB answer the walk
  /// reads — its own rows there are 城巴's — so the walk found nothing above and
  /// named every one of those stops the bus's next stop. These rows are that
  /// clock, and they come from the same request as the proprietary rows.
  Map<int, List<BusEta>>? relayedRouteEtas,
  required bool upstreamScan,
  required bool previousArrived,
  required double? previousGapMeters,
  Duration tolerance = etaRowTolerance,

  /// The clock the ladder is judged against, so tests can hold it still.
  DateTime? now,
}) {
  // Every upstream function checks the toggle itself, so no caller can start a
  // walk while scanning is off.
  if (!upstreamScan) return null;
  if (openRouteEtas == null) return null;

  final Map<int, StopEtaRows> rows = <int, StopEtaRows>{};
  // Every arrival at a stop, from every answer that holds one. The walk follows
  // one bus by its own clock, and that bus may be KMB's, Citybus', or a row KMB
  // relays for Citybus, so no single source is the list.
  final Map<int, List<DateTime>> times = <int, List<DateTime>>{};
  final Map<int, List<BusEta>> stopRows = <int, List<BusEta>>{
    expandedIndex: expandedRows,
  };
  for (int index = 0; index <= expandedIndex; index++) {
    // The app's indexes are 0-based route positions, the feed's are 1-based.
    final List<BusEta>? list = openRouteEtas[index + 1];
    final List<BusEta>? proprietary = proprietaryRouteEtas?[index];
    final List<BusEta>? relayed = relayedRouteEtas == null
        ? null
        : relayedRouteEtas[index];
    // Times come from open data, but the marker needs the proprietary row: it
    // is the one that reports how far the bus still has to go. It is kept even
    // where open data has no time for the stop, because the notice that takes a
    // stop off the route arrives on the proprietary row and nowhere else.
    final List<BusEta>? stopRow = list == null || list.isEmpty
        ? proprietary ?? relayed
        : proprietary ?? list;
    if (stopRow != null && stopRow.isNotEmpty) stopRows[index] = stopRow;
    // The earliest two arrivals among every answer for this stop. Open data
    // alone is not the list: it carries KMB's own trips and leaves empty the
    // stops it has nothing for, and on a jointly operated line the Citybus buses
    // reach it through the rows KMB relays. 690 towards 康盛花園 listed only the
    // 22:05 departure at stops 10 to 15 while a 城巴 bus was due at them within
    // the minute, so the walk read the timetable and said the next bus started
    // from 交易廣場 with a bus two stops away.
    final StopEtaRows? compared = _earliestArrivals(<List<BusEta>?>[
      list,
      proprietary,
      relayed,
    ]);
    if (compared == null) continue;
    rows[index] = compared;
    times[index] = <DateTime>[
      ...arrivalsAt(list),
      ...arrivalsAt(proprietary),
      ...arrivalsAt(relayed),
    ]..sort();
  }
  rows[expandedIndex] ??=
      stopRowsFromRouteEtas(expandedRows) ?? const StopEtaRows();
  stopRows[expandedIndex] =
      proprietaryRouteEtas?[expandedIndex] ?? expandedRows;
  times[expandedIndex] = <DateTime>[
    ...arrivalsAt(expandedRows),
    ...arrivalsAt(proprietaryRouteEtas?[expandedIndex]),
    ...arrivalsAt(relayedRouteEtas?[expandedIndex]),
  ]..sort();

  final DateTime clock = now ?? DateTime.now().toUtc();

  // Stops this route does not serve are not stops of the walk at all. They are
  // read once here so every rule below agrees on which stops the walk is made
  // of.
  final bool Function(int index) served = servedStops(stopRows);
  final int previousIndex = nearestServedStopBelow(stopRows, expandedIndex);

  // The departure the walk follows: the earliest answer this stop has that the
  // clock has not left behind. Every stop is read through it, so the pin
  // compares one bus with itself rather than two rows of one stop.
  final DateTime? anchor = followedArrival(
    times[expandedIndex] ?? const <DateTime>[],
    clock,
  );

  // The proprietary column reports a distance to every stop, so walking it
  // upward proves the stops the bus has already passed. A positive distance on
  // its own proves nothing, and neither does one at a stop that is still
  // waiting for its bus.
  final int reached = proprietaryRouteEtas == null
      ? -1
      : furthestReachedStop(
          expandedIndex: expandedIndex,
          distanceAt: (int index) => _reachedDistanceKm(stopRows, index, clock),
          servedAt: served,
        );

  // Every stop's distance is read the way the marker reads it, and from the row
  // of the bus the walk follows, so the pin compares one bus with itself
  // instead of two different rows of one stop.
  final double? expandedDistanceKm = _stopDistanceKm(
    stopRows,
    expandedIndex,
    anchor,
  );

  // The list's first stop reporting a distance is a bus past the origin, which
  // no answer may call a departure from it.
  final double? originDistanceKm = _stopDistanceKm(stopRows, 0, anchor);

  // A trip the feed has not sent out keeps the walk looking towards the origin;
  // the ladder decides whether it is really there. KMB answers the whole route
  // from one request, so every stop on the way is already in `rows`.
  final bool atOrigin =
      (firstDepartureRow(expandedRows)?.isScheduledLike ?? false) &&
      ladderReachesTheOrigin(
        rows: rows,
        expandedIndex: expandedIndex,
        now: clock,
        servedAt: served,
      );

  // The column shows one bus's road from the stop that bus reaches first up to
  // the expanded stop, so it settles the answer even where the second rows drift
  // apart and the times alone would stop short. Without the proprietary feed
  // there is no distance at all, so the walk is times only.
  final DistanceLadder? ladder = proprietaryRouteEtas == null
      ? null
      : _columnLadder(stopRows, expandedIndex, from: anchor);
  final UpstreamTarget resolved = resolveUpstreamTarget(
    expandedIndex: expandedIndex,
    stopCount: stopCount,
    upstreamScan: upstreamScan,
    rowsAt: (int index) => rows[index],
    arrivedAt: (int index) => reached >= 0 && index <= reached,
    tolerance: tolerance,
    ladder: ladder,
    servedAt: served,
    // Every answer's clock for a stop, so the walk follows the bus the list
    // opens with even when that bus is a Citybus one KMB only relays.
    arrivalsAt: (int index) => times[index] ?? const <DateTime>[],
    anchor: anchor,
    now: clock,
    // The proprietary answer and the rows KMB relays for Citybus are `HH:mm`,
    // so a walk reading them can only ask whether two stops hold one bus to the
    // minute.
    clockTolerance: proprietaryRouteEtas == null && relayedRouteEtas == null
        ? null
        : minuteRowTolerance,
  );
  return UpstreamWalk(
    target: _pastArrivedStops(
      target: _settleTarget(
        target: resolved,
        expandedIndex: expandedIndex,
        previousIndex: previousIndex,
        atOrigin: atOrigin,
        previousArrived: previousArrived,
        previousGapMeters: previousGapMeters,
        expandedDistanceKm: expandedDistanceKm,
        previousDistanceKm: _stopDistanceKm(stopRows, previousIndex, anchor),
        previousWaits: etaWaitsForItsBus(
          followedRowAt(stopRows, previousIndex, anchor),
          clock,
        ),
        expandedStopWaits: _stopWaitsForItsBus(stopRows, expandedIndex, clock),
        expandedStopImminent: _stopIsImminent(stopRows, expandedIndex, clock),
      ),
      expandedIndex: expandedIndex,
      stopRows: stopRows,
    ),
    rows: rows,
    stopRows: stopRows,
    originDistanceKm: originDistanceKm,
  );
}

/// Walks a route stop by stop, with the same rules as [walkKmbRoute].
///
/// Citybus publishes per stop and route only, so the same walk costs one
/// request per stop instead of one per route. Reading stops one at a time also
/// lets the walk stop as soon as a pair belongs to a different bus, which is
/// where the answer lies anyway. Every operator without a route-wide ETA uses
/// this walk.
///
/// [rowsOf] is the caller's row rule, because which row the app follows at a
/// stop includes the stale-row switch that belongs to the page's state.
Future<UpstreamWalk?> walkStopByStop({
  required int expandedIndex,
  required int stopCount,
  required List<BusEta> expandedRows,
  required Future<List<BusEta>?> Function(int index) fetchStop,
  required StopEtaRows? Function(List<BusEta> rows) rowsOf,
  required bool readDistances,
  required bool upstreamScan,
  required bool previousArrived,
  required double? previousGapMeters,
  Duration tolerance = etaRowTolerance,

  /// The clock the ladder is judged against, so tests can hold it still.
  DateTime? now,
  int maxStops = maxUpstreamStops,
}) async {
  if (!upstreamScan) return null;

  final Map<int, StopEtaRows> rows = <int, StopEtaRows>{};
  final Map<int, List<BusEta>> stopRows = <int, List<BusEta>>{
    expandedIndex: expandedRows,
  };
  rows[expandedIndex] = rowsOf(expandedRows) ?? const StopEtaRows();

  // A trip the feed has not sent out keeps the walk reading towards the origin,
  // because a scheduled ladder repeats its clock between neighbouring stops and
  // the pair rule reads that as two buses. One request per stop up to the cap is
  // the price of confirming the origin; the ladder decides at the end.
  final bool notDeparted =
      firstDepartureRow(expandedRows)?.isScheduledLike ?? false;

  // Walk towards the origin while each neighbouring pair belongs to the same
  // bus, or while the distance column shows one bus's road across the pair. An
  // empty stop, a stop with no usable rows, or a pair neither of those can hold
  // together ends the walk where the resolver would end it, so no stop beyond
  // that point is fetched.
  int below = expandedIndex;
  final int lowest = expandedIndex - maxStops < 0
      ? 0
      : expandedIndex - maxStops;
  for (int index = expandedIndex - 1; index >= lowest; index--) {
    final List<BusEta>? list = await fetchStop(index);
    // A failed read ends the walk, because nothing is known about that stop.
    if (list == null) break;
    // The rows are kept even when they carry no departure, because the notice
    // that takes a stop off the route is one of them.
    if (list.isNotEmpty) stopRows[index] = list;
    final StopEtaRows? compared = list.isEmpty ? null : rowsOf(list);
    if (compared == null) {
      // A stop this route does not serve is no link in the chain, so the walk
      // passes over it and compares the stop above with the last one it serves.
      // A stop the feed says nothing about ends the walk instead.
      if (!stopIsSkipped(list)) break;
      continue;
    }
    final StopEtaRows belowRows = rows[below]!;
    rows[index] = compared;
    stopRows[index] = list;
    if (!notDeparted &&
        compareStopPair(compared, belowRows, tolerance: tolerance) ==
            EtaPairVerdict.mismatch &&
        !(readDistances &&
            _columnKeepsThePair(stopRows, index, expandedIndex, lowest))) {
      break;
    }
    below = index;
  }

  final DateTime clock = now ?? DateTime.now().toUtc();

  // Stops this route does not serve are not stops of the walk at all. They are
  // read once here so every rule below agrees on which stops the walk is made
  // of.
  final bool Function(int index) served = servedStops(stopRows);
  final int previousIndex = nearestServedStopBelow(stopRows, expandedIndex);

  final bool atOrigin =
      notDeparted &&
      ladderReachesTheOrigin(
        rows: rows,
        expandedIndex: expandedIndex,
        now: clock,
        servedAt: served,
      );

  // Distances only exist where a proprietary feed reports them, so without one
  // the walk has times and nothing to confirm a reached stop with.
  final int reached = readDistances
      ? furthestReachedStop(
          expandedIndex: expandedIndex,
          distanceAt: (int index) => _reachedDistanceKm(stopRows, index, clock),
          servedAt: served,
        )
      : -1;

  // The departure the walk follows at this stop, read once so every stop is held
  // to the same bus.
  final DateTime? anchor = followedArrival(arrivalsAt(expandedRows), clock);

  // Every stop's distance is read the way the marker reads it, and from the row
  // of the bus the walk follows, so the pin compares one bus with itself instead
  // of two different rows of one stop. A walk that does not read distances has
  // none to hold the dot with either.
  final double? expandedDistanceKm = readDistances
      ? _stopDistanceKm(stopRows, expandedIndex, anchor)
      : null;

  // The list's first stop reporting a distance is a bus past the origin, which
  // no answer may call a departure from it.
  final double? originDistanceKm = readDistances
      ? _stopDistanceKm(stopRows, 0, anchor)
      : null;

  final DistanceLadder? ladder = readDistances
      ? _columnLadder(stopRows, expandedIndex)
      : null;
  final UpstreamTarget resolved = resolveUpstreamTarget(
    expandedIndex: expandedIndex,
    stopCount: stopCount,
    upstreamScan: upstreamScan,
    rowsAt: (int index) => rows[index],
    arrivedAt: (int index) => reached >= 0 && index <= reached,
    tolerance: tolerance,
    ladder: ladder,
    servedAt: served,
    // This walk reads one stop at a time, so the rows it holds for a stop are
    // that stop's answer and nothing else.
    arrivalsAt: (int index) => arrivalsAt(stopRows[index]),
    anchor: anchor,
    now: clock,
    clockTolerance: readDistances ? minuteRowTolerance : null,
  );
  return UpstreamWalk(
    target: _pastArrivedStops(
      target: _settleTarget(
        target: resolved,
        expandedIndex: expandedIndex,
        previousIndex: previousIndex,
        atOrigin: atOrigin,
        previousArrived: previousArrived,
        previousGapMeters: previousGapMeters,
        expandedDistanceKm: expandedDistanceKm,
        previousDistanceKm: readDistances
            ? _stopDistanceKm(stopRows, previousIndex, anchor)
            : null,
        previousWaits:
            readDistances &&
            etaWaitsForItsBus(
              followedRowAt(stopRows, previousIndex, anchor),
              clock,
            ),
        expandedStopWaits: _stopWaitsForItsBus(stopRows, expandedIndex, clock),
        expandedStopImminent: _stopIsImminent(stopRows, expandedIndex, clock),
      ),
      expandedIndex: expandedIndex,
      stopRows: stopRows,
    ),
    rows: rows,
    stopRows: stopRows,
    originDistanceKm: originDistanceKm,
  );
}
