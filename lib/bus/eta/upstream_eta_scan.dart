import 'package:hktransports/bus/eta/bus_position_resolver.dart';
import 'package:hktransports/bus/eta/eta_models.dart';

/// One stop above the viewed stop, as the resolver sees it.
class UpstreamEtaSample {
  const UpstreamEtaSample({
    required this.stopIndex,
    required this.rows,
    this.arrived = false,
  });

  final int stopIndex;

  /// The ETA rows at this stop, already stripped of rows that are not
  /// departures.
  final StopEtaRows rows;

  /// Whether the proprietary distance reports the bus having reached it.
  final bool arrived;
}

/// Whether the `23:59:59` first ETA seen at [index] is the placeholder.
///
/// This only applies to the KMB proprietary API, which sends `23:59:59` for a
/// stop with no departure; KMB open data uses a null `eta` instead.
///
/// [clockAt] returns the first ETA at a stop index, or null when that stop has
/// no usable time. Indexes are 0-based positions in route order.
///
/// A middle stop needs both neighbours to show the clock. A real departure
/// only reaches the stop just after and just before the origin, so it never
/// has two matching neighbours. The first stop reads its two successors, and
/// the last stop its two predecessors.
bool isPlaceholderAtStop({
  required int index,
  required int stopCount,
  required DateTime? clockAt(int stop),
}) {
  final DateTime? clock = clockAt(index);
  if (!isPlaceholderClock(clock)) return false;
  if (index == 0) {
    return isRepeatedPlaceholderClock(
      clock!,
      clockAt(index + 1),
      clockAt(index + 2),
    );
  }
  if (index == stopCount - 1) {
    return isRepeatedPlaceholderClock(
      clock!,
      clockAt(index - 1),
      clockAt(index - 2),
    );
  }
  return isPlaceholderClock(clockAt(index - 1)) &&
      isPlaceholderClock(clockAt(index + 1));
}

/// Whether the walk's answer landing on the list's first stop is one the app can
/// stand behind.
///
/// That answer says the bus is still on the first stop, ready to leave it, and
/// two facts take it away:
///
/// - the first item does not print `1`, so the list does not begin where the line
///   does. Citybus numbers a line's two directions on from each other: route 14's
///   赤柱炮台 departures open at `24` and the twenty-three stops above them are in
///   no list the scan reads, so the stop it calls the origin is not the one the
///   line starts from and the walk never saw the road the bus came down.
/// - the first item reports a distance, which is road between it and the second
///   stop: a bus measured there has left the origin, and the row is one pulling
///   in rather than the departure the answer names.
///
/// Either way the app does not know where the bus is, so it says nothing; the
/// rows underneath already count down whatever is on its way.
bool originAnswerIsUnconfirmed({
  required int stopIndex,
  required bool listStartsAtTheOrigin,
  required double? originDistanceKm,
}) {
  if (stopIndex != 0) return false;
  return !listStartsAtTheOrigin || originDistanceKm != null;
}

/// What the page should say about the bus it found.
class UpstreamEtaNotice {
  const UpstreamEtaNotice({
    required this.currentIndex,
    required this.stopIndex,
    required this.eta,
    required this.remainingStops,
    required this.scheduled,
  });

  final int currentIndex;
  final int stopIndex;
  final DateTime eta;
  final int remainingStops;
  final bool scheduled;
}

