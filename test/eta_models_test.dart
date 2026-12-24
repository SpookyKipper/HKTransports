import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/eta/eta_display.dart';
import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/model/bus_models.dart';

BusEta busEta(DateTime? time, {BusCompany company = BusCompany.kmb}) {
  return BusEta(
    company: company,
    eta: time,
    remarkZh: '',
    remarkEn: '',
    destZh: '',
    destEn: '',
    etaSeq: 1,
  );
}

/// A Citybus entry of route 1 with the given service type: 1 is the regular
/// trip, 2 and up are the variants the number also runs.
RouteEntry citybusRoute(String serviceType) {
  return RouteEntry(
    key: 'ctb-1-$serviceType-I',
    slug: 'ctb-1-$serviceType-i',
    route: '1',
    serviceType: serviceType,
    companies: <BusCompany>[BusCompany.ctb],
    orig: Terminal(en: 'HAPPY VALLEY (UPPER)', zh: '跑馬地 (上)'),
    dest: Terminal(en: 'CENTRAL (MACAO FERRY)', zh: '中環 (港澳碼頭)'),
    stops: <BusCompany, List<String>>{
      BusCompany.ctb: <String>['happy-valley', 'central'],
    },
    bound: <BusCompany, String>{BusCompany.ctb: 'I'},
    seq: 0,
  );
}

