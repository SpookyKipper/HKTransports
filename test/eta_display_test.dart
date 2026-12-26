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
      etaDistanceLabel(
        ctbEta(minutesAway: 10, distanceKm: 0),
        'zh',
        minutes: 10,
      ),
      isNull,
    );
    expect(
      etaDistanceLabel(
        ctbEta(minutesAway: 20, distanceKm: 0.05),
        'zh',
        minutes: 20,
      ),
      isNull,
    );
    // A bus that really is a few streets away keeps its number.
    expect(
      etaDistanceLabel(
        ctbEta(minutesAway: 10, distanceKm: 3.4),
        'zh',
        minutes: 10,
      ),
      '3.4 公里',
    );
    // Close enough that the clock and the board agree.
    expect(
      etaDistanceLabel(ctbEta(minutesAway: 1, distanceKm: 0), 'zh', minutes: 1),
      '0.0 公里',
    );
  });

  test('drops a Citybus arrived status three minutes or more out', () {
    expect(
      etaStatusLabel(
        ctbEta(minutesAway: 3, statusZh: '已到達', statusEn: 'Arrived'),
        'zh',
        minutes: 3,
      ),
      isNull,
    );
    expect(
      etaStatusLabel(
        ctbEta(minutesAway: 10, statusZh: '已到達', statusEn: 'Arrived'),
        'zh',
        minutes: 10,
      ),
      isNull,
    );
    // Inside three minutes the board and the clock read the same way.
    expect(
      etaStatusLabel(
        ctbEta(minutesAway: 1, statusZh: '已到達', statusEn: 'Arrived'),
        'zh',
        minutes: 1,
      ),
      '已到達',
    );
    // Other states are not an arrival and stay.
    expect(
      etaStatusLabel(
        ctbEta(minutesAway: 10, statusZh: '未開出', statusEn: 'Not yet departed'),
        'zh',
        minutes: 10,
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
        minutes: 10,
      ),
      '已到達',
    );
  });
}
