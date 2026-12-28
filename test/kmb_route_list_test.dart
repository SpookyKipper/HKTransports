import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/kmb/kmb_route_list.dart';
import 'package:hktransports/bus/model/bus_models.dart';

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

  test('the list keeps a trip KMB names nothing for', () {
    // 690 towards 中環: KMB's file answers with its `02` trip alone — the row
    // carrying `特別班經禮頓道` — and leaves the `01` trip bare, so the `01`
    // entry is the only thing that names the departure running all day. It stays
    // beside KMB's row instead of being stood aside by it.
    final RouteEntry plain = bundledEntry(
      number: '690',
      origEn: 'HONG SING GARDEN',
      destEn: 'CENTRAL (EXCHANGE SQUARE)',
      companies: const <BusCompany>[BusCompany.kmb, BusCompany.ctb],
    );
    final RouteEntry special = bundledEntry(
      number: '690',
      serviceType: '2',
      origEn: 'HONG SING GARDEN',
      destEn: 'CENTRAL (EXCHANGE SQUARE)',
      companies: const <BusCompany>[BusCompany.kmb, BusCompany.ctb],
    );
    final List<KmbRouteRow> rows = <KmbRouteRow>[
      kmbRow(
        route: '690',
        serviceType: '2',
        origEn: 'HONG SING GARDEN',
        destEn: 'CENTRAL (EXCHANGE SQUARE)',
      ),
    ];
    expect(
      kmbUnansweredBundled(
        bundled: <RouteEntry>[plain, special],
        rows: rows,
      ).map((RouteEntry route) => route.key),
      <String>[plain.key],
    );
    // A trip KMB does answer for is named by KMB, so the list's entry is not
    // drawn beside it under another name.
    expect(
      kmbUnansweredBundled(
        bundled: <RouteEntry>[plain],
        rows: <KmbRouteRow>[
          kmbRow(
            route: '690',
            origEn: 'HONG SING GARDEN',
            destEn: 'CENTRAL (EXCHANGE SQUARE)',
          ),
        ],
      ),
      isEmpty,
    );
    // The direction is the one KMB numbers: 690's outbound row says nothing about
    // the way back, which stays the list's own entry.
    expect(
      kmbUnansweredBundled(
        bundled: <RouteEntry>[
          bundledEntry(
            number: '690',
            bound: 'I',
            origEn: 'CENTRAL (EXCHANGE SQUARE)',
            destEn: 'HONG SING GARDEN',
          ),
        ],
        rows: rows,
      ),
      hasLength(1),
    );
  });
}
