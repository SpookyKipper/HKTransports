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

  test('the first stop is not announced from a list that starts part-way', () {
    // Route 14's 赤柱炮台 departures open at 24, because Citybus numbers a line's
    // two directions on from each other: the stops above 24 are in no list the
    // scan reads, so the walk never confirmed the line's own origin.
    final UpstreamEtaNotice? notice = upstreamEtaNoticeFrom(
      currentIndex: current,
      target: const UpstreamTarget(stopIndex: 0, reachedBound: -1),
      etaAtStop: minutesFromNow(4),
      scheduled: true,
      listStartsAtTheOrigin: false,
      originDistanceKm: null,
    );
    expect(notice, isNull);
  });

  test('a distance on the first stop is not a departure from it', () {
    // A distance at the first stop is road between it and the second, so the row
    // there is a bus pulling in, not one ready to leave.
    final UpstreamEtaNotice? notice = upstreamEtaNoticeFrom(
      currentIndex: current,
      target: const UpstreamTarget(stopIndex: 0, reachedBound: -1),
      etaAtStop: minutesFromNow(4),
      scheduled: true,
      listStartsAtTheOrigin: true,
      originDistanceKm: 1.2,
    );
    expect(notice, isNull);
  });

  test('a distance further along leaves the answer alone', () {
    final UpstreamEtaNotice? notice = upstreamEtaNoticeFrom(
      currentIndex: current,
      target: const UpstreamTarget(stopIndex: 5, reachedBound: -1),
      etaAtStop: minutesFromNow(9),
      scheduled: false,
      listStartsAtTheOrigin: false,
      originDistanceKm: 1.2,
    );
    expect(notice, isNotNull);
    expect(notice!.stopIndex, 5);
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
    // The bus has reached 7, so 7 cannot be its next stop: the viewed stop is,
    // and the banner says to get ready there rather than pointing at 7. The bus
    // standing at 7 is what says so, with or without a row here waiting.
    expect(notice, isNotNull);
    expect(notice!.stopIndex, current);
    expect(notice.remainingStops, 0);
  });

  test('the viewed stop is announced while its bus is still coming', () {
    final UpstreamEtaNotice? notice = findUpstreamEtaNotice(
      currentIndex: current,
      stopCount: stops,
      scheduled: false,
      currentRows: StopEtaRows(
        first: minutesFromNow(6),
        second: minutesFromNow(36),
      ),
      // 7 is later than 8, so the rows move backwards: the bus is on the leg
      // between the two stops and is heading for the viewed stop itself.
      upstream: <UpstreamEtaSample>[sample(7, 30, 60)],
      viewedStopWaits: true,
    );
    // KMB 290A 將軍澳廣場 lost its banner here: the walk named the viewed stop
    // and the notice was thrown away, so a bus 6 minutes out said nothing.
    expect(notice, isNotNull);
    expect(notice!.stopIndex, current);
    expect(notice.eta, minutesFromNow(6));
  });

  test('a viewed stop with no bus coming says nothing', () {
    final UpstreamEtaNotice? notice = findUpstreamEtaNotice(
      currentIndex: current,
      stopCount: stops,
      scheduled: false,
      currentRows: StopEtaRows(
        first: minutesFromNow(-2),
        second: minutesFromNow(28),
      ),
      upstream: <UpstreamEtaSample>[sample(7, 20, 50)],
    );
    // Nothing at this stop reports a distance, so there is no bus to wave at.
    expect(notice, isNull);
  });
}
