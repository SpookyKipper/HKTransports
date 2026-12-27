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
}
