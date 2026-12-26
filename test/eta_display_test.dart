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
    String? label(BusEta eta) => etaDistanceLabel(<BusEta>[eta], eta, 'zh');
    expect(label(ctbEta(minutesAway: 12, distanceKm: 0)), isNull);
    expect(label(ctbEta(minutesAway: 20, distanceKm: 0.05)), isNull);
    // A bus that really is a few streets away keeps its number.
    expect(label(ctbEta(minutesAway: 12, distanceKm: 3.4)), '3.4 公里');
    // Close enough that the clock and the board agree.
    expect(label(ctbEta(minutesAway: 1, distanceKm: 0)), '0.0 公里');
    // The scan reads that row by its clock too, so the reading it cannot print
    // is not a reading that says the bus is here.
    expect(etaBusAtStop(ctbEta(minutesAway: 12, distanceKm: 0)), isFalse);
    expect(etaBusAtStop(ctbEta(minutesAway: 1, distanceKm: 0)), isTrue);
  });

  test('one impossible distance takes the whole stop with it', () {
    final BusEta stale = ctbEta(minutesAway: 15, distanceKm: 0);
    final BusEta further = ctbEta(minutesAway: 40, distanceKm: 3.2);
    expect(etaDistanceIsStale(stale), isTrue);
    expect(etaDistanceIsStale(further), isFalse);
    // The board answered with the bus it last saw there, so the rows printed
    // beside that answer were read off the same position.
    expect(stopDistancesAreStale(<BusEta>[stale, further]), isTrue);
    expect(stopDistancesAreStale(<BusEta>[further]), isFalse);
    // Every row at that stop loses its distance, not only the stale one: the
    // numbers beside it were read off the same position.
    expect(etaDistanceLabel(<BusEta>[stale, further], stale, 'zh'), isNull);
    expect(etaDistanceLabel(<BusEta>[stale, further], further, 'zh'), isNull);
    expect(etaDistanceLabel(<BusEta>[further], further, 'zh'), '3.2 公里');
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

    final BusEta tenOut = minutesOnly('10分鐘', distanceKm: 0);
    final BusEta twoOut = minutesOnly('2分鐘', distanceKm: 0);
    expect(etaDistanceLabel(<BusEta>[tenOut], tenOut, 'zh'), isNull);
    expect(etaDistanceLabel(<BusEta>[twoOut], twoOut, 'zh'), '0.0 公里');
    expect(etaStatusLabel(minutesOnly('9分鐘', statusZh: '已到達'), 'zh'), isNull);
    expect(etaStatusLabel(minutesOnly('2分鐘', statusZh: '已到達'), 'zh'), isNull);
    expect(etaStatusLabel(minutesOnly('即將到達', statusZh: '已到達'), 'zh'), '已到達');
  });

  test('drops a Citybus arrived or arriving status past a minute out', () {
    BusEta secondsAway(int seconds, {String? statusZh, String? statusEn}) =>
        BusEta(
          company: BusCompany.ctb,
          eta: DateTime.now().toUtc().add(Duration(seconds: seconds)),
          remarkZh: '',
          remarkEn: '',
          destZh: '',
          destEn: '',
          etaSeq: 1,
          statusZh: statusZh,
          statusEn: statusEn,
        );

    // Sixty-one seconds out is past the minute those words describe.
    expect(
      etaStatusLabel(
        secondsAway(90, statusZh: '已到達', statusEn: 'Arrived'),
        'zh',
      ),
      isNull,
    );
    expect(
      etaStatusLabel(
        secondsAway(90, statusZh: '即將到達', statusEn: 'Arriving'),
        'zh',
      ),
      isNull,
    );
    // Inside the minute the board and the clock read the same way.
    expect(
      etaStatusLabel(
        secondsAway(20, statusZh: '已到達', statusEn: 'Arrived'),
        'zh',
      ),
      '已到達',
    );
    expect(
      etaStatusLabel(
        secondsAway(20, statusZh: '即將到達', statusEn: 'Arriving'),
        'zh',
      ),
      '即將到達',
    );
    // Other states say nothing about where the bus is and stay.
    expect(
      etaStatusLabel(
        secondsAway(600, statusZh: '未開出', statusEn: 'Not yet departed'),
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

  test('a board claiming the bus is here takes the stop\'s distances', () {
    // What the popup actually answers at 14's 斜炮頂: two rows `即將到達` with no
    // 距離 at all, one row with `距離: 6.7公里`. The second row is fifteen minutes
    // out, so those words cannot be its, and the number beside the third row was
    // read off the same board.
    BusEta arriving(int seconds) => BusEta(
      company: BusCompany.ctb,
      eta: DateTime.now().toUtc().add(Duration(seconds: seconds)),
      remarkZh: '',
      remarkEn: '',
      destZh: '',
      destEn: '',
      etaSeq: 1,
      statusZh: '即將到達',
      statusEn: 'Arriving',
    );
    final BusEta fifteenOut = arriving(15 * 60);
    final BusEta withDistance = BusEta(
      company: BusCompany.ctb,
      eta: DateTime.now().toUtc().add(const Duration(minutes: 31)),
      remarkZh: '',
      remarkEn: '',
      destZh: '',
      destEn: '',
      etaSeq: 3,
      distanceKm: 6.7,
    );
    expect(etaDistanceIsStale(fifteenOut), isTrue);
    expect(stopDistancesAreStale(<BusEta>[fifteenOut, withDistance]), isTrue);
    expect(
      etaDistanceLabel(<BusEta>[fifteenOut, withDistance], withDistance, 'zh'),
      isNull,
    );
    // The bus it names is not standing at the stop, whatever its words said.
    expect(etaBusAtStop(fifteenOut), isFalse);
    // Under the minute the words are the row's own and the stop keeps its
    // distances.
    final BusEta arrivingNow = arriving(20);
    expect(etaDistanceIsStale(arrivingNow), isFalse);
    expect(
      etaBusAtStop(
        BusEta(
          company: BusCompany.ctb,
          eta: DateTime.now().toUtc().add(const Duration(seconds: 20)),
          remarkZh: '',
          remarkEn: '',
          destZh: '',
          destEn: '',
          etaSeq: 1,
          statusZh: '已到達',
          statusEn: 'Arrived',
        ),
      ),
      isTrue,
    );
    expect(
      etaDistanceLabel(<BusEta>[arrivingNow, withDistance], withDistance, 'zh'),
      '6.7 公里',
    );
  });

  test('counts from the clock when the board claims the bus is here', () {
    BusEta citybusRow(int seconds, {double? distanceKm}) => BusEta(
      company: BusCompany.ctb,
      eta: DateTime.now().toUtc().add(Duration(seconds: seconds)),
      remarkZh: '',
      remarkEn: '',
      destZh: '',
      destEn: '',
      etaSeq: 1,
      distanceKm: distanceKm,
      statusZh: '已到達',
      statusEn: 'Arrived',
      proprietaryMinutes: '即將到達',
    );

    // The popup says the bus is here while its own clock says four minutes: the
    // clock wins, and the row counts down like any other.
    expect(citybusWaitLabel(citybusRow(240), 4, '分鐘'), '4 分鐘');
    // Under the minute those words are the answer, and the status is shown
    // instead of a countdown.
    expect(citybusWaitLabel(citybusRow(20, distanceKm: 0), 0, '分鐘'), isNull);
  });
}
