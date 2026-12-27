import 'package:hktransports/bus/model/bus_models.dart';

/// One row of KMB's own route list: a number, a direction, and the trip that
/// runs it.
///
/// KMB numbers the trips of a direction as service types, and names the
/// destination itself rather than leaving it to the last stop of the road:
/// `X42C` towards 油塘 is one direction whose `02` trip sets off from
/// 長康邨康祥樓, and `77` towards 古洞北 is named 古洞北 although the open list
/// still ends it at 上水(太平).
class KmbRouteRow {
  const KmbRouteRow({
    required this.route,
    required this.bound,
    required this.serviceType,
    required this.orig,
    required this.dest,
  });

  factory KmbRouteRow.fromJson(Map<String, dynamic> json) {
    return KmbRouteRow(
      route: (json['route'] ?? '').toString().trim().toUpperCase(),
      bound: (json['bound'] ?? '').toString().trim().toUpperCase(),
      serviceType: (json['service_type'] ?? '').toString().trim(),
      orig: Terminal(
        en: (json['orig_en'] ?? '').toString().trim(),
        zh: (json['orig_tc'] ?? '').toString().trim(),
      ),
      dest: Terminal(
        en: (json['dest_en'] ?? '').toString().trim(),
        zh: (json['dest_tc'] ?? '').toString().trim(),
      ),
    );
  }

  final String route;

  /// `O` or `I`, KMB's own code for the direction.
  final String bound;

  final String serviceType;
  final Terminal orig;
  final Terminal dest;

  /// The entry's name in the shape the bundled list uses, so a route KMB
  /// carries alone answers to a slug of its own.
  String get key => <String>[route, serviceType, orig.en, dest.en].join('+');

  String get slug => normalizeRouteKey(key);
}

/// KMB's own rows for [query] as entries the list can show.
///
/// A row KMB answers for is that row, whatever the bundled list says about it:
/// the names are KMB's, which is how a direction reads 古洞北 before the open
/// list catches up. A row KMB carries and the bundled list does not — 49E, and
/// the `02` and `06` trips of X42C — is a line of its own, whose road is read
/// when it is opened rather than here.
///
/// The bundled entry answering the same number, service type and direction is
/// kept as it is otherwise: a jointly operated line keeps the Citybus half of
/// its road, and the entry keeps the key and slug the page already knows it by.
List<RouteEntry> kmbRouteEntries({
  required String query,
  required Iterable<KmbRouteRow> rows,
  required Iterable<RouteEntry> bundled,
}) {
  final String normalised = query.trim().toUpperCase();
  final Map<String, RouteEntry> byRow = <String, RouteEntry>{};
  for (final RouteEntry entry in bundled) {
    final String? bound = entry.boundFor(BusCompany.kmb);
    if (bound == null || !entry.companies.contains(BusCompany.kmb)) continue;
    byRow[_rowKey(
          route: entry.route.toUpperCase(),
          serviceType: entry.serviceType.trim(),
          bound: bound.trim().toUpperCase(),
        )] =
        entry;
  }
  final List<RouteEntry> result = <RouteEntry>[];
  for (final KmbRouteRow row in rows) {
    if (row.route.isEmpty || row.bound.isEmpty) continue;
    if (!row.route.startsWith(normalised)) continue;
    final RouteEntry? source =
        byRow[_rowKey(
          route: row.route,
          serviceType: row.serviceType,
          bound: row.bound,
        )];
    result.add(
      source == null ? _entryFor(row) : _withKmbNames(source, row: row),
    );
  }
  return result;
}

String _rowKey({
  required String route,
  required String serviceType,
  required String bound,
}) => '$route|$serviceType|$bound';

/// [route] named as KMB names it.
RouteEntry _withKmbNames(RouteEntry route, {required KmbRouteRow row}) {
  return RouteEntry(
    key: route.key,
    slug: route.slug,
    route: route.route,
    serviceType: route.serviceType,
    companies: route.companies,
    orig: row.orig,
    dest: row.dest,
    stops: route.stops,
    bound: route.bound,
    seq: route.seq,
    fares: route.fares,
    faresHoliday: route.faresHoliday,
    freq: route.freq,
    jt: route.jt,
    journeyTimes: route.journeyTimes,
    gtfsId: route.gtfsId,
    nlbId: route.nlbId,
  );
}

/// [row] as the line the list opens before its road is read.
RouteEntry _entryFor(KmbRouteRow row) {
  return RouteEntry(
    key: row.key,
    slug: row.slug,
    route: row.route,
    serviceType: row.serviceType,
    companies: const <BusCompany>[BusCompany.kmb],
    orig: row.orig,
    dest: row.dest,
    stops: const <BusCompany, List<String>>{},
    bound: <BusCompany, String>{BusCompany.kmb: row.bound},
    seq: 0,
  );
}
