import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/eta/clients/kmb_eta_v3_client.dart';
import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const String _testSeed = '000102030405060708090A0B0C0D0E0F';

RouteEntry _route({
  int stops = 3,
  String serviceType = '1',
  String route = '690',
}) {
  return RouteEntry(
    key: '690+1+CENTRAL+HONG SING GARDEN',
    slug: '690-1-CENTRAL-HONG-SING-GARDEN',
    route: route,
    serviceType: serviceType,
    companies: const <BusCompany>[BusCompany.kmb, BusCompany.ctb],
    orig: const Terminal(en: 'CENTRAL', zh: '中環'),
    dest: const Terminal(en: 'HONG SING GARDEN', zh: '康盛花園'),
    stops: <BusCompany, List<String>>{
      BusCompany.kmb: <String>[
        for (int index = 0; index < stops; index++) 'STOP$index',
      ],
    },
    bound: const <BusCompany, String>{BusCompany.kmb: 'O'},
    seq: 1,
  );
}

http.Response _json(Object body, [int status = 200]) {
  return http.Response(
    jsonEncode(body),
    status,
    headers: const <String, String>{'content-type': 'application/json'},
  );
}

KmbEtaV3Client _client(MockClient mock) {
  return KmbEtaV3Client(
    client: mock,
    seedHex: _testSeed,
    now: () => DateTime.utc(2026, 11, 16, 14, 0, 0),
    randomBytes: () => Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6]),
  );
}

