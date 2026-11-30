import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/eta/bus_position_resolver.dart';
import 'package:hktransports/bus/eta/upstream_eta_scan.dart';

/// The upstream scan must never read a stop above the viewed one while the
/// toggle is off. Every function that could start a walk takes the flag, so a
/// new caller cannot forget it: the function refuses instead.
void main() {
  final DateTime now = DateTime.utc(2026, 11, 30, 6);
  DateTime minutes(int value) => now.add(Duration(minutes: value));

  test('an off toggle reads no upstream stop', () {
    int reads = 0;
    final UpstreamEtaNotice? notice = findUpstreamEtaNotice(
      currentIndex: 5,
      stopCount: 10,
      scheduled: false,
      upstreamScan: false,
      currentRows: StopEtaRows(first: minutes(10)),
      upstream: const <UpstreamEtaSample>[],
      readStop: (int index) {
        reads++;
        return null;
      },
    );
    expect(notice, isNull);
    expect(reads, 0);
  });

  test('an on toggle still walks upstream', () {
    int reads = 0;
    final UpstreamEtaNotice? notice = findUpstreamEtaNotice(
      currentIndex: 5,
      stopCount: 10,
      scheduled: false,
      upstreamScan: true,
      currentRows: StopEtaRows(first: minutes(20)),
      upstream: <UpstreamEtaSample>[
        UpstreamEtaSample(stopIndex: 4, rows: StopEtaRows(first: minutes(10))),
        UpstreamEtaSample(stopIndex: 3, rows: StopEtaRows(first: minutes(2))),
      ],
      readStop: (int index) {
        reads++;
        return index == 4 || index == 3
            ? UpstreamEtaSample(
                stopIndex: index,
                rows: StopEtaRows(first: minutes(index == 4 ? 10 : 2)),
              )
            : null;
      },
    );
    expect(reads, greaterThan(0));
    expect(notice, isNotNull);
    expect(notice!.stopIndex, lessThan(5));
  });

  test('no upstream walk without the toggle, even when asked directly', () {
    int reads = 0;
    final UpstreamTarget target = resolveUpstreamTarget(
      expandedIndex: 5,
      stopCount: 10,
      upstreamScan: false,
      rowsAt: (int index) {
        reads++;
        return StopEtaRows(first: minutes(index));
      },
      arrivedAt: (int index) {
        reads++;
        return false;
      },
    );
    expect(target.stopIndex, 5);
    expect(reads, 0);
  });
}
