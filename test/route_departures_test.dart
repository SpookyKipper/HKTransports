import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/data/route_departures.dart';
import 'package:hktransports/bus/model/bus_models.dart';

RouteEntry departure({
  required String serviceType,
  required String bound,
  String origEn = 'WEST POINT',
  String destEn = 'SHAU KEI WAN',
  String number = '14',
  BusCompany company = BusCompany.ctb,
  List<BusCompany>? companies,
  List<String> stops = const <String>['first', 'last'],
  List<String>? fares,
}) {
  final String key =
      '${company.id}-$number-$serviceType-$bound-$origEn-$destEn';
  return RouteEntry(
    key: key,
    slug: key.toLowerCase(),
    route: number,
    serviceType: serviceType,
    companies: companies ?? <BusCompany>[company],
    orig: Terminal(en: origEn, zh: origEn),
    dest: Terminal(en: destEn, zh: destEn),
    stops: <BusCompany, List<String>>{company: stops},
    bound: <BusCompany, String>{company: bound},
    seq: stops.length,
    fares: fares,
  );
}

void main() {
  test('a number served twice in one direction is one row', () {
    // Citybus 14 towards 西灣河(嘉亨灣) is published as two entries: the plain
    // departure and one that starts at 赤柱炮台, 黃麻角道.
    final RouteEntry plain = departure(serviceType: '1', bound: 'I');
    final RouteEntry special = departure(
      serviceType: '2',
      bound: 'I',
      origEn: 'STANLEY FORT, WONG MA KOK ROAD',
    );
    final List<RouteDepartures> groups = groupRouteDepartures(<RouteEntry>[
      special,
      plain,
    ]);
    expect(groups, hasLength(1));
    expect(groups.single.hasVariants, isTrue);
    // The plain departure leads, whatever order the list arrived in.
    expect(groups.single.primary.key, plain.key);
    expect(groups.single.routes.map((RouteEntry route) => route.key), <String>[
      plain.key,
      special.key,
    ]);
  });

  test('the other direction is a row of its own', () {
    final List<RouteDepartures> groups = groupRouteDepartures(<RouteEntry>[
      departure(serviceType: '1', bound: 'I'),
      departure(
        serviceType: '1',
        bound: 'O',
        origEn: 'SHAU KEI WAN',
        destEn: 'WEST POINT',
        stops: <String>['last', 'first'],
      ),
    ]);
    expect(groups, hasLength(2));
    expect(groups.every((RouteDepartures group) => !group.hasVariants), isTrue);
  });

  test('the round trip of a direction is that direction', () {
    // 796P towards 尖沙咀東 comes as an `O` entry and, under Citybus' round-trip
    // code `OI`, as the same run with the terminus repeated at the end.
    final List<RouteDepartures> groups = groupRouteDepartures(<RouteEntry>[
      departure(serviceType: '1', bound: 'O'),
      departure(
        serviceType: '2',
        bound: 'OI',
        stops: <String>['first', 'last', 'last'],
      ),
    ]);
    expect(groups, hasLength(1));
    expect(groups.single.hasVariants, isTrue);
  });

  test('a short working is a departure of the direction it works', () {
    // 101 towards 堅尼地城 is 35 stops. The 卑路乍街 run is the first 33 of them,
    // 九巴's alone, and the 木廠街 one begins later on the same road: both are
    // departures of that direction rather than lines of their own.
    final List<String> road = <String>[
      for (int index = 1; index <= 35; index++) 'stop$index',
    ];
    final List<RouteDepartures> groups = groupRouteDepartures(<RouteEntry>[
      departure(
        serviceType: '1',
        number: '101',
        bound: 'O',
        origEn: 'KWUN TONG',
        destEn: 'KENNEDY TOWN',
        companies: <BusCompany>[BusCompany.kmb, BusCompany.ctb],
        company: BusCompany.kmb,
        stops: road,
      ),
      departure(
        serviceType: '3',
        number: '101',
        bound: 'O',
        origEn: 'KWUN TONG',
        destEn: 'BELCHER STREET',
        company: BusCompany.kmb,
        stops: road.sublist(0, 33),
      ),
      departure(
        serviceType: '9',
        number: '101',
        bound: 'O',
        origEn: 'MOK CHEONG STREET',
        destEn: 'KENNEDY TOWN',
        companies: <BusCompany>[BusCompany.kmb, BusCompany.ctb],
        company: BusCompany.kmb,
        stops: road.sublist(10),
      ),
    ]);
    expect(groups, hasLength(1));
    expect(groups.single.routes, hasLength(3));
    // The whole run leads the row, and the short workings follow it.
    expect(groups.single.primary.serviceType, '1');
    expect(groups.single.primary.dest.en, 'KENNEDY TOWN');
    expect(
      groups.single.routes.map((RouteEntry route) => route.serviceType),
      <String>['1', '3', '9'],
    );
  });

  test('numbers unrelated minibus routes share stay rows of their own', () {
    // 88M is 葵芳站 to 青衣南 and also 香港聯合船塢: same number, same code, no
    // stop and no destination between them.
    final List<RouteDepartures> groups = groupRouteDepartures(<RouteEntry>[
      departure(
        serviceType: '1',
        number: '88M',
        bound: 'O',
        company: BusCompany.gmb,
        origEn: 'KWAI FONG STATION',
        destEn: 'TSING YI SOUTH',
        stops: <String>['a1', 'a2', 'a3'],
      ),
      departure(
        serviceType: '1',
        number: '88M',
        bound: 'O',
        company: BusCompany.gmb,
        origEn: 'TSING YI SOUTH',
        destEn: 'UNITED DOCKYARD',
        stops: <String>['b1', 'b2', 'b3'],
      ),
    ]);
    expect(groups, hasLength(2));
  });

  test('another number is another row', () {
    final List<RouteDepartures> groups = groupRouteDepartures(<RouteEntry>[
      departure(serviceType: '1', bound: 'I'),
      departure(serviceType: '1', bound: 'I', number: '14X'),
    ]);
    expect(groups, hasLength(2));
  });

  test('NLB variants are one merged line, not departures to pick', () {
    // 1 towards 大澳 is published six times, once per set of stops it skips: the
    // plain trip calls at pier, market, bay, city; the others run straight past
    // 梅窩熟食市場 and 銀灣邨.
    final List<RouteDepartures> groups = groupRouteDepartures(<RouteEntry>[
      departure(
        serviceType: '1',
        bound: 'O',
        number: '1',
        company: BusCompany.nlb,
        origEn: 'MUI WO FERRY PIER',
        destEn: 'TAI O',
        stops: <String>['pier', 'market', 'bay', 'city', 'tai o'],
        fares: <String>['12.7', '12.7', '12.7', '12.7'],
      ),
      departure(
        serviceType: '2',
        bound: 'O',
        number: '1',
        company: BusCompany.nlb,
        origEn: 'MUI WO FERRY PIER',
        destEn: 'TAI O',
        stops: <String>['shui hau', 'pier', 'bay', 'tai o'],
        fares: <String>['6.7', '12.7', '9.1'],
      ),
    ]);
    expect(groups, hasLength(1));
    final RouteDepartures line = groups.single;
    expect(line.hasVariants, isFalse);
    expect(line.merged, isTrue);
    // The whole road, in the plain trip's order, with the stop only the second
    // trip calls at ahead of it.
    expect(line.primary.stops[BusCompany.nlb], <String>[
      'shui hau',
      'pier',
      'market',
      'bay',
      'city',
      'tai o',
    ]);
    // Only the stops every trip calls at are the line's own.
    expect(line.partialStopIds, <String>{'shui hau', 'market', 'city'});
    // A stop takes the fare of the departure that calls at it: $6.7 from 水口,
    // and the plain trip's $12.7 from the pier.
    expect(line.primary.fareAt(0, holiday: false), '6.7');
    expect(line.primary.fareAt(1, holiday: false), '12.7');
    expect(line.primary.fareAt(4, holiday: false), '12.7');
  });

  test('an NLB direction carrying two bound codes is still one row', () {
    // 1 towards 梅窩碼頭 is `O` on the plain trip and `I` on the four that skip
    // stops, which used to list the same number and destination twice.
    final List<RouteDepartures> groups = groupRouteDepartures(<RouteEntry>[
      departure(
        serviceType: '1',
        bound: 'O',
        number: '1',
        company: BusCompany.nlb,
        origEn: 'TAI O',
        destEn: 'MUI WO FERRY PIER',
        stops: <String>['tai o', 'bay', 'pier'],
      ),
      departure(
        serviceType: '2',
        bound: 'I',
        number: '1',
        company: BusCompany.nlb,
        origEn: 'TAI O',
        destEn: 'MUI WO FERRY PIER',
        stops: <String>['tai o', 'pier'],
      ),
    ]);
    expect(groups, hasLength(1));
    expect(groups.single.merged, isTrue);
    expect(groups.single.primary.stops[BusCompany.nlb], <String>[
      'tai o',
      'bay',
      'pier',
    ]);
  });

  test('an NLB way back is a row of its own', () {
    // Dropping the bound code for NLB must not fold the two ways together: the
    // way back ends where the other set off.
    final List<RouteDepartures> groups = groupRouteDepartures(<RouteEntry>[
      departure(
        serviceType: '1',
        bound: 'O',
        number: '1',
        company: BusCompany.nlb,
        origEn: 'MUI WO FERRY PIER',
        destEn: 'TAI O',
        stops: <String>['pier', 'bay', 'tai o'],
      ),
      departure(
        serviceType: '2',
        bound: 'I',
        number: '1',
        company: BusCompany.nlb,
        origEn: 'TAI O',
        destEn: 'MUI WO FERRY PIER',
        stops: <String>['tai o', 'bay', 'pier'],
      ),
    ]);
    expect(groups, hasLength(2));
  });

  test('a departure ending past the plain trip is a row of that direction', () {
    // B1 towards 天慈 is 落馬洲站 ‧ 福田口岸 to 天慈總站. Its 特別班 ends at
    // 山水樓, the first eleven stops the same, so the stop that ends it is not on
    // the plain trip's list at all and the two used to list as `往 天慈` and
    // `往 媽橫路(山水樓)`.
    final List<String> road = <String>[
      'lok ma chau',
      'ha wan village',
      'chau tau village',
      'san tin interchange',
      'yuen long yau sun street',
      'yuen long tai tong road',
      'yuen long police station',
      'shui pin village',
      'yuen long park',
      'tsui sing lau',
      'tin shui wai police station',
      'tin tsz bus terminus',
    ];
    final List<RouteDepartures> groups = groupRouteDepartures(<RouteEntry>[
      departure(
        serviceType: '1',
        number: 'B1',
        bound: 'I',
        company: BusCompany.kmb,
        origEn: 'LOK MA CHAU STATION',
        destEn: 'TIN TSZ',
        stops: road,
      ),
      departure(
        serviceType: '2',
        number: 'B1',
        bound: 'I',
        company: BusCompany.kmb,
        origEn: 'LOK MA CHAU STATION',
        destEn: 'MA WANG ROAD (SAN SHUI HOUSE)',
        stops: <String>[...road.sublist(0, 10), 'san shui house'],
      ),
    ]);
    expect(groups, hasLength(1));
    expect(groups.single.hasVariants, isTrue);
    expect(groups.single.primary.serviceType, '1');
    expect(
      groups.single.routes.map((RouteEntry route) => route.serviceType),
      <String>['1', '2'],
    );
  });

  test('a departure setting off early is a row of that direction', () {
    // 1M towards 黃泥涌峽 leaves 金鐘 (港鐵 D 出口), calls at 會展站 three stops
    // later and from there drives the circuit's own road, which used to leave the
    // circuit — 會展站 to 會展站 — a row of its own beside it.
    final List<String> circuit = <String>[
      'exhibition centre',
      'thomson road',
      'hennessy road',
      'wan chai road',
      'morrison hill road',
      'wong nai chung road',
      'happy valley (lower)',
      'shing woo road',
      'blue pool road',
      'tai hang road',
      'wong nai chung gap road',
      'tai tam reservoir road',
      'wong nai chung gap road back',
      'blue pool road back',
      'shan kwong road',
      'happy valley racecourse',
      'morrison hill road back',
      'wan chai road back',
      'exhibition centre',
    ];
    final List<RouteDepartures> groups = groupRouteDepartures(<RouteEntry>[
      departure(
        serviceType: '1',
        number: '1M',
        bound: 'O',
        origEn: 'ADMIRALTY (TAMAR STREET)',
        destEn: 'HAPPY VALLEY / WONG NAI CHUNG GAP',
        stops: <String>[
          'admiralty',
          'arsenal street',
          'o\'brien road',
          ...circuit.sublist(0, 12),
        ],
      ),
      departure(
        serviceType: '1',
        number: '1M',
        bound: 'OI',
        origEn: 'EXHIBITION CENTRE STATION',
        destEn: 'EXHIBITION CENTRE STATION',
        stops: circuit,
      ),
      departure(
        serviceType: '1',
        number: '1M',
        bound: 'I',
        origEn: 'HAPPY VALLEY / WONG NAI CHUNG GAP',
        destEn: 'EXHIBITION CENTRE STATION',
        stops: circuit.reversed.toList(),
      ),
    ]);
    expect(groups, hasLength(2));
    final RouteDepartures outbound = groups.firstWhere(
      (RouteDepartures group) => group.primary.boundFor(BusCompany.ctb) != 'I',
    );
    expect(outbound.hasVariants, isTrue);
    expect(outbound.routes, hasLength(2));
    // The plain departure leads; the circuit that comes back to where it set off
    // does not name the row.
    expect(outbound.primary.dest.en, 'HAPPY VALLEY / WONG NAI CHUNG GAP');
    expect(
      groups
          .where((RouteDepartures group) => group.routes.length == 1)
          .single
          .primary
          .boundFor(BusCompany.ctb),
      'I',
    );
  });

  test('the way back is not a departure of the way out', () {
    // Two entries numbering one direction, one of them the road driven backwards
    // — 84M lists 富安花園 to 樂富 and 樂富 to 富安花園 under the one `O` code.
    final List<RouteDepartures> groups = groupRouteDepartures(<RouteEntry>[
      departure(
        serviceType: '1',
        number: '84M',
        bound: 'O',
        company: BusCompany.kmb,
        origEn: 'CHEVALIER GARDEN',
        destEn: 'LOK FU',
        stops: <String>['a', 'b', 'c', 'd', 'e', 'f', 'g'],
      ),
      departure(
        serviceType: '3',
        number: '84M',
        bound: 'O',
        company: BusCompany.kmb,
        origEn: 'LOK FU',
        destEn: 'CHEVALIER GARDEN',
        stops: <String>['g', 'f', 'e', 'd', 'c', 'b', 'a'],
      ),
    ]);
    expect(groups, hasLength(2));
    expect(groups.every((RouteDepartures group) => !group.hasVariants), isTrue);
  });

  test('another operator keeps its variants as departures', () {
    // The same shape under Citybus is a choice: 14 towards 西灣河(嘉亨灣).
    final List<RouteDepartures> groups = groupRouteDepartures(<RouteEntry>[
      departure(serviceType: '1', bound: 'I'),
      departure(serviceType: '2', bound: 'I', origEn: 'STANLEY FORT'),
    ]);
    expect(groups.single.hasVariants, isTrue);
    expect(groups.single.merged, isFalse);
    expect(groups.single.partialStopIds, isEmpty);
  });

  test('Citybus rows are one row per number and bound', () {
    // 20A's own rows: towards 啟德郵輪碼頭 a plain one and `特別班次，經沐安街`,
    // named after their own 經:旺角 headboards and driving stops the other does
    // not, so the names and the roads split the direction in two.
    final List<RouteDepartures> groups = groupCitybusDepartures(<RouteEntry>[
      departure(
        serviceType: '1',
        number: '20A',
        bound: 'I',
        origEn: 'WEST KOWLOON STATION (VIA MONG KOK)',
        destEn: 'KAI TAK CRUISE TERMINAL (VIA MONG KOK)',
        stops: <String>['a', 'b', 'c'],
      ),
      departure(
        serviceType: '2',
        number: '20A',
        bound: 'I',
        origEn: 'WEST KOWLOON STATION (VIA MONG KOK)',
        destEn: 'KAI TAK CRUISE TERMINAL (VIA MONG KOK)',
        stops: <String>['a', 'muk on', 'b', 'c'],
      ),
      departure(
        serviceType: '1',
        number: '20A',
        bound: 'O',
        origEn: 'KAI TAK CRUISE TERMINAL (VIA MONG KOK)',
        destEn: 'WEST KOWLOON STATION (VIA MONG KOK)',
        stops: <String>['c', 'b', 'a'],
      ),
      departure(
        serviceType: '2',
        number: '20A',
        bound: 'O',
        origEn: 'KAI TAK CRUISE TERMINAL (VIA MONG KOK)',
        destEn: 'WEST KOWLOON STATION (VIA MONG KOK)',
        stops: <String>['c', 'muk on', 'b', 'a'],
      ),
    ]);
    expect(groups, hasLength(2));
    expect(groups.map((RouteDepartures group) => group.routes.length), <int>[
      2,
      2,
    ]);
    // The plain departure of each direction leads it.
    expect(
      groups.every((RouteDepartures group) => !group.primary.isSpecial),
      isTrue,
    );
  });

  test('a Citybus row with no direction stays a row of its own', () {
    final List<RouteDepartures> groups = groupCitybusDepartures(<RouteEntry>[
      departure(serviceType: '1', number: '20A', bound: ''),
      departure(serviceType: '1', number: '20A', bound: ''),
    ]);
    expect(groups, hasLength(2));
  });

  test('the trip KMB names nothing for keeps the plain row', () {
    // 690 towards 中環: KMB's file describes its `02` trip alone, so the list's
    // `01` entry stands beside it — one row, the departure that runs all day
    // first and the 特別班經禮頓道 one under it.
    const Terminal orig = Terminal(en: 'HONG SING GARDEN', zh: '康盛花園');
    const Terminal dest = Terminal(
      en: 'CENTRAL (EXCHANGE SQUARE)',
      zh: '中環(交易廣場)',
    );
    RouteEntry entry(String serviceType) {
      return RouteEntry(
        key: '690+$serviceType+HONG SING GARDEN+CENTRAL (EXCHANGE SQUARE)',
        slug: '690-$serviceType-hong-sing-garden-central',
        route: '690',
        serviceType: serviceType,
        companies: const <BusCompany>[BusCompany.kmb, BusCompany.ctb],
        orig: orig,
        dest: dest,
        stops: <BusCompany, List<String>>{
          BusCompany.kmb: <String>['k1', 'k2'],
          BusCompany.ctb: <String>['c1', 'c2'],
        },
        bound: const <BusCompany, String>{
          BusCompany.kmb: 'O',
          BusCompany.ctb: 'I',
        },
        seq: 2,
      );
    }

    final List<RouteDepartures> groups = groupRouteDepartures(<RouteEntry>[
      entry('2'),
      entry('1'),
    ]);
    expect(groups, hasLength(1));
    expect(groups.single.routes, hasLength(2));
    expect(groups.single.primary.serviceType, '1');
  });
}
