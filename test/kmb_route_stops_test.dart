import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/kmb/kmb_route_stops.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

RouteEntry _route({
  String number = '290A',
  int stops = 4,
  String serviceType = '1',
  String bound = 'O',
  BusCompany company = BusCompany.kmb,
}) {
  return RouteEntry(
    key: '$number+$serviceType+$bound',
    slug: '${number.toLowerCase()}-$serviceType-$bound',
    route: number,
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

Map<String, dynamic> _stopRow(
  int seq,
  String english, {
  String type = '1',
  String fare = '5.80000000',
}) {
  return <String, dynamic>{
    'Seq': '$seq',
    'EName': english,
    'CName': english,
    'ServiceType': type,
    'AirFare': fare,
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
      final Map<int, String> codes = kmbRouteStopsFromResponse(
        _answer(<Map<String, dynamic>>[
          _stopRow(0, 'CHOI MING BUS TERMINUS (TK915)'),
          _stopRow(1, 'TONG MING STREET PARK (TK107)'),
        ]),
        stopCount: 4,
        serviceType: '1',
      ).codes;
      expect(codes, <int, String>{0: 'TK915', 1: 'TK107'});
    });

    test('places the terminus KMB reports as 999 at the end of the route', () {
      final Map<int, String> codes = kmbRouteStopsFromResponse(
        _answer(<Map<String, dynamic>>[
          _stopRow(999, 'TSUEN WAN WEST STATION BUS TERMINUS (TW977)'),
        ]),
        stopCount: 4,
        serviceType: '1',
      ).codes;
      expect(codes, <int, String>{3: 'TW977'});
    });

    test('skips a row of another service type', () {
      final Map<int, String> codes = kmbRouteStopsFromResponse(
        _answer(<Map<String, dynamic>>[
          _stopRow(0, 'CHOI MING BUS TERMINUS (TK915)'),
          _stopRow(1, 'SOME SPECIAL STOP (TK999)', type: '2'),
        ]),
        stopCount: 4,
        serviceType: '1',
      ).codes;
      expect(codes, <int, String>{0: 'TK915'});
    });

    test('a truncated name carries no code and is left out', () {
      final Map<int, String> codes = kmbRouteStopsFromResponse(
        _answer(<Map<String, dynamic>>[
          _stopRow(0, 'CHOI MING BUS TERMINUS (TK915)'),
          _stopRow(999, 'TSUEN WAN WEST STATION BUS TERMINUS(Alighting) (TW'),
        ]),
        stopCount: 4,
        serviceType: '1',
      ).codes;
      expect(codes, <int, String>{0: 'TK915'});
    });

    test('a stop outside the route is ignored', () {
      final Map<int, String> codes = kmbRouteStopsFromResponse(
        _answer(<Map<String, dynamic>>[_stopRow(9, 'SOMEWHERE ELSE (TK915)')]),
        stopCount: 4,
        serviceType: '1',
      ).codes;
      expect(codes, isEmpty);
    });

    test('an empty or malformed answer yields no codes', () {
      expect(
        kmbRouteStopsFromResponse(null, stopCount: 4, serviceType: '1').codes,
        isEmpty,
      );
      expect(
        kmbRouteStopsFromResponse(
          <String, dynamic>{'data': <String, dynamic>{}},
          stopCount: 4,
          serviceType: '1',
        ).codes,
        isEmpty,
      );
    });
  });

  group('KMB fares from the route-stop answer', () {
    test('reads the fare charged from each stop, as the column writes it', () {
      final Map<int, String> fares = kmbRouteStopsFromResponse(
        _answer(<Map<String, dynamic>>[
          _stopRow(0, 'CHOI MING (TK915)', fare: '10.10000000'),
          _stopRow(1, 'TONG MING STREET PARK (TK107)', fare: '12.10000000'),
          _stopRow(2, 'SOME STOP (TK108)', fare: '6.50000000'),
          _stopRow(999, 'TSUEN WAN WEST STATION (TW977)', fare: '0.00000000'),
        ]),
        stopCount: 4,
        serviceType: '1',
      ).fares;
      expect(fares, <int, String>{0: '10.1', 1: '12.1', 2: '6.5'});
    });

    test(
      'the terminus is left unpriced, even when KMB reports a fare there',
      () {
        final Map<int, String> fares = kmbRouteStopsFromResponse(
          _answer(<Map<String, dynamic>>[
            _stopRow(0, 'CHOI MING (TK915)'),
            _stopRow(999, 'TSUEN WAN WEST STATION (TW977)', fare: '6.50000000'),
          ]),
          stopCount: 2,
          serviceType: '1',
        ).fares;
        expect(fares, <int, String>{0: '5.8'});
      },
    );

    test('a whole dollar is written without decimals', () {
      final Map<int, String> fares = kmbRouteStopsFromResponse(
        _answer(<Map<String, dynamic>>[
          _stopRow(0, 'CHOI MING (TK915)', fare: '8.00000000'),
        ]),
        stopCount: 2,
        serviceType: '1',
      ).fares;
      expect(fares, <int, String>{0: '8'});
    });

    test('a fare of nothing is left out rather than priced at zero', () {
      expect(kmbFareText('0.00000000'), isNull);
      expect(kmbFareText(''), isNull);
      expect(kmbFareText(null), isNull);
      expect(kmbFareText('15.70000000'), '15.7');
    });

    test('a row of another service type prices nothing', () {
      final Map<int, String> fares = kmbRouteStopsFromResponse(
        _answer(<Map<String, dynamic>>[
          _stopRow(0, 'CHOI MING (TK915)', type: '2', fare: '9.90000000'),
        ]),
        stopCount: 2,
        serviceType: '1',
      ).fares;
      expect(fares, isEmpty);
    });
  });

  group('fetching the codes', () {
    test('asks KMB for the direction and service type of the route', () async {
      Uri? requested;
      final ({Map<int, String> codes, Map<int, String> fares}) answer =
          await KmbRouteStops.fetch(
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
      expect(answer.codes, <int, String>{0: 'TK915'});
      expect(answer.fares, <int, String>{0: '5.8'});
    });

    test('the inbound direction is asked for as KMB numbers it', () async {
      Uri? requested;
      await KmbRouteStops.fetch(
        _route(bound: 'I'),
        client: MockClient((http.Request request) async {
          requested = request.url;
          return http.Response('{}', 200);
        }),
      );
      expect(requested?.queryParameters['bound'], '2');
    });

    test('the count it is given places the terminus of a longer road', () async {
      // 77 runs eighteen stops to KMB and fifteen in the bundled list, so the
      // page passes KMB's own count rather than letting the bundle's place it.
      final ({Map<int, String> codes, Map<int, String> fares}) answer =
          await KmbRouteStops.fetch(
            _route(number: '77', stops: 15),
            stopCount: 18,
            client: MockClient((http.Request request) async {
              return http.Response(
                jsonEncode(
                  _answer(<Map<String, dynamic>>[
                    _stopRow(16, 'HEUNG TSZ ROAD (ND630)'),
                    _stopRow(999, 'KWU TUNG NORTH BUS TERMINUS (ND852)'),
                  ]),
                ),
                200,
              );
            }),
          );
      expect(answer.codes, <int, String>{16: 'ND630', 17: 'ND852'});
    });

    test('a route KMB does not run is never asked for', () async {
      bool called = false;
      final ({Map<int, String> codes, Map<int, String> fares}) answer =
          await KmbRouteStops.fetch(
            _route(company: BusCompany.ctb),
            client: MockClient((http.Request request) async {
              called = true;
              return http.Response('{}', 200);
            }),
          );
      expect(called, isFalse);
      expect(answer.codes, isEmpty);
      expect(answer.fares, isEmpty);
    });

    test('a failed request leaves the page without codes', () async {
      final ({Map<int, String> codes, Map<int, String> fares}) answer =
          await KmbRouteStops.fetch(
            _route(),
            client: MockClient((http.Request request) async {
              return http.Response('nope', 500);
            }),
          );
      expect(answer.codes, isEmpty);
      expect(answer.fares, isEmpty);
    });
  });
}
