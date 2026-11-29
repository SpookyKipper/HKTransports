import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/eta/bus_position_resolver.dart';
import 'package:hktransports/bus/eta/upstream_eta_scan.dart';

void main() {
  // The notice is built from the same resolver the marker uses, so these tests
  // check that the banner reports the marker's stop, never a different one.
  //
  // Times are chosen so that the bus's own rows keep the same pace along
  // the route: a stop 3 minutes further along is 3 minutes later in both rows.
  final DateTime now = DateTime.utc(2026, 11, 14, 12);
  DateTime minutesFromNow(int minutes) => now.add(Duration(minutes: minutes));

  UpstreamEtaSample sample(int stopIndex, int first, int second) {
    return UpstreamEtaSample(
      stopIndex: stopIndex,
      rows: StopEtaRows(
        first: minutesFromNow(first),
        second: minutesFromNow(second),
      ),
    );
  }

  const int current = 8;
  const int stops = 10;

  test('reports the stop the walk stops at', () {
    // 8, 7, 6 and 5 share one pace. Stop 4 is a different bus, so the bus is
    // on the leg between 5 and 4 and is heading for the stop just below the
    // break, 4.
    final UpstreamEtaNotice? notice = findUpstreamEtaNotice(
      currentIndex: current,
      stopCount: stops,
      scheduled: true,
      currentRows: StopEtaRows(
        first: minutesFromNow(30),
        second: minutesFromNow(60),
      ),
      upstream: <UpstreamEtaSample>[
        sample(7, 25, 55),
        sample(6, 20, 50),
        sample(5, 15, 45),
        sample(4, 1, 31),
      ],
    );
    expect(notice, isNotNull);
    expect(notice!.stopIndex, 4);
    expect(notice.currentIndex, current);
    expect(notice.remainingStops, 4);
    expect(notice.scheduled, isTrue);
    expect(notice.eta, minutesFromNow(1));
  });

  test('the origin is reported when every pair agrees', () {
    final UpstreamEtaNotice? notice = findUpstreamEtaNotice(
      currentIndex: current,
      stopCount: stops,
      scheduled: false,
      currentRows: StopEtaRows(
        first: minutesFromNow(30),
        second: minutesFromNow(60),
      ),
      upstream: <UpstreamEtaSample>[
        sample(7, 26, 56),
        sample(6, 22, 52),
        sample(5, 18, 48),
        sample(4, 14, 44),
        sample(3, 10, 40),
        sample(2, 6, 36),
        sample(1, 2, 32),
        sample(0, 1, 31),
      ],
    );
    expect(notice, isNotNull);
    expect(notice!.stopIndex, 0);
    expect(notice.eta, minutesFromNow(1));
  });

  test('an empty stop above ends the walk below it', () {
    final UpstreamEtaNotice? notice = findUpstreamEtaNotice(
      currentIndex: current,
      stopCount: stops,
      scheduled: false,
      currentRows: StopEtaRows(
        first: minutesFromNow(20),
        second: minutesFromNow(40),
      ),
      upstream: <UpstreamEtaSample>[
        sample(7, 16, 36),
        sample(6, 12, 32),
        sample(5, 8, 28),
      ],
    );
    // Stops 7, 6 and 5 agree, then stop 4 is missing, so 5 is the next stop.
    expect(notice, isNotNull);
    expect(notice!.stopIndex, 5);
  });

  test('a pair that disagrees keeps the expanded stop', () {
    final UpstreamEtaNotice? notice = findUpstreamEtaNotice(
      currentIndex: current,
      stopCount: stops,
      scheduled: false,
      currentRows: StopEtaRows(
        first: minutesFromNow(20),
        second: minutesFromNow(40),
      ),
      upstream: <UpstreamEtaSample>[sample(7, 1, 21)],
    );
    // 7 belongs to another bus, so the bus is on the leg between 7 and 8 and
    // the stop just below the break, 7, is the one being announced.
    expect(notice, isNotNull);
    expect(notice!.stopIndex, 7);
  });

  test('an arrived stop bounds the answer', () {
    final UpstreamEtaNotice? notice = findUpstreamEtaNotice(
      currentIndex: current,
      stopCount: stops,
      scheduled: false,
      currentRows: StopEtaRows(
        first: minutesFromNow(20),
        second: minutesFromNow(40),
      ),
      upstream: <UpstreamEtaSample>[
        UpstreamEtaSample(
          stopIndex: 7,
          rows: StopEtaRows(first: minutesFromNow(16)),
          arrived: true,
        ),
        sample(6, 12, 32),
      ],
    );
    // The bus has reached 7, so 7 cannot be its next stop and no upstream
    // notice should point at or above it.
    expect(notice, isNull);
  });
}
