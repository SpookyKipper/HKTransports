import 'package:hktransports/bus/eta/eta_models.dart';

/// A mismatch target within this window is treated as already reached, so the
/// notice moves to the next stop towards the viewed stop.
const Duration _arrivingMismatchThreshold = Duration(seconds: 15);

class UpstreamEtaSample {
  const UpstreamEtaSample({
    required this.stopIndex,
    required this.eta,
    this.arrived = false,
  });

  final int stopIndex;
  final DateTime? eta;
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

/// Walks from the currently viewed stop towards the origin and finds the first
/// place where an upstream arrival time is later than the downstream one.
///
/// [upstream] must be ordered from the stop immediately before the current one
/// towards the origin. Each item should contain the first ETA for that stop.
/// A missing or already-passed current ETA returns null; a missing upstream
/// ETA stops the scan.
/// When [scanComplete] is set, the scan falls back to the last reached stop,
/// which is the origin departure notice if the scan reached stop 1.
UpstreamEtaNotice? findUpstreamEtaNotice({
  required int currentIndex,
  required DateTime? currentEta,
  required bool currentArrived,
  required Iterable<UpstreamEtaSample> upstream,
  required DateTime now,
  required bool scheduled,
  bool scanComplete = false,
}) {
  if (currentEta == null || !currentEta.isAfter(now)) return null;
  final List<UpstreamEtaSample> samples = upstream.toList(growable: false);
  final Map<int, UpstreamEtaSample> byIndex = <int, UpstreamEtaSample>{
    for (final UpstreamEtaSample sample in samples) sample.stopIndex: sample,
  };
  DateTime? downstreamEta = currentEta;
  int downstreamIndex = currentIndex;

  for (final UpstreamEtaSample sample in samples) {
    final DateTime? eta = sample.eta;
    if (eta == null) return null;
    if (downstreamEta != null && eta.isAfter(downstreamEta)) {
      int targetIndex = downstreamIndex;
      DateTime? targetEta = downstreamEta;
      bool targetArrived = _effectivelyArrived(
        targetEta,
        targetIndex == currentIndex
            ? currentArrived
            : (byIndex[targetIndex]?.arrived ?? false),
        now,
      );
      while (targetIndex < currentIndex && targetArrived) {
        targetIndex++;
        targetEta = targetIndex == currentIndex
            ? currentEta
            : byIndex[targetIndex]?.eta;
        if (targetEta == null) return null;
        targetArrived = _effectivelyArrived(
          targetEta,
          targetIndex == currentIndex
              ? currentArrived
              : (byIndex[targetIndex]?.arrived ?? false),
          now,
        );
      }
      if (targetIndex > currentIndex || targetEta == null) return null;
      if (targetIndex == currentIndex &&
          (currentArrived || !targetEta.isAfter(now))) {
        return null;
      }
      return UpstreamEtaNotice(
        currentIndex: currentIndex,
        stopIndex: targetIndex,
        eta: targetEta,
        remainingStops: currentIndex - targetIndex,
        scheduled: scheduled,
      );
    }
    downstreamEta = eta;
    downstreamIndex = sample.stopIndex;
  }
  if (scanComplete && samples.isNotEmpty) {
    final UpstreamEtaSample last = samples.last;
    int targetIndex = last.stopIndex;
    DateTime? targetEta = last.eta;
    bool targetPassed = _pastTarget(targetEta, last.arrived, now);
    while (targetIndex < currentIndex && targetPassed) {
      targetIndex++;
      if (targetIndex == currentIndex) {
        targetEta = currentEta;
        targetPassed = _pastTarget(targetEta, currentArrived, now);
      } else {
        final UpstreamEtaSample? sample = byIndex[targetIndex];
        targetEta = sample?.eta;
        targetPassed = _pastTarget(targetEta, sample?.arrived ?? false, now);
      }
    }
    if (targetIndex > currentIndex || targetEta == null) return null;
    if (targetIndex == currentIndex &&
        (currentArrived || !targetEta.isAfter(now))) {
      return null;
    }
    return UpstreamEtaNotice(
      currentIndex: currentIndex,
      stopIndex: targetIndex,
      eta: targetEta,
      remainingStops: currentIndex - targetIndex,
      scheduled: scheduled,
    );
  }
  return null;
}

bool _effectivelyArrived(DateTime? eta, bool statusArrived, DateTime now) {
  if (statusArrived) return true;
  if (eta == null) return true;
  if (!eta.isAfter(now)) return true;
  return eta.difference(now) < _arrivingMismatchThreshold;
}

bool _pastTarget(DateTime? eta, bool statusArrived, DateTime now) {
  if (statusArrived) return true;
  if (eta == null) return true;
  return !eta.isAfter(now);
}
