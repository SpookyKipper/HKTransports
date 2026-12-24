/// Decides which stop a bus is heading for from its ETA rows.
///
/// Times decide which stop comes next; distances only confirm that a stop has
/// been reached. The rules come from live KMB and Citybus data; see
/// `docs/proprietary_upstream_scan.md`.
library;

import 'dart:math' as math;

/// How far a bus's first and second row may disagree between two neighbouring
/// stops before the two rows describe different buses.
const Duration etaRowTolerance = Duration(seconds: 10);

/// The rows the resolver compares at one stop.
class StopEtaRows {
  const StopEtaRows({this.first, this.second});

  /// First ETA row: the bus the feed lists first at this stop.
  final DateTime? first;

  /// Second ETA row: the next bus, or a scheduled re-issue of the first.
  final DateTime? second;

  bool get isEmpty => first == null && second == null;
}

/// Whether two neighbouring stops are served by the same bus in route order.
enum EtaPairVerdict {
  /// The rows agree within [etaRowTolerance], so the bus serves both stops in
  /// that order and the upstream stop is further along.
  sameBus,

  /// The rows disagree, so the next stop lies between the two stops.
  mismatch,
}

/// Compares [upstream] and [downstream], two neighbouring stops in route order.
///
/// The feeds do not label rows by bus: the first row at one stop can belong to
/// a later bus than the first row at the other. The first/first,
/// first/second and second/first pairings are therefore tried, and a pairing
/// counts when it moves forward and the other row of the same stop moves by the
/// same amount. A row that exists on only one side is not compared, because
/// there is nothing to hold it to.
EtaPairVerdict compareStopPair(
  StopEtaRows upstream,
  StopEtaRows downstream, {
  Duration tolerance = etaRowTolerance,
}) {
  bool agrees(
    DateTime from,
    DateTime to,
    DateTime? otherFrom,
    DateTime? otherTo,
  ) {
    final Duration move = to.difference(from);
    if (move <= Duration.zero) return false;
    if (otherFrom == null || otherTo == null) return true;
    final Duration otherMove = otherTo.difference(otherFrom);
    if (otherMove <= Duration.zero) return false;
    return (move - otherMove).abs() <= tolerance;
  }

  final DateTime? upstreamFirst = upstream.first;
  final DateTime? upstreamSecond = upstream.second;
  final DateTime? downstreamFirst = downstream.first;
  final DateTime? downstreamSecond = downstream.second;

  for (final List<DateTime?> pairing in <List<DateTime?>>[
    <DateTime?>[upstreamFirst, downstreamFirst],
    <DateTime?>[upstreamFirst, downstreamSecond],
    <DateTime?>[upstreamSecond, downstreamFirst],
  ]) {
    final DateTime? from = pairing[0];
    final DateTime? to = pairing[1];
    if (from == null || to == null) continue;
    if (!agrees(from, to, upstreamFirst, downstreamFirst)) continue;
    // Only two-sided rows can contradict a pairing; a stop with a single row
    // simply carries no second opinion.
    final bool bothSidesHaveBothRows =
        upstreamFirst != null &&
        upstreamSecond != null &&
        downstreamFirst != null &&
        downstreamSecond != null;
    if (bothSidesHaveBothRows &&
        !agrees(from, to, upstreamSecond, downstreamSecond)) {
      continue;
    }
    return EtaPairVerdict.sameBus;
  }
  return EtaPairVerdict.mismatch;
}

/// Which stop the bus is heading for.
class UpstreamTarget {
  const UpstreamTarget({
    required this.stopIndex,
    required this.reachedBound,
    this.pinnedAtPrevious = false,
  });

  /// The stop the bus is heading for, counted from the origin.
  final int stopIndex;

  /// Index of the furthest stop the distance column proved the bus reached,
  /// or -1 when none did.
  final int reachedBound;

  /// The stop above [stopIndex] holds the bus, so the marker belongs there
  /// rather than at [stopIndex]. The answer stays on the stop that bus calls at
  /// next, because a stop the bus is standing on cannot be its next one.
  final bool pinnedAtPrevious;
}

/// Whether the distance column puts the bus nearer the expanded stop than the
/// stop above it.
///
/// The feeds keep a positive distance at stops the bus has already passed, so
/// the number at the stop above proves nothing on its own. When the expanded
/// stop reads the lower of the two, the bus is the closer to it, which makes
/// that stop the one it is heading for.
///
/// Both distances have to come from one feed; a missing one leaves the answer
/// undecided rather than guessed.
bool expandedStopIsNearest({
  required double? previousDistanceKm,
  required double? expandedDistanceKm,
}) {
  if (previousDistanceKm == null || expandedDistanceKm == null) return false;
  return expandedDistanceKm < previousDistanceKm;
}

