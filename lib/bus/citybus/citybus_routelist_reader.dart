import 'package:flutter/foundation.dart';
import 'package:hktransports/bus/data/route_waypoints.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:sqlite3/sqlite3.dart';

class CitybusStopData {
  const CitybusStopData({
    required this.stopId,
    this.routeSeq,
    this.lat,
    this.lon,
    this.adultFare,
    this.childFare,
    this.seniorFare,
    this.landmark,
    this.destinationName,
  });

  final String stopId;
  final int? routeSeq;
  final double? lat;
  final double? lon;
  final double? adultFare;
  final double? childFare;
  final double? seniorFare;
  final String? landmark;
  final String? destinationName;
}

class CitybusEtaArguments {
  const CitybusEtaArguments({
    required this.stopId,
    required this.rdv,
    required this.seq,
    required this.bound,
    required this.lat,
    required this.lon,
  });

  final String stopId;
  final String rdv;
  final int seq;
  final String bound;
  final double lat;
  final double lon;

  String get info => '$stopId||$rdv||$seq||$bound';

  String get altLat => lat.toString();

  String get altLon => lon.toString();
}

/// One departure Citybus publishes for a number.
///
/// A ROUTE row is a direction of a route index, and its [destinationName] is
/// Citybus' own name for that direction rather than the stop it ends at: 14's
/// outbound rows all read 赤柱炮台 (閘口)／馬坑, whether they end at 赤柱廣場,
/// 赤柱炮台 or 赤柱監獄.
class CitybusDepartureData {
  const CitybusDepartureData({
    required this.routeIndex,
    required this.bound,
    required this.stops,
    this.destinationName,
    this.origin,
    this.destination,
    this.rdv,
    this.routingRemark,
    this.variantDescription,
  });

  final int routeIndex;
  final String? bound;
  final List<CitybusStopData> stops;
  final String? destinationName;
  final String? origin;

  /// Where this departure lets off, which is the last stop it calls at — or the
  /// direction's own name for a run that comes back to where it started.
  final String? destination;
  final String? rdv;
  final String? routingRemark;
  final String? variantDescription;

  /// The wording of the trip this row runs, or null when it runs the plain
  /// route. A row's wording is its own `VARDESC`, which is the line Citybus'
  /// app prints under the direction — 14's 10409/I reads
  /// `赤柱炮台開出，經赤柱警署和赤柱廣場班次` — and the `ROUTING_REMARK` stands in
  /// only where the row has no `VARDESC` to read.
  String? get specialDescription =>
      _nonNormalDescription(variantDescription) ??
      _nonNormalDescription(routingRemark);
}

/// Citybus' own name for a direction, as the rows of that direction agree on it.
///
/// A direction is named once rather than per departure — 14 towards 赤柱 reads
/// 赤柱炮台 (閘口)／馬坑 whether the trip ends at 赤柱廣場, 赤柱炮台 or 赤柱監獄 —
/// but one row can carry the other direction's name: 10409 is the round trip,
/// listed in both bounds, so 10409/O reads 嘉亨灣, which is where that run comes
/// back to. Reading the name off whichever row answered named the 赤柱-bound page
/// 往 嘉亨灣; the name the rest of the direction's rows give is the one it goes to,
/// and where the rows split evenly the first of them wins.
String? citybusDirectionName(Iterable<CitybusDepartureData> rows) {
  final Map<String, int> counts = <String, int>{};
  for (final CitybusDepartureData row in rows) {
    final String name = row.destinationName?.trim() ?? '';
    if (name.isEmpty) continue;
    counts[name] = (counts[name] ?? 0) + 1;
  }
  String? best;
  int bestCount = 0;
  for (final MapEntry<String, int> entry in counts.entries) {
    if (entry.value > bestCount) {
      best = entry.key;
      bestCount = entry.value;
    }
  }
  return best;
}

class CitybusRouteData {
  const CitybusRouteData({
    required this.routeIndex,
    required this.stops,
    this.routeName,
    this.rdv,
    this.bound,
    this.routingRemark,
    this.variantDescription,
    this.destinationName,
  });

  final int routeIndex;
  final List<CitybusStopData> stops;
  final String? routeName;
  final String? rdv;
  final String? bound;
  final String? routingRemark;
  final String? variantDescription;

  /// Citybus' own name for the direction, which is not its last stop.
  final String? destinationName;

  /// The number Citybus gives each stop, or null where it numbers them 1, 2, 3
  /// anyway.
  ///
  /// Citybus counts along the whole line and both directions share one route
  /// index, so a departure that begins partway along it carries the numbers it
  /// begins at: 14's 赤柱炮台 departures print 24 upwards, as Citybus' own app
  /// does. A run that starts at the first stop needs nothing carried: its own
  /// position is the number.
  List<int>? get stopNumbers {
    bool beyondTheList = false;
    final List<int> numbers = <int>[
      for (int index = 0; index < stops.length; index++)
        stops[index].routeSeq ?? index + 1,
    ];
    for (int index = 0; index < numbers.length; index++) {
      if (numbers[index] != index + 1) beyondTheList = true;
    }
    return beyondTheList ? numbers : null;
  }

