import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/eta/eta_service.dart';
import 'package:hktransports/bus/model/bus_models.dart';

RouteEntry _route(List<BusCompany> companies) {
  return RouteEntry(
    key: 'joint',
    slug: 'joint',
    route: '1',
    serviceType: '1',
    companies: companies,
    orig: const Terminal(en: 'A', zh: '甲'),
    dest: const Terminal(en: 'B', zh: '乙'),
    stops: const <BusCompany, List<String>>{},
    bound: const <BusCompany, String>{},
    seq: 1,
  );
}

BusEta _eta(
  BusCompany company, {
  String? statusZh,
  String? statusEn,
  DateTime? time,
  bool proprietary = false,
  double? distanceKm,
  int? busServiceType,
  String remarkZh = '',
  String remarkEn = '',
}) {
  return BusEta(
    company: company,
    eta: time ?? DateTime.utc(2026, 11, 16, 12),
    remarkZh: remarkZh,
    remarkEn: remarkEn,
    destZh: '乙',
    destEn: 'B',
    etaSeq: 1,
    statusZh: statusZh,
    statusEn: statusEn,
    proprietaryTime: proprietary ? '12:00' : null,
    distanceKm: distanceKm,
    busServiceType: busServiceType,
  );
}

void main() {
  test('removes Citybus KMB/LWB rows on joint routes', () {
    final List<BusEta> result = filterJointOperatorEtas(
      _route(const <BusCompany>[BusCompany.ctb, BusCompany.kmb]),
      <BusEta>[
        _eta(BusCompany.ctb, statusZh: '九巴'),
        _eta(BusCompany.ctb, statusEn: 'KMB'),
        _eta(BusCompany.ctb, statusZh: '龍運'),
        _eta(BusCompany.ctb, statusEn: 'LWB'),
        _eta(BusCompany.ctb, statusEn: 'En route'),
        _eta(BusCompany.kmb),
      ],
    );

    expect(result, hasLength(2));
    expect(result[0].statusEn, 'En route');
    expect(result[1].company, BusCompany.kmb);
  });

  test('removes a Citybus LWB duplicate within the time window', () {
    final List<BusEta> result = filterJointOperatorEtas(
      _route(const <BusCompany>[BusCompany.ctb, BusCompany.kmb]),
      <BusEta>[
        _eta(BusCompany.kmb, time: DateTime.utc(2026, 11, 16, 12, 0, 30)),
        _eta(
          BusCompany.ctb,
          time: DateTime.utc(2026, 11, 16, 12, 1),
          statusZh: '預定班次',
          proprietary: true,
        ),
      ],
    );

    expect(result, hasLength(1));
    expect(result.single.company, BusCompany.kmb);
  });

  test('keeps Citybus rows outside the duplicate time window', () {
    final List<BusEta> result = filterJointOperatorEtas(
      _route(const <BusCompany>[BusCompany.ctb, BusCompany.kmb]),
      <BusEta>[
        _eta(BusCompany.kmb, time: DateTime.utc(2026, 11, 16, 12)),
        _eta(
          BusCompany.ctb,
          time: DateTime.utc(2026, 11, 16, 12, 2),
          statusZh: '預定班次',
          proprietary: true,
        ),
      ],
    );

    expect(result, hasLength(2));
  });

  test('keeps a live Citybus vehicle near a KMB departure', () {
    final List<BusEta> result = filterJointOperatorEtas(
      _route(const <BusCompany>[BusCompany.ctb, BusCompany.kmb]),
      <BusEta>[
        _eta(BusCompany.kmb, time: DateTime.utc(2026, 11, 16, 12)),
        _eta(
          BusCompany.ctb,
          time: DateTime.utc(2026, 11, 16, 12, 1),
          distanceKm: 1.2,
          proprietary: true,
        ),
      ],
    );

    expect(result, hasLength(2));
  });

  test('keeps open-data Citybus rows near a KMB departure', () {
    final List<BusEta> result = filterJointOperatorEtas(
      _route(const <BusCompany>[BusCompany.ctb, BusCompany.kmb]),
      <BusEta>[
        _eta(BusCompany.kmb, time: DateTime.utc(2026, 11, 16, 12)),
        _eta(BusCompany.ctb, time: DateTime.utc(2026, 11, 16, 12, 1)),
      ],
    );

    expect(result, hasLength(2));
  });

  test('keeps rows on routes without KMB', () {
    final List<BusEta> result = filterJointOperatorEtas(
      _route(const <BusCompany>[BusCompany.ctb]),
      <BusEta>[_eta(BusCompany.ctb, statusEn: 'KMB')],
    );

    expect(result, hasLength(1));
  });

  test('drops the operator period remark on a joint route', () {
    // Citybus writes 九巴時段 (KMB Cycle) on the departures KMB runs. A joint
    // line lists both companies on every row, so the words say nothing the row
    // does not already say.
    final List<BusEta> result = filterJointOperatorEtas(
      _route(const <BusCompany>[BusCompany.ctb, BusCompany.kmb]),
      <BusEta>[
        _eta(BusCompany.ctb, remarkZh: '九巴時段', remarkEn: 'KMB Cycle'),
        _eta(
          BusCompany.ctb,
          statusZh: '預定班次',
          remarkZh: '九巴時段',
          remarkEn: 'KMB Cycle',
        ),
      ],
    );

    expect(result, hasLength(2));
    for (final BusEta eta in result) {
      expect(eta.remarkZh, isEmpty);
      expect(eta.remarkEn, isEmpty);
    }
  });

  test('keeps a notice that is more than an operator period', () {
    final List<BusEta> result = filterJointOperatorEtas(
      _route(const <BusCompany>[BusCompany.ctb, BusCompany.kmb]),
      <BusEta>[
        _eta(BusCompany.ctb, remarkZh: '只於星期一至五提供服務'),
        _eta(BusCompany.ctb, remarkEn: 'En route'),
      ],
    );

    expect(result, hasLength(2));
    expect(result[0].remarkZh, '只於星期一至五提供服務');
    expect(result[1].remarkEn, 'En route');
  });

  test('keeps the operator period remark where the line has one operator', () {
    final List<BusEta> result = filterJointOperatorEtas(
      _route(const <BusCompany>[BusCompany.ctb]),
      <BusEta>[_eta(BusCompany.ctb, remarkZh: '九巴時段', remarkEn: 'KMB Cycle')],
    );

    expect(result.single.remarkZh, '九巴時段');
  });

  test('reads the operator period remark from either language', () {
    expect(isOperatorPeriodRemark('', '九巴時段'), isTrue);
    expect(isOperatorPeriodRemark('KMB Cycle', ''), isTrue);
    expect(isOperatorPeriodRemark('', '城巴時段'), isTrue);
    expect(isOperatorPeriodRemark('', '只於星期一至五提供服務'), isFalse);
    expect(isOperatorPeriodRemark('En route', ''), isFalse);
    expect(isOperatorPeriodRemark('', '沒有預定班次'), isFalse);
  });

  test('names a Citybus departure from the KMB row announcing it', () {
    final List<BusEta> result = labelJointCitybusTrips(
      rows: <BusEta>[
        _eta(BusCompany.ctb, time: DateTime.utc(2026, 11, 16, 12, 4)),
      ],
      jointRows: <BusEta>[
        _eta(
          BusCompany.ctb,
          time: DateTime.utc(2026, 11, 16, 12, 4),
          busServiceType: 2,
        ),
      ],
    );

    expect(result.single.tripTypeLabel('zh'), '特別班');
  });

  test('the same bus two minutes apart is still that bus', () {
    // 101 at 士美菲路 read 15:17 on Citybus' board and 15:19:09 on KMB: one
    // answers minutes remaining, the other the timetable instant.
    final List<BusEta> result = labelJointCitybusTrips(
      rows: <BusEta>[
        _eta(BusCompany.ctb, time: DateTime.utc(2026, 11, 16, 7, 17)),
      ],
      jointRows: <BusEta>[
        _eta(
          BusCompany.ctb,
          time: DateTime.utc(2026, 11, 16, 7, 19, 9),
          busServiceType: 2,
        ),
      ],
    );

    expect(result.single.tripTypeLabel('zh'), '特別班');
  });

  test('two Citybus buses do not both wear the first one\'s trip', () {
    final List<BusEta> result = labelJointCitybusTrips(
      rows: <BusEta>[
        _eta(BusCompany.ctb, time: DateTime.utc(2026, 11, 16, 12, 4)),
        _eta(BusCompany.ctb, time: DateTime.utc(2026, 11, 16, 12, 16)),
      ],
      jointRows: <BusEta>[
        _eta(
          BusCompany.ctb,
          time: DateTime.utc(2026, 11, 16, 12, 5),
          busServiceType: 2,
        ),
      ],
    );

    expect(result.first.tripTypeLabel('zh'), '特別班');
    expect(result.last.tripTypeLabel('zh'), isNull);
  });

  test('a Citybus row no KMB row announces keeps no trip', () {
    final List<BusEta> result = labelJointCitybusTrips(
      rows: <BusEta>[
        _eta(BusCompany.ctb, time: DateTime.utc(2026, 11, 16, 12, 4)),
      ],
      jointRows: <BusEta>[
        _eta(
          BusCompany.ctb,
          time: DateTime.utc(2026, 11, 16, 12, 40),
          busServiceType: 2,
        ),
      ],
    );

    expect(result.single.tripTypeLabel('zh'), isNull);
  });

  test('a stop KMB reports nothing for leaves the Citybus row unnamed', () {
    final List<BusEta> result = labelJointCitybusTrips(
      rows: <BusEta>[_eta(BusCompany.ctb)],
      jointRows: const <BusEta>[],
    );

    expect(result.single.tripTypeLabel('zh'), isNull);
  });

  test('a KMB row keeps its own trip, whatever Citybus says', () {
    final List<BusEta> result = labelJointCitybusTrips(
      rows: <BusEta>[
        _eta(
          BusCompany.kmb,
          time: DateTime.utc(2026, 11, 16, 12, 4),
          busServiceType: 1,
        ),
      ],
      jointRows: <BusEta>[
        _eta(
          BusCompany.ctb,
          time: DateTime.utc(2026, 11, 16, 12, 4),
          busServiceType: 2,
        ),
      ],
    );

    expect(result.single.tripTypeLabel('zh'), '常規班');
  });
}
