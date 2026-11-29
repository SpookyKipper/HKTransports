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

    test('an empty stop above makes the expanded stop the next stop', () {
      final target = resolve(<int, StopEtaRows?>{
        0: stop(at(12, 0, 0)),
        1: null,
        2: stop(at(12, 4, 0)),
        3: stop(at(12, 6, 0)),
      }, expanded: 3);
      expect(target.stopIndex, 3);
      final gap = resolve(<int, StopEtaRows?>{
        0: stop(at(12, 0, 0)),
        1: null,
        2: null,
        3: stop(at(12, 6, 0)),
      }, expanded: 3);
      expect(gap.stopIndex, 3);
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
}