  String? get specialDescription {
    final String? variant = _nonNormalDescription(variantDescription);
    if (variant != null) {
      final String? derived = _descriptionWithoutRouteName(variant, routeName);
      if (derived != null) return derived;
    }
    return _nonNormalDescription(routingRemark);
  }

  CitybusStopData? stopById(String stopId, {int? occurrence}) {
    CitybusStopData? found;
    int seen = 0;
    for (final CitybusStopData stop in stops) {
      if (stop.stopId != stopId) continue;
      if (occurrence == null || seen == occurrence) return stop;
      seen++;
      found ??= stop;
    }
    return found;
  }
}

String? _nonNormalDescription(String? value) {
  final String description = value?.trim() ?? '';
  if (description.isEmpty) return null;
  if (isNormalCitybusRouteDescription(description)) return null;
  return description;
}

/// Removes a leading phrase that duplicates the route name. If the remaining
/// part is parenthesised, only the parenthetical note is returned.
String? _descriptionWithoutRouteName(String description, String? routeName) {
  final String route = routeName?.trim() ?? '';
  if (route.isEmpty) return description;

  final RegExpMatch? openMatch = RegExp(r'[\(（]').firstMatch(description);
  if (openMatch != null) {
    final String prefix = description.substring(0, openMatch.start).trim();
    if (prefix.isNotEmpty && route.contains(prefix)) {
      final int close = description.indexOf(RegExp(r'[\)）]'), openMatch.end);
      if (close > openMatch.end) {
        final String note = description.substring(openMatch.end, close).trim();
        if (note.isNotEmpty) return note;
      }
      return null;
    }
  }
  if (route.contains(description)) return null;
  return description;
}

bool isNormalCitybusRouteDescription(String value) {
  final String normalised = value
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return normalised == '正常路線' ||
      normalised == 'normal route' ||
      normalised == 'normal service' ||
      normalised == 'normal';
}

class CitybusRoutelistRecord {
  const CitybusRoutelistRecord({
    required this.company,
    required this.serviceNo,
    required this.destLocation,
    required this.origin,
    required this.destination,
    required this.routeKey,
    required this.routeIndex,
    required this.bound,
    required this.name,
    required this.rdv,
    required this.destinationLabel,
  });

  final String company;
  final String serviceNo;
  final String destLocation;
  final String origin;
  final String destination;
  final String routeKey;
  final int routeIndex;
  final String bound;
  final String name;
  final String rdv;
  final String destinationLabel;
}

/// Parses the packed `dest_location` value from Citybus `ROUTELIST`.
CitybusRoutelistRecord? parseCitybusRoutelistRecord(String packed) {
  final List<String> fields = packed.split('||');
  if (fields.length < 13) return null;
  final int? routeIndex = int.tryParse(fields[8].trim());
  if (routeIndex == null) return null;
  final CitybusRoutelistRecord record = CitybusRoutelistRecord(
    company: fields[0].trim().toUpperCase(),
    serviceNo: fields[1].trim().toUpperCase(),
    destLocation: fields[2].trim(),
    origin: fields[4].trim(),
    destination: fields[5].trim(),
    routeKey: fields[7].trim(),
    routeIndex: routeIndex,
    bound: fields[9].trim(),
    name: fields[10].trim(),
    rdv: fields[11].trim(),
    destinationLabel: fields[12].trim(),
  );
  if (record.company.isEmpty || record.serviceNo.isEmpty) return null;
  return record;
}

class CitybusRoutelistReader {
  CitybusRoutelistReader(this.database);

  final Database database;
  final Map<String, CitybusRouteData?> _routeCache = {};
  final Map<String, List<CitybusRoutelistRecord>> _recordCache = {};

  void dispose() {
    database.close();
  }

  CitybusRouteData? routeData(RouteEntry route, String language) {
    if (!route.companies.contains(BusCompany.ctb)) return null;
    final List<String> currentStops =
        route.stops[BusCompany.ctb] ?? const <String>[];
    if (currentStops.isEmpty) return null;
    final String cacheKey = '${route.key}|${language == 'en' ? 'en' : 'zh'}';
    if (_routeCache.containsKey(cacheKey)) return _routeCache[cacheKey];

    final CitybusRouteData? result = _loadRouteData(
      route,
      currentStops,
      language,
    );
    _routeCache[cacheKey] = result;
    return result;
  }

