import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/eta/eta_display.dart';
import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/model/bus_models.dart';

void main() {
  final DateTime now = DateTime.utc(2026, 11, 14, 12);

  test('shows a dash when the ETA is earlier than now', () {
    expect(
      etaMinuteWaitLabel(
        now.subtract(const Duration(seconds: 30)),
        '分鐘',
        now: now,
      ),
      '- 分鐘',
    );
    expect(etaMinuteWaitLabel(now, '分鐘', now: now), '- 分鐘');
  });

  test('shows less than one minute only for a future ETA', () {
    expect(
      etaMinuteWaitLabel(now.add(const Duration(seconds: 30)), '分鐘', now: now),
      '<1 分鐘',
    );
    expect(
      etaMinuteWaitLabel(now.add(const Duration(seconds: 30)), '分', now: now),
      '<1 分',
    );
  });

  test('uses distance for the under-one-minute label', () {
    expect(etaUnderOneWaitLabel(true, '分鐘'), '<1 分鐘');
    expect(etaUnderOneWaitLabel(false, '分鐘'), '- 分鐘');
  });

  test('KMB proprietary ETA at 0.0 km counts as arrived', () {
    BusEta kmbEta(double? distanceKm) => BusEta(
      company: BusCompany.kmb,
      eta: now.add(const Duration(seconds: 30)),
      remarkZh: '',
      remarkEn: '',
      destZh: '',
      destEn: '',
      etaSeq: 1,
      distanceKm: distanceKm,
      kmbProprietary: true,
    );

    expect(etaArrivedAtStop(kmbEta(0.0)), isTrue);
    expect(etaArrivedAtStop(kmbEta(0.04)), isTrue);
    expect(etaArrivedAtStop(kmbEta(0.05)), isFalse);
    expect(etaArrivedAtStop(kmbEta(0.4)), isFalse);
    expect(etaArrivedAtStop(kmbEta(null)), isFalse);

    expect(kmbEta(0.0).distanceLabel('zh'), isNull);
    expect(kmbEta(0.0).distanceLabel('en'), isNull);
    expect(kmbEta(0.04).distanceLabel('zh'), isNull);
    expect(kmbEta(0.04).distanceLabel('en'), isNull);
    expect(kmbEta(0.4).distanceLabel('zh'), '0.4 公里');
    expect(kmbEta(0.4).distanceLabel('en'), '0.4 km');
  });

  test('shows whole minutes for an ETA at least one minute away', () {
    expect(
      etaMinuteWaitLabel(now.add(const Duration(minutes: 1)), '分鐘', now: now),
      '1 分鐘',
    );
    expect(
      etaMinuteWaitLabel(
        now.add(const Duration(minutes: 1, seconds: 59)),
        '分鐘',
        now: now,
      ),
      '1 分鐘',
    );
    expect(
      etaMinuteWaitLabel(now.add(const Duration(minutes: 5)), '分鐘', now: now),
      '5 分鐘',
    );
  });

  BusEta ctbEta({
    required int minutesAway,
    double? distanceKm,
    String? statusZh,
    String? statusEn,
  }) => BusEta(
    company: BusCompany.ctb,
    eta: DateTime.now().toUtc().add(Duration(minutes: minutesAway)),
    remarkZh: '',
    remarkEn: '',
    destZh: '',
    destEn: '',
    etaSeq: 1,
    distanceKm: distanceKm,
    statusZh: statusZh,
    statusEn: statusEn,
  );

  test('hides a distance that says arrived on a departure still ten away', () {
    expect(
      etaDistanceLabel(ctbEta(minutesAway: 12, distanceKm: 0), 'zh'),
      isNull,
    );
    expect(
      etaDistanceLabel(ctbEta(minutesAway: 20, distanceKm: 0.05), 'zh'),
      isNull,
    );
    // A bus that really is a few streets away keeps its number.
    expect(
      etaDistanceLabel(ctbEta(minutesAway: 12, distanceKm: 3.4), 'zh'),
      '3.4 公里',
    );
    // Close enough that the clock and the board agree.
    expect(
      etaDistanceLabel(ctbEta(minutesAway: 1, distanceKm: 0), 'zh'),
      '0.0 公里',
    );
    // The scan reads that row by its clock too, so the reading it cannot print
    // is not a reading that says the bus is here.
    expect(etaBusAtStop(ctbEta(minutesAway: 12, distanceKm: 0)), isFalse);
    expect(etaBusAtStop(ctbEta(minutesAway: 1, distanceKm: 0)), isTrue);
  });

  test('counts the minutes from a popup that sends only minutes', () {
    // Citybus can answer `9 分鐘` with no clock at all; the count is read from
    // those words so the readings below can still be judged.
    BusEta minutesOnly(
      String literal, {
      double? distanceKm,
      String? statusZh,
    }) => BusEta(
      company: BusCompany.ctb,
      eta: null,
      remarkZh: '',
      remarkEn: '',
      destZh: '',
      destEn: '',
      etaSeq: 1,
      distanceKm: distanceKm,
      statusZh: statusZh,
      statusEn: statusZh == null ? null : 'Arrived',
      proprietaryMinutes: literal,
    );

    expect(etaMinutesAway(minutesOnly('9分鐘')), 9);
    expect(etaMinutesAway(minutesOnly('即將到達')), 0);
    expect(etaMinutesAway(minutesOnly('9 分鐘', distanceKm: 0)), 9);
    expect(etaMinutesAway(ctbEta(minutesAway: 0)), lessThanOrEqualTo(0));

    expect(etaDistanceLabel(minutesOnly('10分鐘', distanceKm: 0), 'zh'), isNull);
    expect(etaDistanceLabel(minutesOnly('2分鐘', distanceKm: 0), 'zh'), '0.0 公里');
    expect(etaStatusLabel(minutesOnly('9分鐘', statusZh: '已到達'), 'zh'), isNull);
    expect(etaStatusLabel(minutesOnly('2分鐘', statusZh: '已到達'), 'zh'), '已到達');
  });

  test('drops a Citybus arrived status three minutes or more out', () {
    expect(
      etaStatusLabel(
        ctbEta(minutesAway: 4, statusZh: '已到達', statusEn: 'Arrived'),
        'zh',
      ),
      isNull,
    );
    expect(
      etaStatusLabel(
        ctbEta(minutesAway: 10, statusZh: '已到達', statusEn: 'Arrived'),
        'zh',
      ),
      isNull,
    );
    // Inside three minutes the board and the clock read the same way.
    expect(
      etaStatusLabel(
        ctbEta(minutesAway: 1, statusZh: '已到達', statusEn: 'Arrived'),
        'zh',
      ),
      '已到達',
    );
    // Other states are not an arrival and stay.
    expect(
      etaStatusLabel(
        ctbEta(minutesAway: 10, statusZh: '未開出', statusEn: 'Not yet departed'),
        'zh',
      ),
      '未開出',
    );
    // KMB is left alone.
    expect(
      etaStatusLabel(
        BusEta(
          company: BusCompany.kmb,
          eta: DateTime.now().toUtc().add(const Duration(minutes: 10)),
          remarkZh: '',
          remarkEn: '',
          destZh: '',
          destEn: '',
          etaSeq: 1,
          statusZh: '已到達',
          statusEn: 'Arrived',
          kmbProprietary: true,
        ),
        'zh',
      ),
      '已到達',
    );
  });
}
