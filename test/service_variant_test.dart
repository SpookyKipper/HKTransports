import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/model/bus_models.dart';

RouteEntry route({
  required String serviceType,
  required String bound,
  required List<String> stops,
  String origEn = 'TSEUNG KWAN O (CHOI MING)',
  String destEn = 'TSUEN WAN WEST STATION',
  BusCompany company = BusCompany.kmb,
}) {
  final String key = '${company.id}-290A-$serviceType-$bound';
  return RouteEntry(
    key: key,
    slug: key.toLowerCase(),
    route: '290A',
    serviceType: serviceType,
    companies: <BusCompany>[company],
    orig: Terminal(en: origEn, zh: origEn),
    dest: Terminal(en: destEn, zh: destEn),
    stops: <BusCompany, List<String>>{company: stops},
    bound: <BusCompany, String>{company: bound},
    seq: 0,
  );
}

BusDatabase database(List<RouteEntry> routes) {
  return BusDatabase(
    routesByKey: <String, RouteEntry>{
      for (final RouteEntry entry in routes) entry.key: entry,
    },
    routesBySlug: <String, RouteEntry>{
      for (final RouteEntry entry in routes) entry.slug: entry,
    },
    routesByNumber: <String, List<RouteEntry>>{'290A': routes},
    stops: const <String, StopEntry>{},
    stopMap: const <String, List<StopRef>>{},
    holidays: const <String>[],
    serviceDayMap: const <String, List<bool>>{},
  );
}

void main() {
  group('a line runs a special trip', () {
    test('when a variant shares the last stop', () {
      // KMB 290A: 彩明 to 荃灣西站, with a 特別班 from 上秀茂坪 to the same place.
      final RouteEntry regular = route(
        serviceType: '1',
        bound: 'O',
        stops: <String>['choi-ming', 'sau-mau-ping', 'tsuen-wan-west'],
      );
      final RouteEntry special = route(
        serviceType: '2',
        bound: 'O',
        stops: <String>['sheung-sau-mau-ping', 'tsuen-wan-west'],
        origEn: 'SAU MAU PING (UPPER)',
      );
      final BusDatabase db = database(<RouteEntry>[regular, special]);
      expect(db.hasServiceVariant(regular), isTrue);
      expect(db.hasServiceVariant(special), isTrue);
    });

    test('when a variant shares the first stop', () {
      final RouteEntry regular = route(
        serviceType: '1',
        bound: 'O',
        stops: <String>['choi-ming', 'sau-mau-ping', 'tsuen-wan-west'],
      );
      final RouteEntry shortWork = route(
        serviceType: '2',
        bound: 'O',
        stops: <String>['choi-ming', 'kwun-tong'],
        destEn: 'KWUN TONG',
      );
      final BusDatabase db = database(<RouteEntry>[regular, shortWork]);
      expect(db.hasServiceVariant(regular), isTrue);
    });

    test('through a terminal whose stop id differs', () {
      final RouteEntry regular = route(
        serviceType: '1',
        bound: 'O',
        stops: <String>['choi-ming', 'tsuen-wan-west'],
      );
      final RouteEntry special = route(
        serviceType: '2',
        bound: 'O',
        stops: <String>['sheung-sau-mau-ping', 'tsuen-wan-west-b'],
        origEn: 'SAU MAU PING (UPPER)',
      );
      final BusDatabase db = database(<RouteEntry>[regular, special]);
      expect(db.hasServiceVariant(regular), isTrue);
    });

    test('not when the other direction is the only variant', () {
      // The 290A inbound has no special trip, so its rows have nothing to say.
      final RouteEntry outbound = route(
        serviceType: '1',
        bound: 'O',
        stops: <String>['choi-ming', 'tsuen-wan-west'],
      );
      final RouteEntry inbound = route(
        serviceType: '1',
        bound: 'I',
        stops: <String>['tsuen-wan-west', 'choi-ming'],
        origEn: 'TSUEN WAN WEST STATION',
        destEn: 'TSEUNG KWAN O (CHOI MING)',
      );
      final RouteEntry specialOutbound = route(
        serviceType: '2',
        bound: 'O',
        stops: <String>['sheung-sau-mau-ping', 'tsuen-wan-west'],
        origEn: 'SAU MAU PING (UPPER)',
      );
      final BusDatabase db = database(<RouteEntry>[
        outbound,
        inbound,
        specialOutbound,
      ]);
      expect(db.hasServiceVariant(outbound), isTrue);
      expect(db.hasServiceVariant(inbound), isFalse);
    });

    test('not when the only other entry is another line', () {
      final RouteEntry regular = route(
        serviceType: '1',
        bound: 'O',
        stops: <String>['choi-ming', 'tsuen-wan-west'],
      );
      final BusDatabase db = database(<RouteEntry>[regular]);
      expect(db.hasServiceVariant(regular), isFalse);
    });
  });
}