  CitybusStopData? stopData(RouteEntry route, int stopIndex, String language) {
    final CitybusRouteData? data = routeData(route, language);
    if (data == null) return null;
    final String? stopId = route.stopIdAt(BusCompany.ctb, stopIndex);
    if (stopId == null || stopId.isEmpty) return null;
    final List<String> currentStops =
        route.stops[BusCompany.ctb] ?? const <String>[];
    int occurrence;
    if (data.stops.length == currentStops.length) {
      occurrence = stopIndex;
    } else {
      occurrence = 0;
    }
    return data.stopById(stopId, occurrence: occurrence);
  }

  CitybusEtaArguments? etaArguments(
    RouteEntry route,
    int stopIndex,
    String language,
  ) {
    final CitybusRouteData? data = routeData(route, language);
    if (data == null) return null;
    final String? stopId = route.stopIdAt(BusCompany.ctb, stopIndex);
    if (stopId == null || stopId.isEmpty) return null;
    final List<String> currentStops =
        route.stops[BusCompany.ctb] ?? const <String>[];
    final int occurrence = data.stops.length == currentStops.length
        ? stopIndex
        : 0;
    final CitybusStopData? stop = data.stopById(stopId, occurrence: occurrence);
    final String rdv = data.rdv?.trim() ?? '';
    final int? seq = stop?.routeSeq;
    final double? lat = stop?.lat;
    final double? lon = stop?.lon;
    final String bound = (data.bound ?? route.boundFor(BusCompany.ctb) ?? '')
        .trim()
        .toUpperCase();
    if (stop == null ||
        rdv.isEmpty ||
        seq == null ||
        seq <= 0 ||
        lat == null ||
        lon == null ||
        (bound != 'O' && bound != 'I')) {
      return null;
    }
    return CitybusEtaArguments(
      stopId: stop.stopId,
      rdv: rdv,
      seq: seq,
      bound: bound,
      lat: lat,
      lon: lon,
    );
  }

  /// The Citybus row [route] is, or null where its stops are not that row's own
  /// run.
  ///
  /// An entry whose stops are only part of a row is a trip of its own, not the
  /// row: 101 towards 堅尼地城 is Citybus' row 10499 of 35 stops, and the bundled
  /// list also carries 九巴's 木廠街 short working of 25 of them and the
  /// 卑路乍街 run of 33. Read as row 10499 they would be the same departure and
  /// vanish, when they are departures of the number that Citybus does not
  /// publish.
  String? rowKeyFor(RouteEntry route, String language) {
    final CitybusRouteData? data = routeData(route, language);
    if (data == null) return null;
    final List<String> stops = route.stops[BusCompany.ctb] ?? const <String>[];
    final List<String> row = <String>[
      for (final CitybusStopData stop in data.stops) stop.stopId,
    ];
    if (stops.isEmpty || !_sameRun(stops, row)) return null;
    return '${data.routeIndex}|${data.bound ?? ''}';
  }

  /// [routes] reduced to one entry per Citybus route row.
  ///
  /// Citybus publishes one row per direction of a line and the bundled list can
  /// hold more entries for the same row: 796P towards 尖沙咀東 is an `O` entry of
  /// 20 stops and an `OI` one that repeats the terminus for 21, where Citybus has
  /// the single route 10958, `VARDESC` 正常路線. With Citybus' own database
  /// answering, a departure is its row, so the entries answering the same row are
  /// one departure — the first of them, which is the plain trip the `OI` entry is
  /// a round trip of.
  ///
  /// Only the alignment moves across: 796P's `O` entry carries no `gtfsId`, so its
  /// route was drawn as the straight lines between the stops, while the `OI` entry
  /// carries 8091, whose `8091-O.json` follows the roads. An entry Citybus knows
  /// nothing about, or one that works part of the row — see [rowKeyFor] — is left
  /// where it is rather than dropped.
  List<RouteEntry> uniqueDepartures(
    Iterable<RouteEntry> routes,
    String language,
  ) {
    final List<RouteEntry> result = <RouteEntry>[];
    final Map<String, int> rowAt = <String, int>{};
    for (final RouteEntry route in routes) {
      final String key = rowKeyFor(route, language) ?? 'route|${route.key}';
      final int? index = rowAt[key];
      if (index == null) {
        rowAt[key] = result.length;
        result.add(route);
        continue;
      }
      result[index] = _withWhatTheSiblingHas(result[index], route);
    }
    return result;
  }