/// Whether the distance column puts the bus nearer the stop above the expanded
/// stop than the expanded stop itself.
///
/// This is [expandedStopIsNearest] answered the other way, and it is what stops
/// two neighbouring stops from both being announced as the next one: with 0.5 km
/// to `N-1` and 1.5 km to `N`, the bus is short of `N-1` and `N` is not its next
/// stop, whatever that stop's own row says.
///
/// Both numbers have to come from one feed, so a missing one leaves the answer
/// undecided rather than guessed.
bool previousStopIsNearer({
  required double? previousDistanceKm,
  required double? expandedDistanceKm,
}) {
  if (previousDistanceKm == null || expandedDistanceKm == null) return false;
  return expandedDistanceKm > previousDistanceKm;
}

/// Whether the stop above the expanded stop should hold the bus.
///
/// This is a fallback for a stop whose own row cannot say the bus is coming.
/// When that row still waits for its bus (see [expandedStopWaits]), the bus is
/// on its way here and no distance at the stop above moves the answer back: the
/// feed keeps a positive distance at stops already served, so the stop above
/// reporting arrived is usually an earlier bus, not this one. KMB 290A at
/// 銀澳路·新寶城: the row read `16:21 · 5 分鐘 · 1.4 公里` while 將軍澳廣場, the
/// stop above, still reported its own earlier bus arrived, and the pin named a
/// stop this bus had already left.
///
/// With nothing to say the bus is coming, the stop above holds it when that
/// stop reports arrived, or when the distance left to the expanded stop is
/// shorter than the road between the two stops, because the bus cannot cover
/// that road instantly.
///
/// Neither applies while the expanded stop is the nearer of the two (see
/// [expandedStopIsNearest]): the column then puts the bus closer to this stop
/// than to the stop above, so nothing is pulled back.
///
/// [gapMeters] is the along-route distance from the stop above to the expanded
/// stop, and [expandedDistanceKm] the proprietary distance to the expanded
/// stop. A null gap leaves only the arrived check.
bool pinnedAtPreviousStop({
  required bool previousArrived,
  required double? gapMeters,
  required double? expandedDistanceKm,
  required double? previousDistanceKm,
  required bool expandedStopWaits,
}) {
  if (expandedStopWaits) return false;
  if (previousArrived) return true;
  if (expandedStopIsNearest(
    previousDistanceKm: previousDistanceKm,
    expandedDistanceKm: expandedDistanceKm,
  )) {
    return false;
  }
  if (gapMeters == null || expandedDistanceKm == null) return false;
  return expandedDistanceKm * 1000 < gapMeters;
}

/// One row of the distance column: when the bus reaches a stop, and how far it
/// still has to go to it.
class ColumnRow {
  const ColumnRow({required this.time, required this.distanceKm});

  /// The row's arrival time, or null when the feed gives none.
  final DateTime? time;

  /// How far the row's bus still has to go, or null when the feed reports no
  /// distance for it.
  final double? distanceKm;
}

/// The one-bus ladder the distance column shows above a stop: the stops one bus
/// still has to call at, closest first.
class DistanceLadder {
  const DistanceLadder({required this.headingFor, required this.standing});

  /// The lowest stop of the ladder, which is the stop that bus reaches first.
  final int headingFor;

  /// Whether [headingFor] reads zero, which puts the bus on that stop with the
  /// next one as the stop it is heading for.
  final bool standing;
}

