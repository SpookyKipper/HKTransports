import 'package:hktransports/bus/model/bus_models.dart';

/// The departures the route list shows as one row.
///
/// A number can be served more than once in one direction: Citybus publishes a
/// special departure as an entry of its own, same number and same bound, so 14
/// towards 西灣河(嘉亨灣) is listed once from 西灣河(嘉亨灣) and again from 赤柱炮台,
/// 黃麻角道. Citybus' own route list keeps them under the one number, and the
/// reader wants a row per number and bound with the departures under it rather
/// than one row per departure.
class RouteDepartures {
  const RouteDepartures({required this.routes});

  /// The entries of one number and bound, the plain departure first.
  final List<RouteEntry> routes;

  /// The departure the row shows when it is closed.
  RouteEntry get primary => routes.first;

  /// Whether the number is served more than once in this direction.
  bool get hasVariants => routes.length > 1;
}

/// The key that makes two entries one row: the number and where it is going.
///
/// The destination is what the reader reads a direction by, and the bundled data
/// splits one direction over several entries — Citybus 14 towards 西灣河(嘉亨灣)
/// is three of them, each starting somewhere else. The bound code cannot tell
/// them apart the same way: those three do not carry one code between them.
String routeDepartureKey(RouteEntry route) {
  return <String>[
    route.route.trim().toUpperCase(),
    route.dest.en.trim().toUpperCase(),
    route.dest.zh.trim(),
  ].join('|');
}

/// [routes] gathered into the rows the list shows, in the order their first
/// departure came.
List<RouteDepartures> groupRouteDepartures(Iterable<RouteEntry> routes) {
  final Map<String, List<RouteEntry>> grouped = <String, List<RouteEntry>>{};
  for (final RouteEntry route in routes) {
    grouped
        .putIfAbsent(routeDepartureKey(route), () => <RouteEntry>[])
        .add(route);
  }
  return <RouteDepartures>[
    for (final List<RouteEntry> group in grouped.values)
      RouteDepartures(routes: plainDepartureFirst(group)),
  ];
}

/// The plain departure first, so a closed row leads with the line's normal trip.
List<RouteEntry> plainDepartureFirst(Iterable<RouteEntry> routes) {
  return <RouteEntry>[...routes]..sort((RouteEntry a, RouteEntry b) {
    if (a.isSpecial != b.isSpecial) return a.isSpecial ? 1 : -1;
    final int serviceA = int.tryParse(a.serviceType) ?? 99;
    final int serviceB = int.tryParse(b.serviceType) ?? 99;
    return serviceA.compareTo(serviceB);
  });
}