  /// [route] taking from [sibling] whatever it has nothing for: the alignment
  /// that names the road it drives, and the timetable it runs to.
  ///
  /// 796P towards 尖沙咀東 is an `O` entry of 20 stops with no timetable at all
  /// and an `OI` one that carries it (`freq`, `jt` 54) beside 8091, whose
  /// `8091-O.json` follows the roads — so the plain entry the row keeps has to
  /// take both, or the page shows neither the roads nor the times.
  RouteEntry _withWhatTheSiblingHas(RouteEntry route, RouteEntry sibling) {
    final String? gtfsId = route.gtfsId?.trim();
    final bool hasAlignment =
        gtfsId != null &&
        gtfsId.isNotEmpty &&
        RouteWaypoints.fileName(route) != null;
    final String? siblingGtfsId = sibling.gtfsId?.trim();
    return RouteEntry(
      key: route.key,
      slug: route.slug,
      route: route.route,
      serviceType: route.serviceType,
      companies: route.companies,
      orig: route.orig,
      dest: route.dest,
      stops: route.stops,
      bound: route.bound,
      seq: route.seq,
      fares: route.fares ?? sibling.fares,
      faresHoliday: route.faresHoliday ?? sibling.faresHoliday,
      freq: route.freq ?? sibling.freq,
      jt: route.jt ?? sibling.jt,
      journeyTimes: route.journeyTimes ?? sibling.journeyTimes,
      gtfsId: hasAlignment || siblingGtfsId == null || siblingGtfsId.isEmpty
          ? route.gtfsId
          : siblingGtfsId,
      nlbId: route.nlbId,
    );
  }

  String? routeName(RouteEntry route, String language) {
    if (!route.companies.contains(BusCompany.ctb)) return null;
    final CitybusRouteData? data = routeData(route, language);
    if (data != null && data.routeName != null && data.routeName!.isNotEmpty) {
      return data.routeName;
    }
    return _bestRecordName(route, language);
  }

  List<String> remarkInfoKeys(RouteEntry route) {
    final CitybusRouteData? data =
        routeData(route, 'zh') ?? routeData(route, 'en');
    if (data != null && data.rdv != null && data.rdv!.isNotEmpty) {
      return <String>[data.rdv!];
    }
    final String? rdv = _bestRecordRdv(route);
    return rdv == null || rdv.isEmpty ? const <String>[] : <String>[rdv];
  }

  ///
  /// Citybus keeps both directions of a line under one route index and numbers
  /// them on from each other: 14's 赤柱炮台 departure is sequence 24 upwards
  /// while the 嘉亨灣 one above it is 1..23. The stops answered here are the
  /// direction's own run, cut at the start sequence its ROUTE row gives, so the
  /// page reads the departure from its first stop rather than from the line's.
  CitybusRouteData? _loadRouteData(
    RouteEntry route,
    List<String> currentStops,
    String language,
  ) {
    final String serviceNo = route.route.trim().toUpperCase();
    if (serviceNo.isEmpty) return null;
    final ResultSet rows = database.select(
      '''
      SELECT ROUTE_INDEX, BOUND, DIRECTION, DEST_LOCATION, ROUTING_SEQ,
             WEB_ORIGIN, WEB_DESTIN, ${_column('WEB_SHOW')}, ROUTE_RDV, RDV,
             ROUTING_REMARK, VARDESC, START_STOP_SEQ,
             ${_column('END_STOP_SEQ')}, ${_column('CDEST')}
      FROM ROUTE
      WHERE COMPANY_CODE = ? AND SERVICE_NO = ?
      ''',
      <Object?>['CTB', serviceNo],
    );
    if (rows.isEmpty) return null;

    // A route index carries one ROUTE row per direction, so the rows are kept
    // apart by both: the two differ only in where they start and where they go.
    final Map<String, Map<String, Object?>> rowsByDirection =
        <String, Map<String, Object?>>{};
    final Map<int, List<CitybusStopData>> runs = <int, List<CitybusStopData>>{};
    final Map<int, List<int>> startsByIndex = <int, List<int>>{};
    final String? currentBound = route.boundFor(BusCompany.ctb);
    for (final Row row in rows) {
      final int? routeIndex = _asInt(row['ROUTE_INDEX']);
      if (routeIndex == null) continue;
      runs.putIfAbsent(routeIndex, () => _stopsFor(serviceNo, routeIndex));
      final int? start = _asInt(row['START_STOP_SEQ']);
      if (start != null) {
        startsByIndex.putIfAbsent(routeIndex, () => <int>[]).add(start);
      }
      final Map<String, Object?> candidate = _rowMap(row);
      final String direction = '$routeIndex|${_text(candidate['BOUND']) ?? ''}';
      final Map<String, Object?>? existing = rowsByDirection[direction];
      if (existing == null ||
          _preferRouteRow(candidate, existing, currentBound)) {
        rowsByDirection[direction] = candidate;
      }
    }
    for (final List<int> starts in startsByIndex.values) {
      starts.sort();
    }

    _Candidate? best;
    for (final Map<String, Object?> row in rowsByDirection.values) {
      final int routeIndex = _asInt(row['ROUTE_INDEX'])!;
      final List<CitybusStopData> run =
          runs[routeIndex] ?? const <CitybusStopData>[];
      if (run.isEmpty) continue;
      final List<CitybusStopData> direction = _directionStops(
        run,
        _asInt(row['START_STOP_SEQ']),
        _asInt(row['END_STOP_SEQ']),
        startsByIndex[routeIndex] ?? const <int>[],
      );
      final double score = _routeScore(
        route,
        currentStops,
        direction,
        row,
        language,
      );
      if (best == null || score > best.score) {
        best = _Candidate(row, direction, score);
      }
    }
    if (best == null) return null;

    final int routeIndex = _asInt(best.row['ROUTE_INDEX'])!;
    final String? routeName = _routeNameForIndex(route, language, routeIndex);
    final String? rdv = _firstText(<Object?>[
      best.row['RDV'],
      _normaliseRdv(_text(best.row['ROUTE_RDV']), route.route),
    ]);
    return CitybusRouteData(
      routeIndex: routeIndex,
      stops: List<CitybusStopData>.unmodifiable(best.stops),
      routeName: routeName,
      rdv: rdv,
      bound: _text(best.row['BOUND']),
      routingRemark: _text(best.row['ROUTING_REMARK']),
      variantDescription: _text(best.row['VARDESC']),
      destinationName: _text(best.row['CDEST']),
    );
  }

