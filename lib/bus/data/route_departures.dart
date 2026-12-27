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

/// The number a row is, and where its own departure is going.
///
/// This names a row once it is gathered, not what gathers it: a direction holds
/// departures that end in different places — 101 towards 堅尼地城 also runs to
/// 卑路乍街, a short working two stops early — so the destination cannot decide
/// the row. See [sameDirection].
String routeDepartureKey(RouteEntry route) {
  return <String>[
    route.route.trim().toUpperCase(),
    route.dest.en.trim().toUpperCase(),
    route.dest.zh.trim(),
  ].join('|');
}

/// [routes] gathered into the rows the list shows, one per direction, in the
/// order their first departure came.
///
/// See [sameDirection] for what makes two entries one direction. A row that was
/// already one direction alone is unchanged; a number whose short workings were
/// rows of their own — 101 towards 堅尼地城, published under five destinations —
/// now offers them under the one row the reader reads it by.
List<RouteDepartures> groupRouteDepartures(Iterable<RouteEntry> routes) {
  final List<RouteEntry> entries = routes.toList(growable: false);
  final List<int> parent = <int>[
    for (int index = 0; index < entries.length; index++) index,
  ];
  int root(int index) {
    int found = index;
    while (parent[found] != found) {
      parent[found] = parent[parent[found]];
      found = parent[found];
    }
    return found;
  }

  for (int first = 0; first < entries.length; first++) {
    for (int second = first + 1; second < entries.length; second++) {
      if (!sameDirection(entries[first], entries[second])) continue;
      final int one = root(first);
      final int other = root(second);
      if (one != other) parent[other] = one;
    }
  }
  final Map<int, List<RouteEntry>> grouped = <int, List<RouteEntry>>{};
  for (int index = 0; index < entries.length; index++) {
    grouped.putIfAbsent(root(index), () => <RouteEntry>[]).add(entries[index]);
  }
  return <RouteDepartures>[
    for (final List<RouteEntry> group in grouped.values) departuresFor(group),
  ];
}

/// Citybus' own rows gathered into the rows the list shows, one per number and
/// bound.
///
/// Citybus names a departure after its own headboard and a via trip calls at
/// stops the plain trip drives past, so neither the name nor a run of the plain
/// trip's stops gathers two of them (see [sameDirection]): 20A towards 啟德郵輪碼頭
/// is published as 高鐵西九龍站 (經:旺角) to 啟德郵輪碼頭 (經:旺角), once plain and
/// again as `特別班次，經沐安街` in the other's stops, so the number read four rows
/// where Citybus has two directions.
///
/// Citybus answers with the direction itself — its `BOUND`, `O` or `I`, its round
/// trip `OI` counted with `O` — so its own rows are gathered by number and bound
/// and nothing else decides. A row it gives no direction for cannot be put with
/// another and stays a row of its own.
List<RouteDepartures> groupCitybusDepartures(Iterable<RouteEntry> routes) {
  final Map<String, List<RouteEntry>> grouped = <String, List<RouteEntry>>{};
  final List<RouteEntry> undirected = <RouteEntry>[];
  for (final RouteEntry route in routes) {
    final String? direction = _directionCode(route.boundFor(BusCompany.ctb));
    if (direction == null) {
      undirected.add(route);
      continue;
    }
    grouped
        .putIfAbsent(
          '${route.route.trim().toUpperCase()}|$direction',
          () => <RouteEntry>[],
        )
        .add(route);
  }
  return <RouteDepartures>[
    for (final List<RouteEntry> group in grouped.values) departuresFor(group),
    for (final RouteEntry route in undirected)
      departuresFor(<RouteEntry>[route]),
  ];
}

/// Whether [first] and [second] are one direction of one number.
///
/// A number is published more than once in one direction: as the plain trip and
/// as trips that work part of it — 101 towards 堅尼地城 is 35 stops, and
/// 卑路乍街, which only 九巴 operates, is the first 33 of them — or, on NLB's 1
/// towards 大澳, as a plain trip and one that begins at 水口 and skips stops. Two
/// entries are that direction when a company answering both numbers them the same
/// way — `O`, `I`, or Citybus' round-trip `OI` counted with `O` — and they run the
/// same road, one's stops a run of the other's, or most of them a run once the few
/// the departure adds at its own ends are left out (see
/// [_isRunOfIgnoringOwnEnds]), or go to the same place.
///
/// NLB numbers its trips rather than its directions, and its bound codes are not
/// kept apart: 1 towards 梅窩碼頭 is `O` on the plain trip and `I` on the four
/// that skip stops, which split that direction into two rows of the same number
/// until the code was left out of the comparison for NLB. The destination and
/// the road still keep the two ways apart, since a way back ends where the other
/// set off.
///
/// Numbers that unrelated minibus routes share are neither: 88M's nine entries
/// run from 葵芳站 to 青衣南 and from 香港聯合船塢, sharing no stop and no
/// destination, and stay nine rows.
bool sameDirection(RouteEntry first, RouteEntry second) {
  if (first.route.trim().toUpperCase() != second.route.trim().toUpperCase()) {
    return false;
  }
  final bool sameDestination =
      first.dest.en.trim().toUpperCase() ==
          second.dest.en.trim().toUpperCase() &&
      first.dest.zh.trim() == second.dest.zh.trim();
  for (final BusCompany company in first.companies) {
    if (!second.companies.contains(company)) continue;
    if (company != BusCompany.nlb) {
      final String? one = _directionCode(first.boundFor(company));
      if (one == null || one != _directionCode(second.boundFor(company))) {
        continue;
      }
    }
    if (sameDestination) return true;
    final List<String> firstStops = first.stops[company] ?? const <String>[];
    final List<String> secondStops = second.stops[company] ?? const <String>[];
    if (_isRunOf(firstStops, secondStops) ||
        _isRunOf(secondStops, firstStops) ||
        _isRunOfIgnoringOwnEnds(firstStops, secondStops) ||
        _isRunOfIgnoringOwnEnds(secondStops, firstStops)) {
      return true;
    }
  }
  return false;
}