/// Builds the notice from the stop the resolver picked.
///
/// The notice and the marker share one answer: [target] comes from
/// [resolveUpstreamTarget], so the banner can never point at a different stop
/// than the one the marker uses.
///
/// The viewed stop can be the answer itself: the bus then lies between the stop
/// above and this one, or the distance column puts it nearer this stop. The
/// banner has a wording for that (`準備揚手啦`), and the answer is what earns it.
///
/// An answer that only fell here because the stop above could not be read is not
/// a bus coming ([UpstreamTarget.placed]): 690 towards 康盛花園 has no time at all
/// at stops 20 to 28 in open data, so the walk ended on each of them in turn and
/// the banner waved at the whole route. The arrivals underneath already count
/// down whatever is on its way. A bus standing at the stop above
/// ([busAtPrevious]) is the exception: it makes this stop the next one that bus
/// calls at whatever this stop's own row says.
UpstreamEtaNotice? upstreamEtaNoticeFrom({
  required int currentIndex,
  required UpstreamTarget target,
  required DateTime? etaAtStop,
  required bool scheduled,

  /// Whether the viewed stop's own row still waits for its bus, which is false
  /// for a row the feed has left behind: that bus has gone, and there is nothing
  /// to wave at.
  bool viewedStopWaits = false,

  /// Whether the bus holds the stop above this one, so this stop is where it
  /// calls next even though nothing here says a bus is coming.
  bool busAtPrevious = false,

  /// Whether the list's first item is the line's own first stop, which only a
  /// stop numbered `1` is. False where the list opens part-way along the line,
  /// as route 14's 赤柱炮台 departures do at `24`.
  required bool listStartsAtTheOrigin,

  /// How far the list's first item says its bus still has to go, or null when
  /// that stop reports no distance.
  required double? originDistanceKm,
}) {
  final int stopIndex = target.stopIndex;
  final DateTime? eta = etaAtStop;
  if (originAnswerIsUnconfirmed(
    stopIndex: stopIndex,
    listStartsAtTheOrigin: listStartsAtTheOrigin,
    originDistanceKm: originDistanceKm,
  )) {
    return null;
  }
  if (stopIndex > currentIndex || eta == null) return null;
  if (stopIndex == currentIndex &&
      !busAtPrevious &&
      (!target.placed || !viewedStopWaits)) {
    return null;
  }
  return UpstreamEtaNotice(
    currentIndex: currentIndex,
    stopIndex: stopIndex,
    eta: eta,
    remainingStops: currentIndex - stopIndex,
    scheduled: scheduled,
  );
}

/// Resolves the upstream stop for the viewed stop and describes it.
///
/// [upstream] is ordered from the stop immediately before [currentIndex]
/// towards the origin, matching the order the page fetches them in. Stops the
/// page has not fetched yet are simply absent, which ends the walk the same way
/// an empty stop does.
UpstreamEtaNotice? findUpstreamEtaNotice({
  required int currentIndex,
  required Iterable<UpstreamEtaSample> upstream,
  required int stopCount,
  required bool scheduled,
  StopEtaRows? currentRows,

  /// The upstream scan toggle. When off nothing is read and no notice is made.
  bool upstreamScan = true,
  UpstreamEtaSample? Function(int index)? readStop,

  /// Whether the viewed stop's own row still waits for its bus.
  bool viewedStopWaits = false,

  /// Whether the list's first item is the line's own first stop, see
  /// [upstreamEtaNoticeFrom].
  bool listStartsAtTheOrigin = true,

  /// How far the list's first item says its bus still has to go, see
  /// [upstreamEtaNoticeFrom].
  double? originDistanceKm,
}) {
  // Every upstream function checks the toggle itself, so no caller can start a
  // walk while scanning is off.
  if (!upstreamScan) return null;
  if (readStop != null) {
    // Reading is owned by the callback when one is supplied, so the walk goes
    // through it and never through the samples alone.
    upstream = <UpstreamEtaSample>[
      for (int index = currentIndex - 1; index >= 0; index--)
        if (readStop(index) case final UpstreamEtaSample sample) sample,
    ];
  }
  final Map<int, UpstreamEtaSample> byIndex = <int, UpstreamEtaSample>{
    for (final UpstreamEtaSample sample in upstream) sample.stopIndex: sample,
  };
  // The resolved stop can be the viewed stop itself, so it needs to be part of
  // the same lookup.
  final Map<int, StopEtaRows> rows = <int, StopEtaRows>{
    if (currentRows != null) currentIndex: currentRows,
    for (final MapEntry<int, UpstreamEtaSample> entry in byIndex.entries)
      entry.key: entry.value.rows,
  };
  final UpstreamTarget target = resolveUpstreamTarget(
    expandedIndex: currentIndex,
    stopCount: stopCount,
    upstreamScan: upstreamScan,
    rowsAt: (int index) => rows[index],
    arrivedAt: (int index) => byIndex[index]?.arrived ?? false,
  );
  return upstreamEtaNoticeFrom(
    currentIndex: currentIndex,
    target: target,
    etaAtStop: rows[target.stopIndex]?.first,
    scheduled: scheduled,
    viewedStopWaits: viewedStopWaits,
    listStartsAtTheOrigin: listStartsAtTheOrigin,
    originDistanceKm: originDistanceKm,
    // The stop above reporting the bus there makes this stop the next one that
    // bus calls at, whether or not this stop's own row says a bus is coming.
    busAtPrevious: byIndex[currentIndex - 1]?.arrived ?? false,
  );
}
