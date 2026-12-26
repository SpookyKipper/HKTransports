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
  List<String> stops = const <String>['first', 'last'],
  List<String>? fares,
}) {
  final String key = '${company.id}-$number-$serviceType-$bound';
  return RouteEntry(
    key: key,
    slug: key.toLowerCase(),
    route: number,
    serviceType: serviceType,
    companies: <BusCompany>[company],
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
        bound: 'I',
        origEn: 'SHAU KEI WAN',
        destEn: 'WEST POINT',
      ),
    ]);
    expect(groups, hasLength(2));
    expect(groups.every((RouteDepartures group) => !group.hasVariants), isTrue);
  });

  test('one direction under two bound codes is still one row', () {
    // The bundled data gives the same direction more than one code, so the
    // destination is what gathers the departures of a row.
    final List<RouteDepartures> groups = groupRouteDepartures(<RouteEntry>[
      departure(serviceType: '1', bound: 'I'),
      departure(serviceType: '2', bound: 'O', origEn: 'STANLEY FORT'),
    ]);
    expect(groups, hasLength(1));
    expect(groups.single.hasVariants, isTrue);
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