/// The ladder the distance column shows from [expandedIndex] towards the origin,
/// or null when it shows none.
///
/// The feed reports how far the bus still has to go to every stop ahead of it,
/// so the stops one bus still has to call at are the ones whose distance keeps
/// growing as the route goes on, with the times never running backwards towards
/// the origin. The lowest stop of that run is the stop the bus reaches first.
/// Stops the bus has already served carry no distance, or a negative one, and
/// the row below the run belongs to the next bus, so neither extends it.
///
/// The run follows one bus, not the first row at each stop: at 22:52 on 290A the
/// row announced at 上秀茂坪 was 10670 m out at 23:06, while the first row at the
/// stops above it was an earlier bus whose own clock had run out 15 minutes
/// before. Rungs are matched by time for that reason, each stop taking the row
/// that arrives last before the rung above it.
///
/// KMB 290A towards 彩明 at 22:09: 584 m at 12, 1432 at 13 and up to 4660 at 21,
/// while 11 read 4240 m for the bus ahead at 22:25 against the 22:12 of the run,
/// so the run is 12 to 21 and the bus is heading for 12.
///
/// This is a fact of its own rather than another reading of the ladder
/// [furthestReachedStop] walks: that one needs the rows of the stops it confirms
/// to be in the past, so it cannot see a bus standing several stops below the
/// expanded stop, whose rows are all still to come.
DistanceLadder? distanceLadder({
  required int expandedIndex,
  required List<ColumnRow> Function(int index) rowsAt,
  int lowest = 0,

  /// Whether the route serves a stop at all, see [resolveUpstreamTarget].
  bool Function(int index)? servedAt,
}) {
  final ColumnRow? first = rowForTime(rowsAt(expandedIndex), null);
  if (first == null) return null;
  ColumnRow rung = first;
  double bottomDistance = first.distanceKm!;
  int bottom = expandedIndex;
  for (int index = expandedIndex - 1; index >= lowest; index--) {
    // A stop the route does not serve carries no rung, and the road runs past
    // it, so the run continues at the stop above.
    if (servedAt != null && !servedAt(index)) continue;
    final ColumnRow? above = rowForTime(rowsAt(index), rung.time);
    // A stop with no distance, or one already served, ends the run: the road the
    // bus still has to drive starts above it, not at it.
    if (above == null || above.distanceKm == null || above.distanceKm! < 0) {
      break;
    }
    if (above.distanceKm! >= bottomDistance) break;
    // A later time going towards the origin means the row belongs to a bus
    // behind this one, whose distance is smaller for a reason that has nothing
    // to do with this ladder.
    final DateTime? rungTime = rung.time;
    if (rungTime != null &&
        above.time != null &&
        above.time!.isAfter(rungTime)) {
      break;
    }
    bottom = index;
    bottomDistance = above.distanceKm!;
    rung = above;
    if (bottomDistance == 0) break;
  }
  if (bottom == expandedIndex) return null;
  return DistanceLadder(headingFor: bottom, standing: bottomDistance == 0);
}

/// The row at a stop that belongs to the bus whose rung above sits at [rungTime].
///
/// The feed lists a stop's rows in arrival order, so the bus that reaches the
/// rung above cannot be the one arriving after it: the row wanted is the last one
/// arriving before [rungTime]. Without a rung time, or without times at all, the
/// stop's first row that reports a distance is the only one to go on.
ColumnRow? rowForTime(List<ColumnRow> rows, DateTime? rungTime) {
  ColumnRow? best;
  for (final ColumnRow row in rows) {
    if (row.distanceKm == null) continue;
    if (rungTime == null || row.time == null) {
      if (best == null || best.time == null) return row;
      continue;
    }
    if (row.time!.isAfter(rungTime)) continue;
    if (best == null || best.time == null || row.time!.isAfter(best.time!)) {
      best = row;
    }
  }
  return best;
}

