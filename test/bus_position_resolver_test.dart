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

  group('the ladder the distance column shows', () {
    ColumnRow rung(int hour, int minute, double? distanceKm) =>
        ColumnRow(time: at(hour, minute), distanceKm: distanceKm);

    DistanceLadder? ladderOf(
      Map<int, List<ColumnRow>> rows, {
      required int expanded,
    }) {
      return distanceLadder(
        expandedIndex: expanded,
        rowsAt: (int index) => rows[index] ?? const <ColumnRow>[],
      );
    }

    test('the live 290A column is one bus per climbing run', () {
      // KMB 290A towards 彩明 at 22:09, read at 秀茂坪邨秀樂樓 (21). The rows
      // climb 584, 1432, 1993 ... 4660 m from stop 12 to 21 while 11 reads
      // 4240 m for the bus ahead, so this bus is heading for 12.
      final Map<int, List<ColumnRow>> rows = <int, List<ColumnRow>>{
        11: <ColumnRow>[rung(22, 25, 4.240)],
        12: <ColumnRow>[rung(22, 12, 0.584)],
        13: <ColumnRow>[rung(22, 13, 1.432)],
        14: <ColumnRow>[rung(22, 15, 1.993)],
        15: <ColumnRow>[rung(22, 17, 2.342)],
        16: <ColumnRow>[rung(22, 18, 2.571)],
        17: <ColumnRow>[rung(22, 19, 2.823)],
        18: <ColumnRow>[rung(22, 20, 3.127)],
        19: <ColumnRow>[rung(22, 24, 3.994)],
        20: <ColumnRow>[rung(22, 25, 4.225)],
        21: <ColumnRow>[rung(22, 27, 4.660)],
      };
      final DistanceLadder? ladder = ladderOf(rows, expanded: 21);
      expect(ladder, isNotNull);
      expect(ladder!.headingFor, 12);
      expect(ladder.standing, isFalse);
    });

    test('the live 290A standing bus holds the answer at the next stop', () {
      // The same capture at 秀茂坪邨秀安樓 (23). 秀茂坪邨秀逸樓 (22) read 0 m
      // with 322 m at 23 above it, so the bus stands at 22 and heads for 23.
      final Map<int, List<ColumnRow>> rows = <int, List<ColumnRow>>{
        21: <ColumnRow>[rung(22, 27, 4.660)],
        22: <ColumnRow>[rung(22, 11, 0)],
        23: <ColumnRow>[rung(22, 11, 0.322)],
        24: <ColumnRow>[rung(22, 14, 1.857)],
      };
      final DistanceLadder? ladder = ladderOf(rows, expanded: 23);
      expect(ladder!.headingFor, 22);
      expect(ladder.standing, isTrue);
    });

    test('the rung is the row that reaches it before the one below', () {
      // Two buses at stop 12: one 300 m out at 12:40, one 584 m out at 12:12.
      // The run above arrives at 12:13, so the ladder follows the 12:12 bus.
      final Map<int, List<ColumnRow>> rows = <int, List<ColumnRow>>{
        12: <ColumnRow>[rung(12, 12, 0.584), rung(12, 40, 0.300)],
        13: <ColumnRow>[rung(12, 13, 1.432)],
      };
      final DistanceLadder? ladder = ladderOf(rows, expanded: 13);
      expect(ladder!.headingFor, 12);
    });

    test('a stop the bus has served ends the run', () {
      // Citybus reports -0.05 km at a stop just served, so that stop cannot be
      // the one the bus is heading for.
      final Map<int, List<ColumnRow>> rows = <int, List<ColumnRow>>{
        19: <ColumnRow>[rung(12, 1, -0.05)],
        20: <ColumnRow>[rung(12, 3, 0.2)],
        21: <ColumnRow>[rung(12, 5, 0.6)],
      };
      final DistanceLadder? ladder = ladderOf(rows, expanded: 21);
      expect(ladder!.headingFor, 20);
      expect(ladder.standing, isFalse);
    });

    test('a column that does not climb shows no ladder', () {
      // The stop above reads further than the expanded stop, so the row there
      // belongs to a bus behind this one and the column says nothing about where
      // this bus's road starts.
      final Map<int, List<ColumnRow>> rows = <int, List<ColumnRow>>{
        19: <ColumnRow>[rung(12, 3, 2.0)],
        20: <ColumnRow>[rung(12, 5, 1.0)],
      };
      expect(ladderOf(rows, expanded: 20), isNull);
    });

    test('a missing stop above breaks the ladder', () {
      final Map<int, List<ColumnRow>> rows = <int, List<ColumnRow>>{
        19: <ColumnRow>[rung(12, 1, 0.0)],
        20: <ColumnRow>[rung(12, 3, 0.6)],
        22: <ColumnRow>[rung(12, 7, 1.4)],
      };
      expect(ladderOf(rows, expanded: 22), isNull);
    });

    test('a row with no distance is not a rung', () {
      final Map<int, List<ColumnRow>> rows = <int, List<ColumnRow>>{
        20: <ColumnRow>[rung(12, 3, null), rung(12, 20, 0.6)],
        21: <ColumnRow>[rung(12, 5, null), rung(12, 22, 1.4)],
      };
      final DistanceLadder? ladder = ladderOf(rows, expanded: 21);
      expect(ladder!.headingFor, 20);
    });
  });

  group('the answer the distance column settles', () {
    /// Rows whose second row drifts far enough to split the pair the times see.
    StopEtaRows drifting(int index) => stop(at(13, 0, 0), at(13, 30, 0));

    test('the answer never goes past the stop after the standing one', () {
      // The times walk down to 22, but the bus is standing at 19: it has to call
      // at 20 before anything above it, so 20 is the answer.
      final target = resolveUpstreamTarget(
        expandedIndex: 24,
        stopCount: 25,
        rowsAt: (int index) => stop(at(13, 0, 0), at(13, 10, 0)),
        arrivedAt: (int index) => false,
        ladder: const DistanceLadder(headingFor: 19, standing: true),
      );
      expect(target.stopIndex, 20);
    });

    test('a bus standing at the stop above leaves the answer alone', () {
      final target = resolveUpstreamTarget(
        expandedIndex: 24,
        stopCount: 25,
        rowsAt: (int index) => stop(at(13, 0, 0), at(13, 10, 0)),
        arrivedAt: (int index) => false,
        ladder: const DistanceLadder(headingFor: 23, standing: true),
      );
      expect(target.stopIndex, 24);
    });

    test('the answer stops at the bottom of the ladder', () {
      // Every pair agrees, so the times alone run to the origin, but the column
      // puts the bus 584 m short of stop 12 and it cannot pass 12 on the way.
      final target = resolveUpstreamTarget(
        expandedIndex: 21,
        stopCount: 24,
        rowsAt: drifting,
        arrivedAt: (int index) => false,
        ladder: const DistanceLadder(headingFor: 12, standing: false),
      );
      expect(target.stopIndex, 12);
    });

    test('the column carries the walk across a pair the times cannot', () {
      // Every pair disagrees, so the times walk would name stop 5 itself. The
      // column shows one bus from 3 up, so the answer is 3.
      final target = resolveUpstreamTarget(
        expandedIndex: 5,
        stopCount: 6,
        rowsAt: (int index) => stop(at(13, 0, 0), at(13, 30, 0)),
        arrivedAt: (int index) => false,
        ladder: const DistanceLadder(headingFor: 3, standing: false),
      );
      expect(target.stopIndex, 3);
    });

    test('nothing is read without the column', () {
      final target = resolveUpstreamTarget(
        expandedIndex: 5,
        stopCount: 6,
        rowsAt: (int index) => stop(at(13, 0, 0), at(13, 30, 0)),
        arrivedAt: (int index) => false,
      );
      expect(target.stopIndex, 5);
    });
  });

  group('previous-stop pin', () {
    test('the stop above reporting arrived holds the bus there', () {
      // The expanded stop reads 1 km, but the bus is already at the stop above.
      expect(
        pinnedAtPreviousStop(
          previousArrived: true,
          expandedDistanceKm: 1.0,
          previousDistanceKm: 0.05,
          expandedStopWaits: false,
        ),
        isTrue,
      );
    });

    test('a stop that does not report arrived is not pinned', () {
      expect(
        pinnedAtPreviousStop(
          previousArrived: false,
          expandedDistanceKm: 0.9,
          previousDistanceKm: null,
          expandedStopWaits: false,
        ),
        isFalse,
      );
    });

    test('a stop nearer than the one above is not pinned back', () {
      // The column reports 5 km to the stop above and 0.05 km to the expanded
      // stop, so the bus is nearer this stop even though the stop above reports
      // its own bus arrived.
      expect(
        pinnedAtPreviousStop(
          previousArrived: true,
          expandedDistanceKm: 0.05,
          previousDistanceKm: 5.0,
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
          expandedDistanceKm: 1.4,
          previousDistanceKm: 0.0,
          expandedStopWaits: true,
        ),
        isFalse,
      );
    });
  });

  group('distance overflow', () {
    test('a distance longer than the leg puts the bus at the stop above', () {
      // g(N, N-1) is 300 m and the expanded stop still asks for 900 m, so the
      // bus has not left the stop above and the dot is drawn there.
      expect(
        distanceOverflowsTheLeg(gapMeters: 300, expandedDistanceKm: 0.9),
        isTrue,
      );
    });

    test('a distance inside the leg leaves the dot to the distance', () {
      // 50 m left along a 300 m leg is a bus inside that leg, which is where the
      // distance itself draws it.
      expect(
        distanceOverflowsTheLeg(gapMeters: 300, expandedDistanceKm: 0.05),
        isFalse,
      );
    });

    test('a missing number decides nothing', () {
      expect(
        distanceOverflowsTheLeg(gapMeters: null, expandedDistanceKm: 0.9),
        isFalse,
      );
      expect(
        distanceOverflowsTheLeg(gapMeters: 300, expandedDistanceKm: null),
        isFalse,
      );
    });
  });

  group('the nearer stop', () {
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

  group('the stop above with road left', () {
    test('a tenth of a kilometre is road the bus still has to drive', () {
      // KMB 296D: M+ read `0.4 公里` with `13:20` on the clock while the stop
      // below read `0.7 公里`. A distance that large is never a bus standing at
      // the stop, so that stop is the one it calls at next.
      expect(
        previousStopHasRoadLeft(previousDistanceKm: 0.4, previousWaits: true),
        isTrue,
      );
      expect(
        previousStopHasRoadLeft(previousDistanceKm: 0.1, previousWaits: true),
        isTrue,
      );
    });

    test('a stop the bus has reached holds nothing back', () {
      // Under 50 m is the bus at the stop, and under a tenth of a kilometre is
      // inside the rounding of one: that stop is not one it is still driving to.
      expect(
        previousStopHasRoadLeft(previousDistanceKm: 0.05, previousWaits: true),
        isFalse,
      );
      expect(
        previousStopHasRoadLeft(previousDistanceKm: 0.0, previousWaits: true),
        isFalse,
      );
    });

    test('a row whose bus has gone holds nothing back', () {
      // The row is a minute in the past, so that bus has left the stop: the
      // answer moves on to the stop on screen.
      expect(
        previousStopHasRoadLeft(previousDistanceKm: 0.4, previousWaits: false),
        isFalse,
      );
      expect(
        previousStopHasRoadLeft(previousDistanceKm: null, previousWaits: true),
        isFalse,
      );
    });
  });
}
