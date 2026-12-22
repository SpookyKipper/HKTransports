import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/eta/bus_position_resolver.dart';

DateTime at(int hour, int minute, [int second = 0]) =>
    DateTime.utc(2026, 11, 29, hour - 8, minute, second);

StopEtaRows stop(DateTime? first, [DateTime? second]) =>
    StopEtaRows(first: first, second: second);

StopEtaRows? Function(int) rowsFrom(Map<int, StopEtaRows?> stops) {
  return (int index) => stops[index];
}

UpstreamTarget resolve(
  Map<int, StopEtaRows?> stops, {
  required int expanded,
  Set<int> arrived = const <int>{},
}) {
  return resolveUpstreamTarget(
    expandedIndex: expanded,
    stopCount: stops.length,
    rowsAt: rowsFrom(stops),
    arrivedAt: arrived.contains,
  );
}

void main() {
  group('pair comparison', () {
    test('same bus when the second rows move like the first', () {
      // KMB 116 22->23: 12:11:46 -> 12:13:35, second rows 12:21:37 -> 12:23:27.
      expect(
        compareStopPair(
          stop(at(12, 11, 46), at(12, 21, 37)),
          stop(at(12, 13, 35), at(12, 23, 27)),
        ),
        EtaPairVerdict.sameBus,
      );
    });

    test('mismatch when the rows disagree by more than 10 s', () {
      // KMB 116 22->23: a falls 159 s while c falls 657 s.
      expect(
        compareStopPair(
          stop(at(12, 50, 48), at(13, 3, 33)),
          stop(at(12, 48, 9), at(12, 52, 36)),
        ),
        EtaPairVerdict.mismatch,
      );
    });

    test('agreement inside 10 s counts', () {
      expect(
        compareStopPair(
          stop(at(12, 0, 0), at(12, 5, 0)),
          stop(at(12, 1, 8), at(12, 6, 10)),
        ),
        EtaPairVerdict.sameBus,
        reason: 'first moves 68 s, second moves 70 s',
      );
    });

    test('agreement at 11 s does not', () {
      expect(
        compareStopPair(
          stop(at(12, 0, 0), at(12, 5, 0)),
          stop(at(12, 1, 8), at(12, 6, 25)),
        ),
        EtaPairVerdict.mismatch,
        reason: 'first moves 68 s, second moves 85 s',
      );
    });

    test('a bus cannot reach the next stop sooner', () {
      expect(
        compareStopPair(stop(at(12, 20, 0)), stop(at(12, 10, 0))),
        EtaPairVerdict.mismatch,
      );
    });

    test('an off-diagonal row pairing can match', () {
      // The first row at the upstream stop is a later bus than the first row
      // below it, which is the case the pairing exists for.
      expect(
        compareStopPair(
          stop(at(12, 30, 0), at(12, 40, 0)),
          stop(at(12, 32, 0), at(12, 42, 0)),
        ),
        EtaPairVerdict.sameBus,
      );
    });

    test('one row on each side still compares', () {
      expect(
        compareStopPair(stop(at(12, 10, 0)), stop(at(12, 12, 0))),
        EtaPairVerdict.sameBus,
      );
    });
  });

  group('walk upstream', () {
    test('the user case: N-1 first row belongs to the second row of N', () {
      // N: 2 min and 4 min. N-1: 1 min and a 20 min scheduled row.
      final target = resolve(<int, StopEtaRows?>{
        0: stop(at(13, 0, 0), at(13, 20, 0)),
        1: stop(at(13, 1, 0), at(13, 40, 0)),
        2: stop(at(13, 2, 0), at(13, 4, 0)),
      }, expanded: 2);
      expect(target.stopIndex, 2);
    });

    test('keeps walking while the pairs belong to the same bus', () {
      final target = resolve(<int, StopEtaRows?>{
        0: stop(at(12, 0, 0), at(12, 10, 0)),
        1: stop(at(12, 2, 0), at(12, 12, 0)),
        2: stop(at(12, 4, 0), at(12, 14, 0)),
        3: stop(at(12, 6, 0), at(12, 16, 0)),
      }, expanded: 3);
      expect(target.stopIndex, 0);
    });

    test('an empty stop above the last confirmed stop ends the walk', () {
      final target = resolve(<int, StopEtaRows?>{
        0: stop(at(12, 0, 0)),
        1: null,
        2: stop(at(12, 4, 0)),
        3: stop(at(12, 6, 0)),
      }, expanded: 3);
      // 2 and 3 agree; stop 1 is empty, so 2 is the lowest confirmed stop.
      expect(target.stopIndex, 2);
    });

    test('a mismatch at the expanded stop keeps it as the next stop', () {
      // The bus is on the leg between 48 and 49. Its rows disagree, so the
      // mismatch says nothing about stops further up and 49 stays the next.
      final target = resolve(<int, StopEtaRows?>{
        0: stop(at(2, 21, 0), at(2, 30, 0)),
        1: stop(at(2, 22, 0), at(2, 31, 0)),
        2: stop(at(2, 23, 0), at(2, 32, 0)),
        3: stop(at(2, 2, 4), at(2, 33, 0)),
      }, expanded: 3);
      expect(target.stopIndex, 3);
      expect(
        compareStopPair(
          stop(at(2, 23, 0), at(2, 32, 0)),
          stop(at(2, 2, 4), at(2, 33, 0)),
        ),
        EtaPairVerdict.mismatch,
      );
    });

    test('a mismatch further up stops at the stop above the break', () {
      // 48 and 49 agree and put the bus at 48. 47 disagrees with 48, so the
      // bus is on the leg between 47 and 48 and 48 is the next stop.
      final target = resolve(<int, StopEtaRows?>{
        0: stop(at(2, 21, 0), at(2, 30, 0)),
        1: stop(at(2, 2, 0), at(2, 33, 0)),
        2: stop(at(2, 23, 0), at(2, 32, 0)),
        3: stop(at(2, 25, 0), at(2, 34, 0)),
      }, expanded: 3);
      expect(target.stopIndex, 2);
    });

    test('an arrived distance bounds the answer from below', () {
      final target = resolve(
        <int, StopEtaRows?>{
          0: stop(at(12, 0, 0), at(12, 10, 0)),
          1: stop(at(12, 2, 0), at(12, 12, 0)),
          2: stop(at(12, 4, 0), at(12, 14, 0)),
          3: stop(at(12, 6, 0), at(12, 16, 0)),
        },
        expanded: 3,
        arrived: <int>{1},
      );
      expect(target.stopIndex, 2);
      expect(target.reachedBound, 1);
    });

    test('no rows anywhere leaves the expanded stop as the answer', () {
      final target = resolve(<int, StopEtaRows?>{
        0: null,
        1: null,
        2: stop(at(12, 4, 0)),
      }, expanded: 2);
      expect(target.stopIndex, 2);
    });
  });

  group('proprietary distance walk', () {
    test('walks N-1, N-2 and up while the distance grows', () {
      // KMB 106 at 12:29:42: 34..38 read 835, 999, 1363, 1624, 1867 m.
      final Map<int, double?> distances = <int, double?>{
        34: 0.835,
        35: 0.999,
        36: 1.363,
        37: 1.624,
        38: 1.867,
      };
      expect(
        furthestReachedStop(
          expandedIndex: 38,
          distanceAt: (int i) => distances[i],
        ),
        34,
      );
    });

    test('a stop that does not grow ends the walk', () {
      final Map<int, double?> distances = <int, double?>{
        0: 3.0,
        1: 2.0,
        2: 2.5,
        3: 1.0,
      };
      // 2 is further than 1, so the walk stops at 1: the bus is past 1 but not
      // proven past 2.
      expect(
        furthestReachedStop(
          expandedIndex: 3,
          distanceAt: (int i) => distances[i],
        ),
        1,
      );
    });

    test('a missing or zero distance stops the walk', () {
      final Map<int, double?> atZero = <int, double?>{2: 0.0, 1: 2.0, 0: 3.0};
      expect(
        furthestReachedStop(expandedIndex: 3, distanceAt: (int i) => atZero[i]),
        -1,
      );
      final Map<int, double?> missing = <int, double?>{1: 2.0, 0: 3.0};
      expect(
        furthestReachedStop(
          expandedIndex: 3,
          distanceAt: (int i) => missing[i],
        ),
        -1,
      );
    });
  });

  group('the stop a zero distance holds the bus at', () {
    test('the live 290A ladder puts the bus at the zero', () {
      // KMB 290A towards 彩明 at 21:47, read at 上秀茂坪 (24). 秀茂坪商場 (19)
      // reports 0 km while the five stops above climb, and the stop below it
      // reports 5.5 km for the next bus.
      final Map<int, double?> distances = <int, double?>{
        18: 5.549,
        19: 0.0,
        20: 0.375,
        21: 0.615,
        22: 0.893,
        23: 2.428,
        24: 3.099,
      };
      expect(
        busStandingAtStop(
          expandedIndex: 24,
          distanceKmAt: (int index) => distances[index],
        ),
        19,
      );
    });

    test('a zero without its own ladder above is not this bus', () {
      // The stops above the zero fall back, so the column is not one bus's road
      // and the zero says nothing about where this bus is.
      final Map<int, double?> distances = <int, double?>{
        19: 0.0,
        20: 3.0,
        21: 0.4,
      };
      expect(
        busStandingAtStop(
          expandedIndex: 21,
          distanceKmAt: (int index) => distances[index],
        ),
        -1,
      );
    });

    test('a missing stop above breaks the ladder', () {
      final Map<int, double?> distances = <int, double?>{
        19: 0.0,
        20: 0.6,
        21: null,
        22: 1.4,
      };
      expect(
        busStandingAtStop(
          expandedIndex: 22,
          distanceKmAt: (int index) => distances[index],
        ),
        -1,
      );
    });

    test('the answer never goes past the stop after the standing one', () {
      // The times walk down to 22, but the bus is standing at 19: it has to call
      // at 20 before anything above it, so 20 is the answer.
      final target = resolveUpstreamTarget(
        expandedIndex: 24,
        stopCount: 25,
        rowsAt: (int index) => stop(at(13, 0, 0), at(13, 10, 0)),
        arrivedAt: (int index) => false,
        standingAt: 19,
      );
      expect(target.stopIndex, 20);
    });

    test('a bus standing at the stop above leaves the answer alone', () {
      final target = resolveUpstreamTarget(
        expandedIndex: 24,
        stopCount: 25,
        rowsAt: (int index) => stop(at(13, 0, 0), at(13, 10, 0)),
        arrivedAt: (int index) => false,
        standingAt: 23,
      );
      expect(target.stopIndex, 24);
    });
  });

  group('previous-stop pin', () {
    test('the stop above reporting arrived holds the bus there', () {
      // The expanded stop reads 1 km, but the bus is already at the stop above.
      expect(
        pinnedAtPreviousStop(
          previousArrived: true,
          gapMeters: 300,
          expandedDistanceKm: 1.0,
          previousDistanceKm: 0.05,
          expandedStopWaits: false,
        ),
        isTrue,
      );
    });

    test('a distance shorter than the gap holds the bus above', () {
      // g(N, N-1) is 300 m but only 50 m are left to the expanded stop, which
      // is still further off than the stop above reads.
      expect(
        pinnedAtPreviousStop(
          previousArrived: false,
          gapMeters: 300,
          expandedDistanceKm: 0.05,
          previousDistanceKm: 0.02,
          expandedStopWaits: false,
        ),
        isTrue,
      );
    });

    test('a distance longer than the gap keeps the bus approaching', () {
      expect(
        pinnedAtPreviousStop(
          previousArrived: false,
          gapMeters: 300,
          expandedDistanceKm: 0.9,
          previousDistanceKm: null,
          expandedStopWaits: false,
        ),
        isFalse,
      );
    });

    test('without a gap only the arrived flag decides', () {
      expect(
        pinnedAtPreviousStop(
          previousArrived: false,
          gapMeters: null,
          expandedDistanceKm: 0.05,
          previousDistanceKm: 0.9,
          expandedStopWaits: false,
        ),
        isFalse,
      );
      expect(
        pinnedAtPreviousStop(
          previousArrived: true,
          gapMeters: null,
          expandedDistanceKm: 0.9,
          previousDistanceKm: null,
          expandedStopWaits: false,
        ),
        isTrue,
      );
    });

    test('a stop nearer than the one above is not pinned back', () {
      // The column reports 0.9 km to the stop above and 0.05 km to the expanded
      // stop, so the bus is nearer this stop even though the gap rule on its own
      // would hold it a stop back.
      expect(
        pinnedAtPreviousStop(
          previousArrived: false,
          gapMeters: 300,
          expandedDistanceKm: 0.05,
          previousDistanceKm: 0.9,
          expandedStopWaits: false,
        ),
        isFalse,
      );
    });

    test('a stop whose own row still waits is not pinned back', () {
      // KMB 290A: 銀澳路·新寶城 read `5 分鐘 · 1.4 公里` while 將軍澳廣場, the
      // stop above, still reported its own earlier bus arrived. A row with a
      // distance and a time to come is this stop's bus coming.
      expect(
        pinnedAtPreviousStop(
          previousArrived: true,
          gapMeters: 300,
          expandedDistanceKm: 1.4,
          previousDistanceKm: 0.0,
          expandedStopWaits: true,
        ),
        isFalse,
      );
    });

    test('only a strictly shorter distance makes the stop nearest', () {
      expect(
        expandedStopIsNearest(previousDistanceKm: 0.4, expandedDistanceKm: 0.4),
        isFalse,
      );
      expect(
        expandedStopIsNearest(previousDistanceKm: 0.9, expandedDistanceKm: 0.4),
        isTrue,
      );
    });

    test('one missing distance leaves the comparison undecided', () {
      expect(
        expandedStopIsNearest(
          previousDistanceKm: null,
          expandedDistanceKm: 0.1,
        ),
        isFalse,
      );
      expect(
        expandedStopIsNearest(
          previousDistanceKm: 0.1,
          expandedDistanceKm: null,
        ),
        isFalse,
      );
    });
  });
}
