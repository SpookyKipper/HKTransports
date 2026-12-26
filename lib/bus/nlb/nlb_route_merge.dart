import 'package:hktransports/bus/model/bus_models.dart';

/// NLB's entries for one number and destination as the one ride they are.
///
/// NLB runs a number over its whole road, and the bundled list holds it once per
/// set of stops it skips: 1 towards 大澳 is 56 stops for the plain trip, 49 for
/// the one that runs straight through 梅窩熟食市場 … 銀景中心, and 53 for another.
/// The reader wants the line, not six departures of it, so the page shows the
/// whole road the number covers and marks the stops only some trips call at.
///
/// Returns null for a single entry, and for anything that is not NLB: Citybus
/// and KMB publish a special trip as a departure of its own, and there it is a
/// departure the reader can pick.
({RouteEntry route, Set<String> partialStopIds})? mergeNlbVariants(
  List<RouteEntry> routes,
) {
  if (routes.length < 2) return null;
  final RouteEntry primary = routes.first;
  if (!primary.companies.contains(BusCompany.nlb)) return null;
  final BusCompany? company = primary.primaryCompany;
  if (company == null) return null;
  final List<List<String>> variants = <List<String>>[
    for (final RouteEntry route in routes)
      if (route.stops[company] != null && route.stops[company]!.isNotEmpty)
        route.stops[company]!,
  ];
  if (variants.length < 2) return null;

  List<String> merged = variants.first;
  for (int index = 1; index < variants.length; index++) {
    merged = _mergeStops(merged, variants[index]);
  }

  // A stop every trip calls at is the line's own; one that any trip skips is
  // only some departures'.
  final Set<String> partialStopIds = <String>{
    for (final String stopId in merged)
      if (variants.any((List<String> stops) => !stops.contains(stopId))) stopId,
  };

  return (
    route: RouteEntry(
      key: primary.key,
      slug: primary.slug,
      route: primary.route,
      serviceType: primary.serviceType,
      companies: primary.companies,
      orig: primary.orig,
      dest: primary.dest,
      stops: <BusCompany, List<String>>{...primary.stops, company: merged},
      bound: primary.bound,
      seq: merged.length,
      fares: _mergedFares(routes, variants, merged, holiday: false),
      faresHoliday: _mergedFares(routes, variants, merged, holiday: true),
      freq: primary.freq,
      jt: primary.jt,
      journeyTimes: primary.journeyTimes,
      gtfsId: primary.gtfsId,
      nlbId: primary.nlbId,
    ),
    partialStopIds: partialStopIds,
  );
}

/// [first] and [second] as one list holding both, each in its own order.
///
/// The two are the same road, so one is a subsequence of the other wherever the
/// other calls at more stops. Where they part — 4 towards 梅窩 runs from 塘福,
/// and its 水口開 departure calls at the stops before it — the common stops hold
/// the two together and the rest stands where its own list puts it.
List<String> _mergeStops(List<String> first, List<String> second) {
  final int firstLength = first.length;
  final int secondLength = second.length;
  // longest[i][j] is the longest run of stops the two lists still share from
  // first[i] and second[j] on, which says whether a stop can be taken now.
  final List<List<int>> longest = List<List<int>>.generate(
    firstLength + 1,
    (int index) => List<int>.filled(secondLength + 1, 0),
    growable: false,
  );
  for (int i = firstLength - 1; i >= 0; i--) {
    for (int j = secondLength - 1; j >= 0; j--) {
      longest[i][j] = first[i] == second[j]
          ? longest[i + 1][j + 1] + 1
          : (longest[i + 1][j] >= longest[i][j + 1]
                ? longest[i + 1][j]
                : longest[i][j + 1]);
    }
  }

  final List<String> merged = <String>[];
  int i = 0;
  int j = 0;
  while (i < firstLength && j < secondLength) {
    if (first[i] == second[j]) {
      merged.add(first[i]);
      i++;
      j++;
    } else if (longest[i + 1][j] == longest[i][j]) {
      // No stop of the second list is this one, so it stands on its own.
      merged.add(first[i]);
      i++;
    } else {
      merged.add(second[j]);
      j++;
    }
  }
  merged.addAll(first.sublist(i));
  merged.addAll(second.sublist(j));
  return merged;
}

/// The fare of boarding at each stop of the merged road.
///
/// The bundled column prices one departure's list, so a stop takes its fare from
/// the departure that calls at it: 1 towards 大澳 charges $12.7 from any of them,
/// and where they differ the first list holding the stop answers. A stop no list
/// prices keeps an empty entry rather than the fare of the stop beside it.
List<String>? _mergedFares(
  List<RouteEntry> routes,
  List<List<String>> variants,
  List<String> merged, {
  required bool holiday,
}) {
  final List<List<String>?> columns = <List<String>?>[
    for (int index = 0; index < variants.length; index++)
      holiday ? routes[index].faresHoliday : routes[index].fares,
  ];
  if (columns.every((List<String>? column) => column == null)) return null;
  final List<int> cursors = List<int>.filled(variants.length, 0);
  final List<String> fares = <String>[];
  for (final String stopId in merged) {
    String? fare;
    for (int variant = 0; variant < variants.length; variant++) {
      final List<String> stops = variants[variant];
      final int cursor = cursors[variant];
      if (cursor >= stops.length || stops[cursor] != stopId) continue;
      cursors[variant] = cursor + 1;
      final List<String>? column = columns[variant];
      if (fare == null && column != null && cursor < column.length) {
        fare = column[cursor];
      }
    }
    fares.add(fare ?? '');
  }
  return fares;
}