  /// Every departure Citybus offers for [number], one per direction of each of
  /// its route rows.
  ///
  /// 14 runs 西灣河 (嘉亨灣) to 赤柱 seven ways: 赤柱廣場 twice, 赤柱炮台 twice,
  /// 赤柱監獄 once, and twice more as runs that come back. The bundled list
  /// carries four of those, which is why the app offered fewer.
  ///
  /// A row Citybus flags `WEB_SHOW` `N` is not one it offers: 14's 11962
  /// (`特別班次，只往筲箕灣(南安里)，經赤柱警署和赤柱廣場`) is a 嘉亨灣-bound row, and its
  /// own app lists the five that are left, so the flag is what keeps the count
  /// the same as Citybus'. The rows a number hides entirely — `43R`, `H0`,
  /// `TCD4`, `X55` — leave nothing to offer, and the page keeps the bundled
  /// list it opened.
  List<CitybusDepartureData> departuresFor(String number) {
    final String serviceNo = number.trim().toUpperCase();
    if (serviceNo.isEmpty) return const <CitybusDepartureData>[];
    final ResultSet rows = database.select(
      '''
      SELECT ROUTE_INDEX, BOUND, DIRECTION, DEST_LOCATION, START_STOP_SEQ,
             ${_column('END_STOP_SEQ')}, ${_column('WEB_SHOW')},
             ROUTING_REMARK, VARDESC, RDV, ROUTE_RDV,
             ${_column('CDEST')}
      FROM ROUTE
      WHERE COMPANY_CODE = ? AND SERVICE_NO = ?
      ''',
      <Object?>['CTB', serviceNo],
    );
    // A route index carries one row per direction, and the two differ in where
    // they start: keep one row per index and bound.
    final Map<String, Map<String, Object?>> byDirection =
        <String, Map<String, Object?>>{};
    final Map<int, List<int>> startsByIndex = <int, List<int>>{};
    final Map<int, List<CitybusStopData>> runs = <int, List<CitybusStopData>>{};
    for (final Row row in rows) {
      final int? routeIndex = _asInt(row['ROUTE_INDEX']);
      if (routeIndex == null) continue;
      if (_text(row['WEB_SHOW']) == 'N') continue;
      final Map<String, Object?> candidate = _rowMap(row);
      final String key = '$routeIndex|${_text(candidate['BOUND']) ?? ''}';
      runs.putIfAbsent(routeIndex, () => _stopsFor(serviceNo, routeIndex));
      if (byDirection.containsKey(key)) continue;
      byDirection[key] = candidate;
      final int? start = _asInt(row['START_STOP_SEQ']);
      if (start != null) {
        startsByIndex.putIfAbsent(routeIndex, () => <int>[]).add(start);
      }
    }
    for (final List<int> starts in startsByIndex.values) {
      starts.sort();
    }

    final List<CitybusDepartureData> departures = <CitybusDepartureData>[];
    for (final Map<String, Object?> row in byDirection.values) {
      final int routeIndex = _asInt(row['ROUTE_INDEX'])!;
      final List<CitybusStopData> run =
          runs[routeIndex] ?? const <CitybusStopData>[];
      if (run.isEmpty) continue;
      final List<CitybusStopData> stops = _directionStops(
        run,
        _asInt(row['START_STOP_SEQ']),
        _asInt(row['END_STOP_SEQ']),
        startsByIndex[routeIndex] ?? const <int>[],
      );
      if (stops.isEmpty) continue;
      final String? name = _text(row['CDEST']);
      // A run that ends where it began — a town loop, whose last stop is its
      // first — has no last stop to let off at, so the direction's own name is
      // what it lets off at. A one-way run lets off at the stop it ends on. The
      // run read here is the direction's own: the index's whole run of 14 starts
      // and ends at 嘉亨灣 whichever direction is being read, which named the
      // 赤柱廣場-bound 10409/O 往 嘉亨灣.
      final String? last = stops.first.stopId == stops.last.stopId
          ? name
          : _stopName(stops.last.stopId);
      departures.add(
        CitybusDepartureData(
          routeIndex: routeIndex,
          bound: _text(row['BOUND']),
          stops: List<CitybusStopData>.unmodifiable(stops),
          destinationName: name,
          origin: _stopName(stops.first.stopId),
          destination: last,
          rdv: _firstText(<Object?>[
            row['RDV'],
            _normaliseRdv(_text(row['ROUTE_RDV']), serviceNo),
          ]),
          routingRemark: _text(row['ROUTING_REMARK']),
          variantDescription: _text(row['VARDESC']),
        ),
      );
    }
    departures.sort(
      (CitybusDepartureData first, CitybusDepartureData second) =>
          first.routeIndex.compareTo(second.routeIndex),
    );
    return departures;
  }

