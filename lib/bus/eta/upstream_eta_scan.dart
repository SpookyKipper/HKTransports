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
/// above and this one, the distance column puts it nearer this stop, or it is
/// rolling up to it. The banner has a wording for that (`準備揚手啦`), so it is
/// made whenever the viewed stop's own row still waits for its bus
/// ([etaWaitsForItsBus]), or whenever the bus is standing at the stop above
/// ([busAtPrevious]), which makes this stop the next one it calls at whatever
/// this stop's own row says. A row with no distance, or one the feed has left
/// behind, is refused: the banner could only repeat a bus that is not coming.
UpstreamEtaNotice? upstreamEtaNoticeFrom({
  required int currentIndex,
  required UpstreamTarget target,
  required DateTime? etaAtStop,
  required bool scheduled,

  /// Whether the viewed stop's own row still waits for its bus, which is what
  /// the banner's `準備揚手啦` says.
  bool viewedStopWaits = false,

  /// Whether the bus holds the stop above this one, so this stop is where it
  /// calls next even though nothing here says a bus is coming.
  bool busAtPrevious = false,
}) {
  final int stopIndex = target.stopIndex;
  final DateTime? eta = etaAtStop;
  if (stopIndex > currentIndex || eta == null) return null;
  if (stopIndex == currentIndex && !viewedStopWaits && !busAtPrevious) {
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
    // The stop above reporting the bus there makes this stop the next one that
    // bus calls at, whether or not this stop's own row says a bus is coming.
    busAtPrevious: byIndex[currentIndex - 1]?.arrived ?? false,
  );
}