/// A bound code read as the direction it names: Citybus' `OI` is the round trip
/// of `O`, the same run out with the way back added.
String? _directionCode(String? bound) {
  final String code = bound?.trim().toUpperCase() ?? '';
  if (code.isEmpty) return null;
  return code.startsWith('O') || code.startsWith('I')
      ? code.substring(0, 1)
      : code;
}

/// The share of its own stops a departure keeps of the plain trip's road before
/// the stops it adds make it another road: four in five.
const double _minVariantShare = 0.8;

/// The fewest stops that share has to be read over before it means anything:
/// five.
const int _minVariantStops = 5;

/// Whether [short] drives [long]'s road, [short] adding a few stops of its own at
/// its start or at its end.
///
/// A departure that ends early ends at a stop the plain trip drives past, so its
/// stops are not a run of the plain trip's: B1 towards 天慈 is 落馬洲站 ‧ 福田口岸
/// to 天慈總站, and the 特別班 that ends at 山水樓 shares its first eleven stops
/// with it — 落馬洲站 to 元朗公園 — and then calls at 山水樓 on the other side of
/// the road, which left that direction as two rows, `往 天慈` and
/// `往 媽橫路(山水樓)`. A departure that sets off early adds them at its own start
/// the same way: 1M towards 黃泥涌峽 leaves 金鐘 (港鐵 D 出口), calls at 會展站 three
/// stops later, and from there drives the circuit's own seventeen stops to
/// 大潭水塘道, so the direction read as three rows — one of them the circuit
/// alone.
///
/// A way back is not this: it shares no long run in order with the way out, so
/// the stops dropped at the ends never line the rest of it up.
bool _isRunOfIgnoringOwnEnds(List<String> short, List<String> long) {
  if (short.length < _minVariantStops || long.isEmpty) return false;
  final int shared = (short.length * _minVariantShare).ceil();
  final int leastKept = shared < _minVariantStops ? _minVariantStops : shared;
  for (int kept = short.length; kept >= leastKept; kept--) {
    // The head of [short], and its tail, as far as it goes along [long].
    if (_runInside(short, long, 0, kept) ||
        _runInside(short, long, short.length - kept, short.length)) {
      return true;
    }
  }
  return false;
}

/// Whether [short] is [long] as far as it goes: its stops are the start, the
/// middle or the end of [long], in the same order.
bool _isRunOf(List<String> short, List<String> long) {
  return _runInside(short, long, 0, short.length);
}

/// Whether [short]'s stops from [from] up to but not including [to] are [long]'s
/// stops one after the other and in the same order.
bool _runInside(List<String> short, List<String> long, int from, int to) {
  final int length = to - from;
  if (length <= 0 || length > long.length) return false;
  for (int start = 0; start + length <= long.length; start++) {
    bool same = true;
    for (int index = 0; index < length; index++) {
      if (short[from + index] != long[start + index]) {
        same = false;
        break;
      }
    }
    if (same) return true;
  }
  return false;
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
    // A run that comes back to where it set off names no destination, so it
    // cannot be the one the row is read by: 14 is published whole as an entry
    // from 西灣河 (嘉亨灣) to 西灣河 (嘉亨灣) beside the 赤柱炮台 run, and leading
    // the 赤柱-bound row with it named that row 往 西灣河 (嘉亨灣) as well.
    final bool aCircular = a.orig.zh.trim() == a.dest.zh.trim();
    final bool bCircular = b.orig.zh.trim() == b.dest.zh.trim();
    if (aCircular != bCircular) return aCircular ? 1 : -1;
    final int serviceA = int.tryParse(a.serviceType) ?? 99;
    final int serviceB = int.tryParse(b.serviceType) ?? 99;
    return serviceA.compareTo(serviceB);
  });
}