  late final Set<String> _routeColumns = <String>{
    for (final Row row in database.select('PRAGMA table_info(ROUTE)'))
      '${row['name']}'.toUpperCase(),
  };

  /// [column] where the stored database has it, and a null for it where it does
  /// not.
  ///
  /// A database stored before a column existed answers nothing for it: `CDEST`
  /// was added after the first downloads, and then the page falls back to the
  /// departure it opened; `END_STOP_SEQ` and `WEB_SHOW` likewise answer nothing,
  /// which reads as a direction ending at the next one's start and as a row
  /// Citybus offers.
  String _column(String column) =>
      _routeColumns.contains(column) ? column : 'NULL AS $column';

  final Map<String, String?> _stopNames = <String, String?>{};

  /// The name Citybus gives stop [stopId].
  String? _stopName(String stopId) {
    if (_stopNames.containsKey(stopId)) return _stopNames[stopId];
    final ResultSet rows = database.select(
      'SELECT STOP_NAME FROM STOP WHERE STOP_ID = ?',
      <Object?>[stopId],
    );
    final String? name = rows.isEmpty ? null : _text(rows.first['STOP_NAME']);
    _stopNames[stopId] = name;
    return name;
  }

  /// One direction's stops out of [run], the stops a route index holds.
  ///
  /// The directions share the index and are numbered on from each other, and
  /// [start] — the direction's own `START_STOP_SEQ` — is where this one begins,
  /// the next direction's start where it ends: 14's 赤柱炮台 departure answers
  /// with 24..49 and the 嘉亨灣 run beside it is 1..23.
  ///
  /// Where the directions overlap, the row's own `END_STOP_SEQ` ends it — 14's
  /// `10409/O` is the 赤柱廣場-bound run, 1 to 30, and `10409/I` begins at 24 on
  /// the same stops. Ending at the next direction's start cut that outbound run
  /// at 富豪海灣, 黃麻角道, so the picker named a 赤柱廣場 trip 往 富豪海灣.
  List<CitybusStopData> _directionStops(
    List<CitybusStopData> run,
    int? start,
    int? end,
    List<int> starts,
  ) {
    if (start == null || starts.length < 2) return run;
    final int position = starts.indexOf(start);
    if (position < 0) return run;
    final int? next = position + 1 < starts.length
        ? starts[position + 1]
        : null;
    final int? limit = next == null
        ? end
        : (end != null && end >= next ? end : next - 1);
    final List<CitybusStopData> stops = <CitybusStopData>[
      for (final CitybusStopData stop in run)
        if (stop.routeSeq != null &&
            stop.routeSeq! >= start &&
            (limit == null || stop.routeSeq! <= limit))
          stop,
    ];
    return stops.isEmpty ? run : stops;
  }

  String? _routeNameForIndex(
    RouteEntry route,
    String language,
    int? routeIndex,
  ) {
    final List<CitybusRoutelistRecord> records = _records(route.route);
    if (routeIndex != null) {
      for (final CitybusRoutelistRecord record in records) {
        if (record.routeIndex == routeIndex && record.name.isNotEmpty) {
          return record.name;
        }
      }
    }
    return _bestRecordName(route, language);
  }

