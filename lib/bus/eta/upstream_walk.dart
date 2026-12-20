/// One upstream answer per route, shared by the banner and the map marker.
///
/// KMB and Citybus answer differently: KMB sends every stop from one request,
/// Citybus one stop at a time. The walk itself is the same for both, so the
/// two operators differ only in how the rows arrive. See
/// `docs/proprietary_upstream_scan.md`.
library;

import 'package:hktransports/bus/eta/bus_position_resolver.dart';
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
  });

  final UpstreamTarget target;

  /// The two rows compared at each stop the walk read.
  final Map<int, StopEtaRows> rows;

  /// The rows the marker reads at each stop: the proprietary rows when that
  /// feed answered, because they are the ones that carry a distance.
  final Map<int, List<BusEta>> stopRows;
}

/// The distance a row reports from the bus to its stop.
///
/// Used as reported for every operator. Citybus distances used to be shortened
/// by 0.05 km; the live data showed that adjustment pushing the marker short of
/// the stop, so it must not come back.
double? etaDistanceKm(BusEta? eta) => eta?.distanceKm;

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

/// The distance the rows at one stop report, read the way the marker reads
/// them.
///
/// The pin compares this number with the expanded stop's own distance, so both
/// have to be read through the same rule or the comparison is between two
/// different rows of the same stop.
double? _stopDistanceKm(Map<int, List<BusEta>> stopRows, int index) =>
    etaDistanceKm(firstRowWithTime(stopRows[index]));

