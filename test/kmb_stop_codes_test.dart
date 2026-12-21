import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/kmb/kmb_stop_codes.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

RouteEntry _route({
  int stops = 4,
  String serviceType = '1',
  String bound = 'O',
  BusCompany company = BusCompany.kmb,
}) {
  return RouteEntry(
    key: '290A+$serviceType+$bound',
    slug: '290a-$serviceType-$bound',
    route: '290A',
    serviceType: serviceType,
    companies: <BusCompany>[company],
    orig: const Terminal(en: 'CHOI MING', zh: '彩明'),
    dest: const Terminal(en: 'TSUEN WAN WEST STATION', zh: '荃灣西站'),
    stops: <BusCompany, List<String>>{
      company: <String>[for (int index = 0; index < stops; index++) 'S$index'],
    },
    bound: <BusCompany, String>{company: bound},
    seq: 0,
  );
}

Map<String, dynamic> _stopRow(int seq, String english, {String type = '1'}) {
  return <String, dynamic>{
    'Seq': '$seq',
    'EName': english,
    'CName': english,
    'ServiceType': type,
  };
}

Map<String, dynamic> _answer(List<Map<String, dynamic>> stops) {
  return <String, dynamic>{
    'data': <String, dynamic>{'routeStops': stops},
  };
}

void main() {
  group('KMB stop codes from the route-stop answer', () {
    test('reads the code KMB appends to the stop name', () {
      final Map<int, String> codes = kmbStopCodesFromResponse(
        _answer(<Map<String, dynamic>>[
          _stopRow(0, 'CHOI MING BUS TERMINUS (TK915)'),
          _stopRow(1, 'TONG MING STREET PARK (TK107)'),
        ]),
        stopCount: 4,
        serviceType: '1',
      );
      expect(codes, <int, String>{0: 'TK915', 1: 'TK107'});
    });

    test('places the terminus KMB reports as 999 at the end of the route', () {
      final Map<int, String> codes = kmbStopCodesFromResponse(
        _answer(<Map<String, dynamic>>[
          _stopRow(999, 'TSUEN WAN WEST STATION BUS TERMINUS (TW977)'),
        ]),
        stopCount: 4,
        serviceType: '1',
      );
      expect(codes, <int, String>{3: 'TW977'});
    });

    test('skips a row of another service type', () {
      final Map<int, String> codes = kmbStopCodesFromResponse(
        _answer(<Map<String, dynamic>>[
          _stopRow(0, 'CHOI MING BUS TERMINUS (TK915)'),
          _stopRow(1, 'SOME SPECIAL STOP (TK999)', type: '2'),
        ]),
        stopCount: 4,
        serviceType: '1',
      );
      expect(codes, <int, String>{0: 'TK915'});
    });

    test('a truncated name carries no code and is left out', () {
      final Map<int, String> codes = kmbStopCodesFromResponse(
        _answer(<Map<String, dynamic>>[
          _stopRow(0, 'CHOI MING BUS TERMINUS (TK915)'),
          _stopRow(999, 'TSUEN WAN WEST STATION BUS TERMINUS(Alighting) (TW'),
        ]),
        stopCount: 4,
        serviceType: '1',
      );
      expect(codes, <int, String>{0: 'TK915'});
    });

    test('a stop outside the route is ignored', () {
      final Map<int, String> codes = kmbStopCodesFromResponse(
        _answer(<Map<String, dynamic>>[_stopRow(9, 'SOMEWHERE ELSE (TK915)')]),
        stopCount: 4,
        serviceType: '1',
      );
      expect(codes, isEmpty);
    });

    test('an empty or malformed answer yields no codes', () {
      expect(
        kmbStopCodesFromResponse(null, stopCount: 4, serviceType: '1'),
        isEmpty,
      );
      expect(
        kmbStopCodesFromResponse(
          <String, dynamic>{'data': <String, dynamic>{}},
          stopCount: 4,
          serviceType: '1',
        ),
        isEmpty,
      );
    });
  });

  group('fetching the codes', () {
    test('asks KMB for the direction and service type of the route', () async {
      Uri? requested;
      final Map<int, String> codes = await KmbStopCodes.fetch(
        _route(serviceType: '2'),
        client: MockClient((http.Request request) async {
          requested = request.url;
          return http.Response(
            jsonEncode(
              _answer(<Map<String, dynamic>>[
                _stopRow(0, 'CHOI MING BUS TERMINUS (TK915)', type: '2'),
              ]),
            ),
            200,
          );
        }),
      );
      expect(requested?.queryParameters['action'], 'getstops');
      expect(requested?.queryParameters['route'], '290A');
      expect(requested?.queryParameters['bound'], '1');
      expect(requested?.queryParameters['serviceType'], '2');
      expect(codes, <int, String>{0: 'TK915'});
    });

    test('the inbound direction is asked for as KMB numbers it', () async {
      Uri? requested;
      await KmbStopCodes.fetch(
        _route(bound: 'I'),
        client: MockClient((http.Request request) async {
          requested = request.url;
          return http.Response('{}', 200);
        }),
      );
      expect(requested?.queryParameters['bound'], '2');
    });

    test('a route KMB does not run is never asked for', () async {
      bool called = false;
      final Map<int, String> codes = await KmbStopCodes.fetch(
        _route(company: BusCompany.ctb),
        client: MockClient((http.Request request) async {
          called = true;
          return http.Response('{}', 200);
        }),
      );
      expect(called, isFalse);
      expect(codes, isEmpty);
    });

    test('a failed request leaves the page without codes', () async {
      final Map<int, String> codes = await KmbStopCodes.fetch(
        _route(),
        client: MockClient((http.Request request) async {
          return http.Response('nope', 500);
        }),
      );
      expect(codes, isEmpty);
    });
  });
}