  String? _bestRecordName(RouteEntry route, String language) {
    final List<CitybusRoutelistRecord> records = _records(route.route);
    final String? bound = route.boundFor(BusCompany.ctb);
    CitybusRoutelistRecord? best;
    double bestScore = -1;
    for (final CitybusRoutelistRecord record in records) {
      final double score = _recordScore(record, route, bound, language);
      if (score > bestScore) {
        bestScore = score;
        best = record;
      }
    }
    if (best == null || best.name.isEmpty) return null;
    return best.name;
  }

  List<CitybusStopData> _stopsFor(String serviceNo, int routeIndex) {
    final ResultSet rows = database.select(
      '''
      SELECT STOP_ID, BSA_SEQ, LAT, LON, ADULT_FARE, CHILD_FARE,
             SENIOR_FARE, BUSSTOP_INFO, DESC_NAME
      FROM ROUTESTOP
      WHERE COMPANY_CODE = ? AND SERVICE_NO = ? AND ROUTE_INDEX = ?
      ORDER BY BSA_SEQ
      ''',
      <Object?>['CTB', serviceNo, routeIndex],
    );
    final List<CitybusStopData> result = <CitybusStopData>[];
    for (final Row row in rows) {
      final String? stopId = _text(row['STOP_ID']);
      if (stopId == null || stopId.isEmpty) continue;
      result.add(
        CitybusStopData(
          stopId: stopId,
          routeSeq: _asInt(row['BSA_SEQ']),
          lat: _asDouble(row['LAT']),
          lon: _asDouble(row['LON']),
          adultFare: _asDouble(row['ADULT_FARE']),
          childFare: _asDouble(row['CHILD_FARE']),
          seniorFare: _asDouble(row['SENIOR_FARE']),
          landmark: _text(row['BUSSTOP_INFO']),
          destinationName: _text(row['DESC_NAME']),
        ),
      );
    }
    return result;
  }

  List<CitybusRoutelistRecord> _records(String serviceNo) {
    final String key = serviceNo.trim().toUpperCase();
    final List<CitybusRoutelistRecord>? cached = _recordCache[key];
    if (cached != null) return cached;
    final ResultSet rows = database.select(
      'SELECT dest_location FROM ROUTELIST WHERE service_no = ?',
      <Object?>[key],
    );
    final List<CitybusRoutelistRecord> records = <CitybusRoutelistRecord>[];
    for (final Row row in rows) {
      final String? packed = _text(row['dest_location']);
      if (packed == null) continue;
      final CitybusRoutelistRecord? record = parseCitybusRoutelistRecord(
        packed,
      );
      if (record == null || record.company != 'CTB') continue;
      if (record.serviceNo != key) continue;
      records.add(record);
    }
    _recordCache[key] = records;
    return records;
  }

  String? _bestRecordRdv(RouteEntry route) {
    final List<CitybusRoutelistRecord> records = _records(route.route);
    final String? bound = route.boundFor(BusCompany.ctb);
    CitybusRoutelistRecord? best;
    double bestScore = -1;
    for (final CitybusRoutelistRecord record in records) {
      final double score = _recordScore(record, route, bound, 'zh');
      if (score > bestScore) {
        bestScore = score;
        best = record;
      }
    }
    return best?.rdv;
  }

  /// How well one direction of one route index fits the entry.
  ///
  /// [candidateStops] is that direction's own stops, not the index's whole run:
  /// an index holds both directions of a line one after the other, so scoring
  /// against the run makes a 23-stop direction of 14 answer half of 49 and lose
  /// to the 24-stop direction of another index — the picker then named 10409's
  /// 赤柱-bound run after `經赤柱村往赤柱炮台班次`, which is 10406's wording.
  /// [candidateStops] is what the entry was built from — [departuresFor] cuts a
  /// row into its own direction — so a departure fits its own row exactly.
  double _routeScore(
    RouteEntry route,
    List<String> currentStops,
    List<CitybusStopData> candidateStops,
    Map<String, Object?> row,
    String language,
  ) {
    final List<String> candidateIds = candidateStops
        .map((CitybusStopData stop) => stop.stopId)
        .toList(growable: false);
    final Set<String> currentSet = currentStops.toSet();
    final Set<String> candidateSet = candidateIds.toSet();
    final int common = currentSet.intersection(candidateSet).length;
    final int union = currentSet.union(candidateSet).length;
    final double overlap = union == 0 ? 0 : common / union;
    final bool exact = listEquals(currentStops, candidateIds);
    final String? currentBound = route.boundFor(BusCompany.ctb);
    final bool boundMatch =
        currentBound != null && currentBound == _text(row['BOUND']);
    final double originScore = _nameScore(
      route.orig.get(language),
      _text(row['WEB_ORIGIN']),
    );
    final double destinationScore = _nameScore(
      route.dest.get(language),
      _text(row['WEB_DESTIN']),
    );
    final double lengthPenalty = currentStops.isEmpty
        ? 0
        : (currentStops.length - candidateIds.length).abs() /
              currentStops.length;
    final double directionScore = destinationScore * 30 + originScore * 15;
    if (exact) {
      return 1000 + (boundMatch ? 100 : 0) + directionScore;
    }
    return overlap * 100 +
        (boundMatch ? 25 : 0) +
        directionScore -
        lengthPenalty * 10;
  }