/// Walks towards the origin from [expandedIndex] and returns the stop the bus
/// is heading for.
///
/// [rowsAt] returns the rows at a stop, or null when the stop is out of range.
/// The walk starts at the stop before [expandedIndex] and moves towards the
/// origin while each pair of neighbouring stops belongs to the same bus. It
/// stops at:
///
/// - a stop with no rows, which means the stop it came from is the next one;
/// - a pair whose rows disagree, unless the distance column shows one bus's road
///   across it, which means the next stop is between them;
/// - the furthest stop the distance column proved reached, since the bus
///   cannot be heading for a stop before a stop it has already passed.
///
/// [servedAt] takes stops the route does not serve out of the walk entirely.
/// A diversion leaves the stops it skips with no departure at all — 296D
/// towards 九龍站 at 18:47 answered `臨時改道暫停預報` at seven stops in a row —
/// and those stops are not stops of this route while the diversion runs:
/// reading one as the end of the walk named the stop just below the block
/// instead of the stop the bus was really heading for. The pair rule is
/// unaffected, because it asks whether two rows are the same bus, and a bus
/// that skips a stop still reaches the next one by the same clock.
UpstreamTarget resolveUpstreamTarget({
  required int expandedIndex,
  required int stopCount,
  required StopEtaRows? Function(int index) rowsAt,
  required bool Function(int index) arrivedAt,

  /// Whether the route serves the stop at all. Stops it does not serve are
  /// passed over, so the stop above them is compared with the stop below.
  bool Function(int index)? servedAt,

  /// The upstream scan toggle. When off, no stop is read at all and the
  /// expanded stop is the answer.
  bool upstreamScan = true,

  /// How far two rows may drift apart and still describe the same bus.
  ///
  /// The KMB and Citybus open data feeds carry seconds, so ten seconds is the
  /// rule there. The Citybus proprietary popup only carries `HH:mm`, and two
  /// stops rounded independently can sit a minute apart, so a caller reading
  /// that feed passes a minute instead.
  Duration tolerance = etaRowTolerance,

  /// The ladder the distance column shows above the expanded stop, see
  /// [distanceLadder], or null when it shows none.
  DistanceLadder? ladder,
}) {
  // Every upstream function checks the toggle itself, so no caller can start a
  // walk while scanning is off.
  if (!upstreamScan) {
    return UpstreamTarget(stopIndex: expandedIndex, reachedBound: -1);
  }
  // The distance column can only say a stop was reached, never that the bus is
  // still before it, so the furthest such stop bounds the answer.
  int reachedBound = -1;
  for (int i = 0; i < expandedIndex; i++) {
    if (arrivedAt(i)) reachedBound = i;
  }

  /// The stop the ladder's bus has to call at first, counted with the stops the
  /// reached rule already knows it served.
  final int ladderStart = ladder == null
      ? -1
      : math.max(ladder.headingFor, reachedBound < 0 ? 0 : reachedBound + 1);

  // Within its ladder the column knows one bus's road from the bottom of the
  // run up to the expanded stop, whatever the second rows say. Without it, a
  // second row belonging to a bus several stops behind drifts 15 to 50 s a hop,
  // splits stops one bus really serves, and the walk ends on a stop the bus has
  // long passed.
  bool columnKeepsThePair(int above) =>
      ladderStart >= 0 && above >= ladderStart;

  int resolve() {
    // The expanded stop is the furthest stop the bus can be heading for. Each
    // confirmed pair moves the answer one stop towards the origin. The walk
    // never goes below the furthest stop the distance column reported reached.
    int next = expandedIndex;
    int below = expandedIndex;
    // Stop 0 is the origin, so the walk never reaches past it.
    final int lowest = math.max(reachedBound, 0);
    for (int i = expandedIndex - 1; i >= lowest; i--) {
      // A stop the route does not serve is no link in the chain: the pair is
      // compared with the last stop it does serve.
      if (servedAt != null && !servedAt(i)) continue;
      final StopEtaRows? rows = rowsAt(i);
      // Nothing is known about the stop above, so the walk ends at the lowest
      // stop it has confirmed.
      if (rows == null || rows.isEmpty) return next;
      final StopEtaRows? belowRows = rowsAt(below);
      if (belowRows == null) return next;
      // Different buses: the next stop is the stop just below the break.
      if (!columnKeepsThePair(i) &&
          compareStopPair(rows, belowRows, tolerance: tolerance) ==
              EtaPairVerdict.mismatch) {
        return i + 1;
      }
      next = i;
      below = i;
    }
    return next;
  }

  final int next = resolve();
  // A stop the bus has reached cannot be its next stop, and the bound never
  // moves the answer past the expanded stop. With nothing reached there is no
  // floor at all.
  final int reachedFloor = reachedBound < 0
      ? 0
      : math.min(reachedBound + 1, expandedIndex);
  // The lowest stop of the ladder is the one its bus reaches first, so the
  // answer cannot be further along than that stop, or than the next one when
  // the bus is standing on it. A stop the reached rule proved served is behind
  // the bus however much distance the column still reads for it, so the run
  // starts above that stop and the times keep deciding there.
  final int columnAnswer = ladder == null
      ? expandedIndex
      : math.min(
          ladderStart +
              (ladder.standing && ladderStart == ladder.headingFor ? 1 : 0),
          expandedIndex,
        );
  // A bus standing on a stop has left it, so that stop is not its next one even
  // when the times above it agree all the way down.
  final int floor = ladder != null && ladder.standing
      ? math.max(reachedFloor, columnAnswer)
      : reachedFloor;
  return UpstreamTarget(
    stopIndex: math.min(math.max(next, floor), columnAnswer),
    reachedBound: reachedBound,
  );
}

/// Walks the proprietary distances from `N-1` towards the origin and returns
/// how many stops are certain to have been reached.
///
/// The KMB proprietary feed reports the distance from the bus to every stop, so
/// the stops the bus has certainly reached are found by walking `N-1`, `N-2`
/// and up while the distance keeps growing by a positive amount. A stop whose
/// distance fails to grow, is missing, or is not positive ends the walk, which
/// leaves the previous stop as the last confirmed one.
///
/// Returns the index of the furthest stop confirmed reached, or -1.
int furthestReachedStop({
  required int expandedIndex,
  required double? Function(int index) distanceAt,

  /// Whether the route serves a stop at all, see [resolveUpstreamTarget].
  bool Function(int index)? servedAt,
}) {
  double? previous;
  int reached = -1;
  // Going up the route the bus is further away, so each stop above must read
  // a smaller distance than the one below it. The first stop is free to be
  // anything positive, because there is nothing to compare it with.
  for (int i = expandedIndex - 1; i >= 0; i--) {
    // A stop the route does not serve reports nothing, and reading that as the
    // end of the walk would leave the bus short of a stop it has passed.
    if (servedAt != null && !servedAt(i)) continue;
    final double? distance = distanceAt(i);
    if (distance == null || distance <= 0) break;
    if (previous != null && distance >= previous) break;
    reached = i;
    previous = distance;
  }
  return reached;
}