void main() {
  final DateTime now = DateTime.utc(2026, 10, 31, 12, 0, 0);

  test('an ETA becomes departed after 30 seconds', () {
    expect(
      busEta(now.subtract(const Duration(seconds: 29))).hasDepartedAt(now),
      isFalse,
    );
    expect(
      busEta(now.subtract(const Duration(seconds: 30))).hasDepartedAt(now),
      isTrue,
    );
    expect(
      busEta(now.subtract(const Duration(seconds: 31))).hasDepartedAt(now),
      isTrue,
    );
  });

  test('future ETAs and missing times are not departed', () {
    expect(
      busEta(now.add(const Duration(seconds: 1))).hasDepartedAt(now),
      isFalse,
    );
    expect(busEta(null).hasDepartedAt(now), isFalse);
  });

  test('the departed grace period can be overridden', () {
    final BusEta eta = busEta(now.subtract(const Duration(seconds: 10)));
    expect(eta.hasDepartedAt(now), isFalse);
    expect(eta.hasDepartedAt(now, grace: const Duration(seconds: 10)), isTrue);
  });

  test('normalises scheduled status text by language', () {
    final BusEta eta = busEta(
      now,
    ).copyWith(statusZh: '原定班次', statusEn: 'Scheduled Bus');

    expect(eta.status('zh'), '預定班次');
    expect(eta.status('en'), 'Scheduled');
  });

  test('proprietary status and distance are localised', () {
    final BusEta eta = busEta(
      now,
    ).copyWith(statusZh: '未開出', statusEn: 'Not yet departed', distanceKm: 1.2);

    expect(eta.status('zh'), '未開出');
    expect(eta.status('en'), 'Not yet departed');
    expect(eta.distanceLabel('zh'), '1.2 公里');
    expect(eta.distanceLabel('en'), '1.2 km');
    expect(eta.isScheduledLike, isTrue);
  });

  test('schedule icon is hidden for imminent and departed ETAs', () {
    BusEta scheduled(DateTime time) =>
        busEta(time).copyWith(statusZh: '未開出', statusEn: 'Not yet departed');

    expect(
      scheduled(
        now.add(const Duration(minutes: 5)),
      ).shouldShowScheduleIcon(now),
      isTrue,
    );
    expect(
      scheduled(
        now.add(const Duration(seconds: 30)),
      ).shouldShowScheduleIcon(now),
      isFalse,
    );
    expect(
      scheduled(
        now.subtract(const Duration(minutes: 1)),
      ).shouldShowScheduleIcon(now),
      isFalse,
    );
    expect(
      busEta(now.add(const Duration(minutes: 5))).shouldShowScheduleIcon(now),
      isFalse,
    );
  });

  test(
    'proprietary time and minutes are preserved and shown in the base key',
    () {
      final BusEta base = busEta(now);
      final BusEta enriched = base.copyWith(
        proprietaryTime: '22:10',
        proprietaryMinutes: '3分鐘',
      );

      expect(enriched.proprietaryTime, '22:10');
      expect(enriched.proprietaryMinutes, '3分鐘');
      expect(etaDisplayKey(enriched), isNot(etaDisplayKey(base)));
    },
  );

  test('normalises scheduled remarks by language', () {
    final BusEta eta = BusEta(
      company: BusCompany.kmb,
      eta: now,
      remarkZh: '原定班次',
      remarkEn: 'Scheduled Bus',
      destZh: '甲',
      destEn: 'A',
      etaSeq: 1,
    );

    expect(eta.remark('zh'), '預定班次');
    expect(eta.remark('en'), 'Scheduled');
  });

  test('a row says which trip it belongs to when KMB reports one', () {
    final BusEta regular = busEta(now).copyWith(busServiceType: 1);
    final BusEta special = busEta(now).copyWith(busServiceType: 2);
    final BusEta unknown = busEta(now);

    expect(regular.tripTypeLabel('zh'), '常規班');
    expect(regular.tripTypeLabel('en'), 'Regular');
    expect(special.tripTypeLabel('zh'), '特別班');
    expect(special.tripTypeLabel('en'), 'Special');
    // The open-data and Citybus rows carry no service type, so they say nothing
    // rather than claiming to be a regular trip.
    expect(unknown.isSpecialTrip, isNull);
    expect(unknown.tripTypeLabel('zh'), isNull);
  });

  test('a Citybus row says nothing, whatever page it was opened on', () {
    // Citybus reports no service type in either feed, and its variants are
    // separate entries of the same number and bound. The page cannot tell which
    // trip a Citybus bus runs, so the row claims none.
    final BusEta row = busEta(now, company: BusCompany.ctb);

    expect(row.isSpecialTrip, isNull);
    expect(row.tripTypeLabel('zh'), isNull);
    expect(row.tripTypeLabel('en'), isNull);
  });

  test('a row of another company that names no trip says nothing', () {
    final BusEta minibus = busEta(
      now,
      company: BusCompany.gmb,
    ).copyWith(busServiceType: null);

    expect(minibus.tripTypeLabel('zh'), isNull);
  });

  test('only a diversion or a closed stop takes a stop off the route', () {
    // The words the feeds use when the route stops calling at a stop.
    expect(isRouteSkipRemark('Temporary diversion, ETA suspended', ''), isTrue);
    expect(isRouteSkipRemark('', '臨時改道暫停預報'), isTrue);
    expect(isRouteSkipRemark('', '臨時停用'), isTrue);
    // A served stop with no more buses tonight, or a bus that dropped out of
    // the feed, is still a stop the walk reads.
    expect(isRouteSkipRemark('', '尾班車已過本站'), isFalse);
    expect(isRouteSkipRemark('', '沒有預定班次'), isFalse);
    expect(isRouteSkipRemark('Scheduled Bus', '原定班次'), isFalse);
  });

  test('a row that announces an arrival, and one that only carries words', () {
    // The live KMB answer for a diverted route: every stop reads a notice and
    // no time, so there is no arrival under which a fare note could sit.
    final BusEta notice = busEta(
      null,
    ).copyWith(remarkZh: '臨時改道暫停預報', remarkEn: '');
    final BusEta arrival = busEta(now);
    final BusEta placeholder = busEta(now).copyWith(placeholderEta: true);
    final BusEta citybusMinutes = busEta(
      null,
      company: BusCompany.ctb,
    ).copyWith(proprietaryMinutes: '5');

    expect(arrival.announcesArrival, isTrue);
    expect(citybusMinutes.announcesArrival, isTrue);
    expect(notice.announcesArrival, isFalse);
    expect(placeholder.announcesArrival, isFalse);
  });

  test('live status does not change the base ETA animation key', () {
    final BusEta base = busEta(now);
    final BusEta enriched = base.copyWith(
      statusZh: '未開出',
      statusEn: 'Not yet departed',
      distanceKm: 1.2,
    );

    expect(etaDisplayKey(enriched), etaDisplayKey(base));
    expect(etaLiveStatusKey(enriched), isNot(etaLiveStatusKey(base)));
  });
}