  double _recordScore(
    CitybusRoutelistRecord record,
    RouteEntry route,
    String? bound,
    String language,
  ) {
    double score = 0;
    if (bound != null && record.bound == bound) score += 20;
    score += _nameScore(route.orig.get(language), record.origin) * 10;
    score += _nameScore(route.dest.get(language), record.destination) * 10;
    return score;
  }

  bool _preferRouteRow(
    Map<String, Object?> candidate,
    Map<String, Object?> existing,
    String? bound,
  ) {
    final bool candidateBound =
        bound != null && _text(candidate['BOUND']) == bound;
    final bool existingBound =
        bound != null && _text(existing['BOUND']) == bound;
    if (candidateBound != existingBound) return candidateBound;
    final bool candidateWeb = _text(candidate['WEB_SHOW']) == 'Y';
    final bool existingWeb = _text(existing['WEB_SHOW']) == 'Y';
    if (candidateWeb != existingWeb) return candidateWeb;
    return false;
  }
}

void prepareCitybusRoutelistDatabase(Database database) {
  try {
    database.execute(
      'CREATE INDEX IF NOT EXISTS citybus_route_service '
      'ON ROUTE(COMPANY_CODE, SERVICE_NO)',
    );
    database.execute(
      'CREATE INDEX IF NOT EXISTS citybus_routestop_service '
      'ON ROUTESTOP(COMPANY_CODE, SERVICE_NO, ROUTE_INDEX, BSA_SEQ)',
    );
    database.execute(
      'CREATE INDEX IF NOT EXISTS citybus_routelist_service '
      'ON ROUTELIST(service_no)',
    );
  } catch (error) {
    debugPrint('Unable to prepare Citybus routelist indexes: $error');
  }
}

class _Candidate {
  const _Candidate(this.row, this.stops, this.score);

  final Map<String, Object?> row;
  final List<CitybusStopData> stops;
  final double score;
}

Map<String, Object?> _rowMap(Row row) {
  final Map<String, Object?> result = <String, Object?>{};
  for (final String key in row.keys) {
    result[key] = row[key];
  }
  return result;
}

String? _text(Object? value) {
  final String text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}

/// Whether [stops] is [row]'s own run, the terminus repeated at the end counted
/// as the same run: 796P's `OI` entry carries its last stop twice.
bool _sameRun(List<String> stops, List<String> row) {
  return listEquals(_trimmedEnd(stops), _trimmedEnd(row));
}

List<String> _trimmedEnd(List<String> stops) {
  int end = stops.length;
  while (end > 1 && stops[end - 1] == stops[end - 2]) {
    end--;
  }
  return stops.sublist(0, end);
}

/// `ROUTE_RDV` uses a zero-padded route prefix (for example `0A28-LHP-1`),
/// while the remark endpoint expects the normal route number (`A28-LHP-1`).
String? _normaliseRdv(String? value, String routeNumber) {
  if (value == null) return null;
  final String route = routeNumber.trim().toUpperCase();
  String result = value.trim();
  if (route.isEmpty || result.toUpperCase().startsWith(route)) return result;
  while (result.startsWith('0') &&
      result.length > 1 &&
      !result.toUpperCase().startsWith(route)) {
    result = result.substring(1);
  }
  return result.isEmpty ? null : result;
}

String? _firstText(List<Object?> values) {
  for (final Object? value in values) {
    final String? text = _text(value);
    if (text != null) return text;
  }
  return null;
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}

double? _asDouble(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '');
}

double _nameScore(String? a, String? b) {
  final String left = _normaliseName(a);
  final String right = _normaliseName(b);
  if (left.isEmpty || right.isEmpty) return 0;
  if (left == right) return 1;
  if (left.contains(right) || right.contains(left)) return 0.8;
  final Set<String> leftWords = _words(a);
  final Set<String> rightWords = _words(b);
  if (leftWords.isEmpty || rightWords.isEmpty) return 0;
  final int common = leftWords.intersection(rightWords).length;
  final int union = leftWords.union(rightWords).length;
  return union == 0 ? 0 : common / union;
}

String _normaliseName(String? value) {
  return (value ?? '').toLowerCase().replaceAll(
    RegExp(r'[\s,，、·:：()（）\-–—_/]+'),
    '',
  );
}

Set<String> _words(String? value) {
  return (value ?? '')
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9\u4e00-\u9fff]+'), ' ')
      .split(' ')
      .where((String word) => word.isNotEmpty)
      .toSet();
}