/// Settles the stop the walk names, once the times have had their say.
///
/// The banner and the marker both read this answer, so they cannot disagree
/// about the stop the bus is at. Three facts move it, in this order:
///
/// - a trip the feed has not sent out yet leads from the origin, because it
///   cannot be past the stop it is still standing at (`未開出`, `預定班次`);
/// - a shorter distance at the expanded stop than at the stop above makes this
///   stop the one it is heading for, because the column puts the bus nearer it;
/// - otherwise the stop above holds the bus when it reports arrived, or when
///   the road to the expanded stop is longer than the distance left to it.
UpstreamTarget _settleTarget({
  required UpstreamTarget target,
  required int expandedIndex,
  required bool notDeparted,
  required bool previousArrived,
  required double? previousGapMeters,
  required double? expandedDistanceKm,
  required double? previousDistanceKm,
}) {
  if (expandedIndex <= 0) return target;
  if (notDeparted) {
    // Citybus answers `未開出` and KMB `預定班次` at every stop of a trip that
    // has not left, so the times repeat up the route and the walk would name a
    // stop the bus has never reached.
    return UpstreamTarget(stopIndex: 0, reachedBound: target.reachedBound);
  }
  if (expandedStopIsNearest(
    previousDistanceKm: previousDistanceKm,
    expandedDistanceKm: expandedDistanceKm,
  )) {
    return UpstreamTarget(
      stopIndex: expandedIndex,
      reachedBound: target.reachedBound,
    );
  }
  final bool pinned = pinnedAtPreviousStop(
    previousArrived: previousArrived,
    gapMeters: previousGapMeters,
    expandedDistanceKm: expandedDistanceKm,
    previousDistanceKm: previousDistanceKm,
  );
  if (!pinned) return target;
  return UpstreamTarget(
    stopIndex: expandedIndex - 1,
    reachedBound: target.reachedBound,
    pinnedAtPrevious: true,
  );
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
  required bool upstreamScan,
  required bool previousArrived,
  required double? previousGapMeters,
  Duration tolerance = etaRowTolerance,
}) {
  // Every upstream function checks the toggle itself, so no caller can start a
  // walk while scanning is off.
  if (!upstreamScan) return null;
  if (openRouteEtas == null) return null;

  final Map<int, StopEtaRows> rows = <int, StopEtaRows>{};
  final Map<int, List<BusEta>> stopRows = <int, List<BusEta>>{
    expandedIndex: expandedRows,
  };
  for (int index = 0; index <= expandedIndex; index++) {
    // The app's indexes are 0-based route positions, the feed's are 1-based.
    final List<BusEta>? list = openRouteEtas[index + 1];
    if (list == null) continue;
    final StopEtaRows? compared = stopRowsFromRouteEtas(list);
    if (compared == null) continue;
    rows[index] = compared;
    // Times come from open data, but the marker needs the proprietary row: it
    // is the one that reports how far the bus still has to go.
    stopRows[index] = proprietaryRouteEtas?[index] ?? list;
  }
  rows[expandedIndex] ??=
      stopRowsFromRouteEtas(expandedRows) ?? const StopEtaRows();
  stopRows[expandedIndex] =
      proprietaryRouteEtas?[expandedIndex] ?? expandedRows;

  // The proprietary column reports a distance to every stop, so walking it
  // upward proves the stops the bus has already passed. A positive distance on
  // its own proves nothing.
  final int reached = proprietaryRouteEtas == null
      ? -1
      : furthestReachedStop(
          expandedIndex: expandedIndex,
          distanceAt: (int index) =>
              etaDistanceKm(firstRowWithTime(proprietaryRouteEtas[index])),
        );

  // Every stop's distance is read the way the marker reads it, so the pin
  // compares one row with another instead of two different rows of one stop.
  final double? expandedDistanceKm = _stopDistanceKm(stopRows, expandedIndex);

  // A trip the feed has not sent out yet is at the origin. KMB answers the whole
  // route from one request, so the origin's row is already in `rows`.
  final bool notDeparted =
      firstDepartureRow(expandedRows)?.isScheduledLike ?? false;

  final UpstreamTarget resolved = resolveUpstreamTarget(
    expandedIndex: expandedIndex,
    stopCount: stopCount,
    upstreamScan: upstreamScan,
    rowsAt: (int index) => rows[index],
    arrivedAt: (int index) => reached >= 0 && index <= reached,
    tolerance: tolerance,
  );
  return UpstreamWalk(
    target: _settleTarget(
      target: resolved,
      expandedIndex: expandedIndex,
      notDeparted: notDeparted,
      previousArrived: previousArrived,
      previousGapMeters: previousGapMeters,
      expandedDistanceKm: expandedDistanceKm,
      previousDistanceKm: _stopDistanceKm(stopRows, expandedIndex - 1),
    ),
    rows: rows,
    stopRows: stopRows,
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
  int maxStops = maxUpstreamStops,
}) async {
  if (!upstreamScan) return null;

  final Map<int, StopEtaRows> rows = <int, StopEtaRows>{};
  final Map<int, List<BusEta>> stopRows = <int, List<BusEta>>{
    expandedIndex: expandedRows,
  };
  rows[expandedIndex] = rowsOf(expandedRows) ?? const StopEtaRows();

  // A trip the feed has not sent out is at the origin, and that answer is the
  // origin's row, which the loop below can miss: Citybus answers one stop per
  // request and the loop stops at the first pair it cannot match.
  final bool notDeparted =
      firstDepartureRow(expandedRows)?.isScheduledLike ?? false;

  // Walk towards the origin while each neighbouring pair belongs to the same
  // bus. An empty stop, a stop with no usable rows, or a disagreeing pair all
  // end the walk where the resolver would end it, so no stop beyond that point
  // is fetched.
  int below = expandedIndex;
  final int lowest = expandedIndex - maxStops < 0
      ? 0
      : expandedIndex - maxStops;
  for (int index = expandedIndex - 1; index >= lowest; index--) {
    final List<BusEta>? list = await fetchStop(index);
    if (list == null || list.isEmpty) break;
    final StopEtaRows? compared = rowsOf(list);
    if (compared == null) break;
    final StopEtaRows belowRows = rows[below]!;
    rows[index] = compared;
    stopRows[index] = list;
    if (compareStopPair(compared, belowRows, tolerance: tolerance) ==
        EtaPairVerdict.mismatch) {
      break;
    }
    below = index;
  }

  if (notDeparted && !stopRows.containsKey(0)) {
    final List<BusEta>? originRows = await fetchStop(0);
    final StopEtaRows? compared = rowsOf(originRows ?? const <BusEta>[]);
    if (originRows != null && compared != null) {
      rows[0] = compared;
      stopRows[0] = originRows;
    }
  }

  // Distances only exist where a proprietary feed reports them, so without one
  // the walk has times and nothing to confirm a reached stop with.
  final int reached = readDistances
      ? furthestReachedStop(
          expandedIndex: expandedIndex,
          distanceAt: (int index) =>
              etaDistanceKm(firstRowWithTime(stopRows[index])),
        )
      : -1;

  // Every stop's distance is read the way the marker reads it, so the pin
  // compares one row with another instead of two different rows of one stop.
  final double? expandedDistanceKm = _stopDistanceKm(stopRows, expandedIndex);

  final UpstreamTarget resolved = resolveUpstreamTarget(
    expandedIndex: expandedIndex,
    stopCount: stopCount,
    upstreamScan: upstreamScan,
    rowsAt: (int index) => rows[index],
    arrivedAt: (int index) => reached >= 0 && index <= reached,
    tolerance: tolerance,
  );
  return UpstreamWalk(
    target: _settleTarget(
      target: resolved,
      expandedIndex: expandedIndex,
      notDeparted: notDeparted,
      previousArrived: previousArrived,
      previousGapMeters: previousGapMeters,
      expandedDistanceKm: expandedDistanceKm,
      previousDistanceKm: _stopDistanceKm(stopRows, expandedIndex - 1),
    ),
    rows: rows,
    stopRows: stopRows,
  );
}
