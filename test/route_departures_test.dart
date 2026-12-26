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
    stops: <BusCompany, List<String>>{
      company: <String>['first', 'last'],
    },
    bound: <BusCompany, String>{company: bound},
    seq: 0,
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
}
