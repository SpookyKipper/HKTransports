import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/kmb/kmb_route_list.dart';
import 'package:hktransports/bus/kmb/kmb_route_list_service.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

KmbRouteRow kmbRow({
  String route = '77',
  String bound = 'O',
  String serviceType = '1',
  String origEn = 'SHEUNG SHUI',
  String origZh = '上水',
  String destEn = 'KUT TONG NORTH',
  String destZh = '古洞北',
}) {
  return KmbRouteRow(
    route: route,
    bound: bound,
    serviceType: serviceType,
    orig: Terminal(en: origEn, zh: origZh),
    dest: Terminal(en: destEn, zh: destZh),
  );
}

RouteEntry bundledEntry({
  String number = '77',
  String serviceType = '1',
  String bound = 'O',
  String origEn = 'SHEUNG SHUI',
  String destEn = 'SHEUNG SHUI (TAI PING)',
  List<BusCompany> companies = const <BusCompany>[BusCompany.kmb],
  Map<BusCompany, List<String>>? stops,
}) {
  final String key = '$number+$serviceType+$origEn+$destEn';
  return RouteEntry(
    key: key,
    slug: normalizeRouteKey(key),
    route: number,
    serviceType: serviceType,
    companies: companies,
    orig: Terminal(en: origEn, zh: '上水'),
    dest: Terminal(en: destEn, zh: destEn),
    stops:
        stops ??
        <BusCompany, List<String>>{
          BusCompany.kmb: <String>['first', 'last'],
        },
    bound: <BusCompany, String>{BusCompany.kmb: bound},
    seq: 2,
  );
}

const Map<String, String> _jsonHeaders = <String, String>{
  'content-type': 'application/json; charset=utf-8',
};