void main() {
  test('parses live rows and maps the circular terminal sequence', () async {
    final MockClient mock = MockClient((http.Request request) async {
      expect(request.method, 'POST');
      expect(request.url.host, 'etav3.kmb.hk');
      expect(request.url.queryParameters['action'], 'geteta');
      expect(request.body, contains('"d"'));
      expect(request.body, contains('"ctr"'));
      return _json(<Object>[
        <String, Object>{
          'routeNo': '690',
          'bound': 1,
          'service_type': 1,
          'seq': 0,
          'responsecode': 0,
          'eta': <Object>[
            <String, Object>{
              't': '22:25 ☘',
              'ex': '2026-11-16 22:25:57',
              'dis': 5547,
              'w': 'Y',
              'wifi': 'Y',
              'ol': '5',
            },
            <String, dynamic>{
              't': '22:47 預定班次☘',
              'ex': '2026-11-16 22:47:00',
              'dis': null,
              'w': 'Y',
              'ol': 'F',
            },
          ],
        },
        <String, Object>{
          'routeNo': '690',
          'bound': 1,
          'service_type': 1,
          'seq': 1,
          'responsecode': 0,
          'eta': <Object>[
            <String, Object>{
              't': '22:29 九巴',
              'ex': '2026-11-16 22:29:57',
              'dis': 2984,
            },
            <String, dynamic>{
              't': '22:31 CTB',
              'ex': '2026-11-16 22:31:57',
              'dis': null,
            },
          ],
        },
        <String, Object>{
          'routeNo': '690',
          'bound': 1,
          'service_type': 1,
          'seq': 999,
          'responsecode': 0,
          'eta': <Object>[
            <String, Object>{
              't': '22:52 尾班車 九巴☘',
              'ex': '2026-11-16 22:52:59',
              'dis': 14941,
            },
          ],
        },
      ]);
    });

    final KmbRouteEtas? answer = await _client(
      mock,
    ).fetchRouteEtas(_route(), language: 'zh');
    final Map<int, List<BusEta>>? result = answer?.kmb;

    expect(result, isNotNull);
    expect(result!.keys.toSet(), <int>{0, 1, 2});
    expect(result[0], hasLength(2));
    expect(result[0]!.first.distanceKm, closeTo(5.547, 0.0001));
    expect(result[0]!.first.solarPowered, isTrue);
    expect(result[0]!.first.occupancyPercent, 65);
    expect(result[0]!.first.occupancyMinPercent, 50);
    expect(result[0]!.first.occupancyMaxPercent, 80);
    expect(result[0]!.first.kmbProprietary, isTrue);
    expect(result[0]!.first.doubleWheelchair, isTrue);
    expect(result[0]!.first.wheelchair, isFalse);
    expect(result[0]!.last.scheduled, isTrue);
    expect(result[0]!.last.occupancyPercent, 100);
    expect(result[0]!.last.occupancyMinPercent, 100);
    expect(result[0]!.last.occupancyMaxPercent, 100);
    expect(result[1], hasLength(1));
    expect(result[1]!.single.remarkZh, isEmpty);
    expect(result[2]!.single.remarkZh, contains('尾班車'));
    expect(result[2]!.single.solarPowered, isTrue);
  });

  test('marks a row whose bus runs another service type', () async {
    // KMB 290A 特別班: the page is service type 2, its first stop answers with a
    // bus on the special trip, and every stop below it is served by a regular
    // 彩明 trip whose distances are measured on that longer road.
    final MockClient mock = MockClient((http.Request request) async {
      return _json(<Object>[
        <String, Object>{
          'routeNo': '290A',
          'bound': 1,
          'service_type': 2,
          'seq': 0,
          'responsecode': 0,
          'eta': <Object>[
            <String, Object>{
              't': '16:20 尾班車',
              'ex': '2026-11-16 16:20:00',
              'bus_service_type': 2,
              'dis': 0,
            },
          ],
        },
        <String, Object>{
          'routeNo': '290A',
          'bound': 1,
          'service_type': 2,
          'seq': 1,
          'responsecode': 0,
          'eta': <Object>[
            <String, Object>{
              't': '15:32',
              'ex': '2026-11-16 15:32:10',
              'bus_service_type': 1,
              'dis': 1306,
            },
            <String, Object>{
              't': '15:56',
              'ex': '2026-11-16 15:56:00',
              'dis': 8545,
            },
          ],
        },
      ]);
    });

    final KmbRouteEtas? answer = await _client(
      mock,
    ).fetchRouteEtas(_route(stops: 2, serviceType: '2'), language: 'zh');
    final Map<int, List<BusEta>>? result = answer?.kmb;

    expect(result, isNotNull);
    expect(result![0]!.single.otherServiceBus, isFalse);
    expect(result[0]!.single.busServiceType, 2);
    expect(result[1]!.first.otherServiceBus, isTrue);
    expect(result[1]!.first.busServiceType, 1);
    // A row that says nothing about its trip is taken as this route's own.
    expect(result[1]!.last.otherServiceBus, isFalse);
  });

  test('keeps no-service placeholder as an empty-state row', () async {
    final MockClient mock = MockClient((http.Request request) async {
      return _json(<Object>[
        <String, Object>{
          'routeNo': 'N290',
          'bound': 1,
          'service_type': 1,
          'seq': 0,
          'responsecode': 0,
          'eta': <Object>[
            <String, dynamic>{
              't': 'No scheduled departure at this moment',
              'ex': '2026-11-17 00:04:39',
              'dis': null,
              'ei': 'N',
            },
          ],
        },
      ]);
    });

    final KmbRouteEtas? answer = await _client(
      mock,
    ).fetchRouteEtas(_route(stops: 1), language: 'en');
    final Map<int, List<BusEta>>? result = answer?.kmb;

    expect(result, isNotNull);
    expect(result![0], hasLength(1));
    expect(result[0]!.single.eta, isNull);
    expect(result[0]!.single.remarkZh, '暫時沒有預定班次');
    expect(result[0]!.single.remarkEn, 'No scheduled departure at this moment');
  });

  test('keeps a last-bus-passed placeholder as an empty-state row', () async {
    final MockClient mock = MockClient((http.Request request) async {
      return _json(<Object>[
        <String, Object>{
          'routeNo': '290',
          'bound': 2,
          'service_type': 1,
          'seq': 0,
          'responsecode': 0,
          'eta': <Object>[
            <String, dynamic>{
              't': '尾班車已過本站',
              'ex': '2026-11-17 00:15:07',
              'dis': null,
              'ei': null,
            },
          ],
        },
      ]);
    });

    final KmbRouteEtas? answer = await _client(
      mock,
    ).fetchRouteEtas(_route(stops: 1), language: 'zh');
    final Map<int, List<BusEta>>? result = answer?.kmb;

    expect(result, isNotNull);
    expect(result![0], hasLength(1));
    expect(result[0]!.single.eta, isNull);
    expect(result[0]!.single.remarkZh, '尾班車已過本站');
    expect(
      result[0]!.single.remarkEn,
      'The last bus has departed from this bus stop',
    );
  });

  test('keeps a temporary diversion as a notice, not a departure', () async {
    final MockClient mock = MockClient((http.Request request) async {
      return _json(<Object>[
        <String, Object>{
          'routeNo': '1',
          'bound': 2,
          'service_type': 1,
          'seq': 0,
          'responsecode': 0,
          'eta': <Object>[
            <String, dynamic>{
              // A diversion on the whole route: 臨時改道暫停預報 at every stop,
              // each with an `ex` clock and no distance.
              't': '臨時改道暫停預報',
              'ex': '2026-12-24 17:45:00',
              'dis': null,
              'bus_service_type': 1,
            },
            <String, dynamic>{
              // The same status from a stop whose bus is still being tracked:
              // the diversion is read from the words, never from a distance
              // being missing.
              't': '臨時改道暫停預報',
              'ex': '2026-12-24 17:52:00',
              'dis': 1400,
              'bus_service_type': 1,
            },
          ],
        },
      ]);
    });

    final KmbRouteEtas? answer = await _client(
      mock,
    ).fetchRouteEtas(_route(stops: 1), language: 'zh');
    final Map<int, List<BusEta>>? result = answer?.kmb;

    expect(result, isNotNull);
    expect(result![0], hasLength(2));
    for (final BusEta row in result[0]!) {
      expect(row.eta, isNull);
      expect(row.remarkZh, '臨時改道暫停預報');
      expect(row.remarkEn, 'Temporarily diverted, no ETA available');
      expect(row.distanceKm, isNull);
      expect(row.isNoDeparture, isTrue);
    }
  });

  test('keeps a suspended stop as a notice, not a departure', () async {
    final MockClient mock = MockClient((http.Request request) async {
      return _json(<Object>[
        <String, Object>{
          'routeNo': '1',
          'bound': 2,
          'service_type': 1,
          'seq': 0,
          'responsecode': 0,
          'eta': <Object>[
            <String, dynamic>{
              // 臨時停用, as route 1 towards 竹園邨 sent at 尖沙咀轉車站 - 中間道:
              // no clock in the text, but a timestamp in `ex` all the same.
              't': '臨時停用',
              'ex': '2026-12-24 16:43:56',
              'dis': null,
              'bus_service_type': 1,
            },
          ],
        },
      ]);
    });

    final KmbRouteEtas? answer = await _client(
      mock,
    ).fetchRouteEtas(_route(stops: 1), language: 'zh');
    final Map<int, List<BusEta>>? result = answer?.kmb;

    expect(result, isNotNull);
    expect(result![0], hasLength(1));
    expect(result[0]!.single.eta, isNull);
    expect(result[0]!.single.remarkZh, '臨時停用');
    expect(result[0]!.single.remarkEn, 'This stop is temporarily suspended');
    expect(result[0]!.single.isNoDeparture, isTrue);
  });

  test('keeps a Citybus row apart, with the trip it runs', () async {
    final MockClient mock = MockClient((http.Request request) async {
      return _json(<Object>[
        <String, Object>{
          'routeNo': '690',
          'bound': 1,
          'service_type': 1,
          'seq': 0,
          'responsecode': 0,
          'eta': <Object>[
            <String, dynamic>{
              't': '23:20 CTB',
              'ex': '2026-11-16 23:20:00',
              'dis': null,
              'bus_service_type': 2,
            },
          ],
        },
      ]);
    });

    final KmbRouteEtas? answer = await _client(
      mock,
    ).fetchRouteEtas(_route(stops: 1), language: 'en');

    // The row is not drawn, placed or walked: only the trip it runs is read.
    expect(answer!.kmb[0], isEmpty);
    final BusEta citybus = answer.jointCitybus[0]!.single;
    expect(citybus.company, BusCompany.ctb);
    expect(citybus.eta, DateTime.utc(2026, 11, 16, 15, 20));
    expect(citybus.tripTypeLabel('zh'), '特別班');
  });

  test('a Citybus row with no service type is not kept', () async {
    final MockClient mock = MockClient((http.Request request) async {
      return _json(<Object>[
        <String, Object>{
          'routeNo': '690',
          'bound': 1,
          'service_type': 1,
          'seq': 0,
          'responsecode': 0,
          'eta': <Object>[
            <String, dynamic>{
              't': '23:20 城巴',
              'ex': '2026-11-16 23:20:00',
              'dis': null,
            },
          ],
        },
      ]);
    });

    final KmbRouteEtas? answer = await _client(
      mock,
    ).fetchRouteEtas(_route(stops: 1), language: 'zh');

    expect(answer!.kmb[0], isEmpty);
    expect(answer.jointCitybus, isEmpty);
  });

  test('splits larger routes into batches of at most 32', () async {
    int calls = 0;
    final MockClient mock = MockClient((http.Request request) async {
      calls++;
      return _json(<Object>[
        <String, Object>{
          'routeNo': '690',
          'bound': 1,
          'service_type': 1,
          'seq': 0,
          'responsecode': 0,
          'eta': <Object>[
            <String, Object>{
              't': '22:25',
              'ex': '2026-11-16 22:25:57',
              'dis': 100,
            },
          ],
        },
      ]);
    });

    final KmbRouteEtas? answer = await _client(
      mock,
    ).fetchRouteEtas(_route(stops: 33), language: 'zh');
    final Map<int, List<BusEta>>? result = answer?.kmb;

    expect(result, isNotNull);
    expect(calls, 2);
  });

  test('retries a 403 once with a fresh request', () async {
    int calls = 0;
    final MockClient mock = MockClient((http.Request request) async {
      calls++;
      if (calls == 1) {
        return _json(<String, Object>{'error': 'api key expired'}, 403);
      }
      return _json(<Object>[
        <String, Object>{
          'routeNo': '690',
          'bound': 1,
          'service_type': 1,
          'seq': 0,
          'responsecode': 0,
          'eta': <Object>[
            <String, Object>{
              't': '22:25',
              'ex': '2026-11-16 22:25:57',
              'dis': 100,
            },
          ],
        },
      ]);
    });

    final KmbRouteEtas? answer = await _client(
      mock,
    ).fetchRouteEtas(_route(stops: 1), language: 'zh');
    final Map<int, List<BusEta>>? result = answer?.kmb;

    expect(calls, 2);
    expect(result, isNotNull);
    expect(result![0], hasLength(1));
  });

  test('does not call the endpoint without a valid seed', () async {
    int calls = 0;
    final MockClient mock = MockClient((http.Request request) async {
      calls++;
      return _json(<Object>[]);
    });
    final KmbEtaV3Client client = KmbEtaV3Client(
      client: mock,
      seedHex: 'not-a-seed',
    );

    expect(client.isConfigured, isFalse);
    expect(await client.fetchRouteEtas(_route(), language: 'zh'), isNull);
    expect(calls, 0);
  });
}
