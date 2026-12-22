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

  /// The stop above the expanded stop is where the bus actually is, so the
  /// marker belongs there rather than at [stopIndex].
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

/// The stop the distance column proves the bus is standing at, or -1.
///
/// Only a zero counts. The feed keeps a positive distance at every stop it has
/// already served, so any other number says nothing about where the bus is;
/// that is why this is a fact of its own rather than another reading of the
/// ladder [furthestReachedStop] walks.
///
/// KMB 290A towards 彩明 at 21:47, expanded at 上秀茂坪 (24): 秀茂坪商場 (19)
/// read `0 公里` and the five stops above it climbed 0.6, 1.2, 1.4, 1.7 and
/// 2.3 公里, while 秀茂坪邨秀樂樓, the stop below, read 5.5 公里 for the next
/// bus. That ladder above the zero is the standing bus's own road, and it is
/// what tells its zero apart from a zero another bus left further along.
///
/// [distanceKmAt] returns the row's distance whatever its time, or null when
/// the row belongs to another trip's bus.
int busStandingAtStop({
  required int expandedIndex,
  required double? Function(int index) distanceKmAt,
}) {
  for (int index = expandedIndex - 1; index >= 0; index--) {
    final double? distance = distanceKmAt(index);
    if (distance == null || distance > 0) continue;
    double below = 0;
    bool climbs = true;
    for (int above = index + 1; above <= expandedIndex; above++) {
      final double? distanceAbove = distanceKmAt(above);
      if (distanceAbove == null || distanceAbove <= below) {
        climbs = false;
        break;
      }
      below = distanceAbove;
    }
    if (climbs) return index;
  }
  return -1;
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
/// - a pair whose rows disagree, which means the next stop is between them;
/// - the furthest stop the distance column proved reached, since the bus
///   cannot be heading for a stop before a stop it has already passed.
UpstreamTarget resolveUpstreamTarget({
  required int expandedIndex,
  required int stopCount,
  required StopEtaRows? Function(int index) rowsAt,
  required bool Function(int index) arrivedAt,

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

  /// The stop the distance column proves the bus is standing at, see
  /// [busStandingAtStop], or -1 when it proves none.
  int standingAt = -1,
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

  int resolve() {
    // The expanded stop is the furthest stop the bus can be heading for. Each
    // confirmed pair moves the answer one stop towards the origin. The walk
    // never goes below the furthest stop the distance column reported reached.
    int next = expandedIndex;
    int below = expandedIndex;
    // Stop 0 is the origin, so the walk never reaches past it.
    final int lowest = math.max(reachedBound, 0);
    for (int i = expandedIndex - 1; i >= lowest; i--) {
      final StopEtaRows? rows = rowsAt(i);
      // Nothing is known about the stop above, so the walk ends at the lowest
      // stop it has confirmed.
      if (rows == null || rows.isEmpty) return next;
      final StopEtaRows? belowRows = rowsAt(below);
      if (belowRows == null) return next;
      // Different buses: the next stop is the stop just below the break.
      if (compareStopPair(rows, belowRows, tolerance: tolerance) ==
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
  final int floor = reachedBound < 0
      ? 0
      : math.min(reachedBound + 1, expandedIndex);
  // A stop the bus is standing at bounds the answer from above: it has to call
  // at the stop after that one before it reaches anything further along, so the
  // times cannot name a stop beyond it. Without the cap a pair that disagrees
  // only by the second row's drift names a stop the bus is nowhere near.
  final int ceiling = standingAt < 0
      ? expandedIndex
      : math.min(standingAt + 1, expandedIndex);
  return UpstreamTarget(
    stopIndex: math.min(math.max(next, floor), ceiling),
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
}) {
  double? previous;
  int reached = -1;
  // Going up the route the bus is further away, so each stop above must read
  // a smaller distance than the one below it. The first stop is free to be
  // anything positive, because there is nothing to compare it with.
  for (int i = expandedIndex - 1; i >= 0; i--) {
    final double? distance = distanceAt(i);
    if (distance == null || distance <= 0) break;
    if (previous != null && distance >= previous) break;
    reached = i;
    previous = distance;
  }
  return reached;
}
