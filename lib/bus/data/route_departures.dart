import 'package:hktransports/bus/model/bus_models.dart';
import 'package:hktransports/bus/nlb/nlb_route_merge.dart';

/// The departures the route list shows as one row.
///
/// A number can be served more than once in one direction: Citybus publishes a
/// special departure as an entry of its own, same number and same bound, so 14
/// towards 西灣河(嘉亨灣) is listed once from 西灣河(嘉亨灣) and again from 赤柱炮台,
/// 黃麻角道. Citybus' own route list keeps them under the one number, and the
/// reader wants a row per number and bound with the departures under it rather
/// than one row per departure.
class RouteDepartures {
  const RouteDepartures({
    required this.routes,
    this.merged = false,
    this.partialStopIds = const <String>{},
    this.variants = const <RouteEntry>[],
    this.destination,
  });

  /// The entries of one number and bound, the plain departure first.
  final List<RouteEntry> routes;

  /// Whether [routes] is the line's every variant merged into the one entry the
  /// page shows, rather than the departures the reader can pick between.
  final bool merged;

  /// The stops of a [merged] line that only some of its variants call at.
  final Set<String> partialStopIds;

  /// The departures a [merged] line was folded from, each with the road it takes,
  /// so the map can draw them over one another.
  final List<RouteEntry> variants;

  /// The name the operator itself gives this direction, where it gives one.
  ///
  /// Citybus names the direction rather than the stop it ends at: 14's outbound
  /// rows all read 赤柱炮台 (閘口)／馬坑, though they end at 赤柱廣場, 赤柱炮台
  /// and 赤柱監獄. The page leads with that name and each departure keeps its own.
  final Terminal? destination;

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
    for (final List<RouteEntry> group in grouped.values) departuresFor(group),
  ];
}

/// [group] as the row the list shows.
///
/// NLB's variants are one line and the row is the merged one; every other
/// operator's are departures the reader picks between, the plain one first.
RouteDepartures departuresFor(Iterable<RouteEntry> group) {
  final List<RouteEntry> routes = plainDepartureFirst(group);
  final ({RouteEntry route, Set<String> partialStopIds})? merged =
      mergeNlbVariants(routes);
  if (merged == null) return RouteDepartures(routes: routes);
  return RouteDepartures(
    routes: <RouteEntry>[merged.route],
    merged: true,
    partialStopIds: merged.partialStopIds,
    variants: routes,
  );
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