void main() {
  test('a direction is named the way KMB names it', () {
    // 77 towards 古洞北: the open list still ends it at 上水(太平).
    final List<RouteEntry> rows = kmbRouteEntries(
      query: '77',
      rows: <KmbRouteRow>[kmbRow()],
      bundled: <RouteEntry>[bundledEntry()],
    );
    expect(rows, hasLength(1));
    expect(rows.single.dest.zh, '古洞北');
    expect(rows.single.orig.en, 'SHEUNG SHUI');
    // The entry is the bundled one otherwise, so the page still opens it.
    expect(rows.single.key, bundledEntry().key);
    expect(rows.single.stops[BusCompany.kmb], <String>['first', 'last']);
  });

  test(
    'a route KMB carries and the open list does not is a row of its own',
    () {
      // 49E is in KMB's list and in no bundled list at all.
      final List<RouteEntry> rows = kmbRouteEntries(
        query: '49E',
        rows: <KmbRouteRow>[
          kmbRow(
            route: '49E',
            bound: 'O',
            origEn: 'TSING YI (CHEUNG WANG ESTATE)',
            origZh: '青衣(長宏邨)',
            destEn: 'TSEUNG KWAN O INDUSTRIAL ESTATE',
            destZh: '將軍澳工業邨',
          ),
          kmbRow(
            route: '49E',
            bound: 'O',
            serviceType: '2',
            origEn: 'TSING YI (CHEUNG WANG ESTATE)',
            origZh: '青衣(長宏邨)',
            destEn: 'TSEUNG KWAN O INDUSTRIAL ESTATE',
            destZh: '將軍澳工業邨',
          ),
          kmbRow(
            route: '49E',
            bound: 'I',
            origEn: 'TSEUNG KWAN O INDUSTRIAL ESTATE',
            origZh: '將軍澳工業邨',
            destEn: 'TSING YI (CHEUNG WANG ESTATE)',
            destZh: '青衣(長宏邨)',
          ),
        ],
        bundled: const <RouteEntry>[],
      );
      expect(rows, hasLength(3));
      expect(rows.every((RouteEntry route) => route.route == '49E'), isTrue);
      expect(
        rows.every((RouteEntry route) => route.companies.length == 1),
        isTrue,
      );
      // The road is read when the page opens, not here.
      expect(
        rows.every((RouteEntry route) => route.primaryStops.isEmpty),
        isTrue,
      );
      // One row per direction, its two trips under it.
      expect(rows.first.slug, isNot(rows.last.slug));
    },
  );

  test('a jointly operated line keeps the other operator', () {
    // 101 is Citybus' as well, and the bundled entry carries both roads.
    final List<RouteEntry> rows = kmbRouteEntries(
      query: '101',
      rows: <KmbRouteRow>[
        kmbRow(route: '101', destEn: 'KENNEDY TOWN', destZh: '堅尼地城'),
      ],
      bundled: <RouteEntry>[
        bundledEntry(
          number: '101',
          origEn: 'KWUN TONG',
          destEn: 'KENNEDY TOWN',
          companies: const <BusCompany>[BusCompany.kmb, BusCompany.ctb],
          stops: <BusCompany, List<String>>{
            BusCompany.kmb: <String>['k1', 'k2'],
            BusCompany.ctb: <String>['c1', 'c2'],
          },
        ),
      ],
    );
    expect(rows, hasLength(1));
    expect(rows.single.companies, contains(BusCompany.ctb));
    expect(rows.single.stops[BusCompany.ctb], <String>['c1', 'c2']);
  });

  test('only the numbers the search reads are rows', () {
    final List<RouteEntry> rows = kmbRouteEntries(
      query: '49',
      rows: <KmbRouteRow>[
        kmbRow(route: '49'),
        kmbRow(route: '49E'),
        kmbRow(route: '59'),
      ],
      bundled: const <RouteEntry>[],
    );
    expect(rows.map((RouteEntry route) => route.route), <String>['49', '49E']);
  });

  group('KMB route list service', () {
    test('reads its rows, its stop sequence and a stop it names', () async {
      final MockClient mock = MockClient((http.Request request) async {
        final String path = request.url.path;
        if (path.endsWith('/route/')) {
          return http.Response(
            jsonEncode(<String, Object>{
              'data': <Object>[
                <String, Object>{
                  'route': '49E',
                  'bound': 'O',
                  'service_type': '1',
                  'orig_en': 'TSING YI (CHEUNG WANG ESTATE)',
                  'orig_tc': '青衣(長宏邨)',
                  'orig_sc': '青衣(长宏邨)',
                  'dest_en': 'TSEUNG KWAN O INDUSTRIAL ESTATE',
                  'dest_tc': '將軍澳工業邨',
                  'dest_sc': '将军澳工业邨',
                },
              ],
            }),
            200,
            headers: _jsonHeaders,
          );
        }
        if (path.contains('/route-stop/')) {
          return http.Response(
            jsonEncode(<String, Object>{
              'data': <Object>[
                <String, Object>{'seq': '2', 'stop': 'SECOND'},
                <String, Object>{'seq': '1', 'stop': 'FIRST'},
              ],
            }),
            200,
            headers: _jsonHeaders,
          );
        }
        return http.Response(
          jsonEncode(<String, Object>{
            'data': <String, Object>{
              'stop': 'FIRST',
              'name_en': 'CHEUNG WANG BUS TERMINUS',
              'name_tc': '長宏巴士總站',
              'lat': '22.357376',
              'long': '114.096235',
            },
          }),
          200,
          headers: _jsonHeaders,
        );
      });
      final KmbRouteListService service = KmbRouteListService(client: mock);
      final List<KmbRouteRow>? rows = await service.rows();
      expect(rows, hasLength(1));
      expect(rows!.single.route, '49E');
      expect(rows.single.dest.zh, '將軍澳工業邨');

      final RouteEntry route = RouteEntry(
        key: rows.single.key,
        slug: rows.single.slug,
        route: '49E',
        serviceType: '1',
        companies: const <BusCompany>[BusCompany.kmb],
        orig: rows.single.orig,
        dest: rows.single.dest,
        stops: const <BusCompany, List<String>>{},
        bound: <BusCompany, String>{BusCompany.kmb: 'O'},
        seq: 0,
      );
      // The endpoint names the direction in words, and the answer is in
      // sequence order whatever order it arrived in.
      expect(await service.stopIds(route), <String>['FIRST', 'SECOND']);

      final StopEntry? stop = await service.stop('FIRST');
      expect(stop?.nameZh, '長宏巴士總站');
      expect(stop?.lat, closeTo(22.357376, 0.000001));
      expect(stop?.id, 'FIRST');
    });

    test('an answer it cannot read is no answer', () async {
      final KmbRouteListService service = KmbRouteListService(
        client: MockClient((http.Request request) async {
          return http.Response('not json', 500);
        }),
      );
      expect(await service.rows(), isNull);
      expect(await service.stop('FIRST'), isNull);
    });
  });
}
