import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:hktransports/bus/citybus/citybus_routelist_reader.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:hktransports/dataStore/objectbox.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

/// What the bundled list says about the trip [departure] runs, where no entry
/// answers it stop for stop: the road it drives, and which trip of the number it is.
///
/// A row the list matches answers for itself and keeps its own entry. One it does
/// not still runs that direction's trip, and leaving both blank cost the page two
/// things: 20A towards 啟德郵輪碼頭 is 38 stops to Citybus and 37 to the list, so
/// its departures were drawn as the straight lines between their stops, and the
/// 沐安街 one — a 特別班次 to Citybus and `2` to the list — was read as the plain
/// trip and lost its 特別班 tag.
///
/// The entry sharing the most of the trip's stops names the road: `1000405` for the
/// plain run and `1000406` for the one through 沐安街. Which trip it is only where
/// one entry stands clear — 20A's inbound plain row sits on the plain entry and the
/// 沐安街 one alike, and naming it after either would tag the normal trip or drop
/// the tag from the one that is special.
({String? alignment, String? serviceType}) citybusRoadFor(
  CitybusDepartureData departure,
  Iterable<RouteEntry> bundled,
) {
  const ({String? alignment, String? serviceType}) none = (
    alignment: null,
    serviceType: null,
  );
  final String bound = departure.bound ?? '';
  final Set<String> stops = <String>{
    for (final CitybusStopData stop in departure.stops) stop.stopId,
  };
  if (stops.isEmpty) return none;
  RouteEntry? best;
  int bestShared = 0;
  int bestCount = 0;
  for (final RouteEntry entry in bundled) {
    final String? gtfsId = entry.gtfsId?.trim();
    if (gtfsId == null || gtfsId.isEmpty) continue;
    // A round trip's entry is not this direction's road.
    if ((entry.boundFor(BusCompany.ctb) ?? '') != bound) continue;
    final List<String> road = entry.stops[BusCompany.ctb] ?? const <String>[];
    final int shared = road.where(stops.contains).length;
    if (shared > bestShared) {
      best = entry;
      bestShared = shared;
      bestCount = 1;
    } else if (shared == bestShared && shared > 0) {
      bestCount++;
    }
  }
  // Less than half the trip in common is another trip's road.
  if (best == null || bestShared * 2 < stops.length) return none;
  return (
    alignment: best.gtfsId?.trim(),
    serviceType: bestCount == 1 ? best.serviceType : null,
  );
}

/// Whether Citybus' own list draws [route], rather than the list the app shows.
///
/// A number more than one company operates is drawn from the list of the company
/// its page leads with, which is the 九巴 one, and Citybus' own rows are not that
/// list: 101's 聯邦新樓, 卑路乍街 run is the first 33 of the 35 stops Citybus
/// gives that direction, so taking Citybus' answer made a 九巴 + 城巴 departure
/// read 城巴 alone, on Citybus' 35 stops, with the direction's other departures
/// nowhere to pick from. The same split drew 690 towards 中環 twice in the search
/// list — the 城巴 row of the number, and the 九巴 row beside it — so a jointly
/// operated number is not Citybus' to redraw anywhere.
bool citybusDrawsRow(RouteEntry route) {
  if (!route.companies.contains(BusCompany.ctb)) return false;
  return route.primaryCompany == BusCompany.ctb;
}

class CitybusRoutelistService {
  CitybusRoutelistService._();
  static final CitybusRoutelistService instance = CitybusRoutelistService._();

  /// The entries the bundled list carries for a number, set by [BusRepository].
  ///
  /// A page hands in only the printing it shows — 20A's 沐安街 trip is a printing
  /// of its own, so the plain direction's page never saw the entry that says `2` —
  /// and the trip a row is comes from the list's own entries. See [citybusRoadFor].
  Iterable<RouteEntry> Function(String number)? entriesProvider;

  static const Duration _timeout = Duration(seconds: 60);
  static const String _host = 'mobile.citybus.com.hk';
  static const String _downloadPath = '/api6/getroutelist_download_v3.php';
  static const String _updatedAtKey = 'citybus.routelist.updatedAt';
  static const List<String> _locales = <String>['0', '1'];
  static const Map<String, String> _headers = <String, String>{
    'User-Agent': 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)',
    'Accept': '*/*',
    'Referer': 'https://mobile.citybus.com.hk/',
  };

  final Map<String, Future<CitybusRoutelistReader?>> _readers =
      <String, Future<CitybusRoutelistReader?>>{};
  final Map<String, Future<String?>> _descriptionCache =
      <String, Future<String?>>{};
  Future<void>? _downloadFuture;

  DateTime? get storedUpdatedAt {
    final int? seconds = sp.getInt(_updatedAtKey);
    if (seconds == null || seconds <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  }

  Future<bool> get isDownloaded async {
    for (final String locale in _locales) {
      final File file = await _databaseFile(locale);
      if (!await _isSqliteFile(file)) return false;
    }
    return true;
  }

  Future<int> storedBytes() async {
    int total = 0;
    for (final String locale in _locales) {
      final File file = await _databaseFile(locale);
      if (await file.exists()) total += await file.length();
    }
    return total;
  }

  Future<void> ensureDownloaded({
    bool force = false,
    void Function(double? progress)? onProgress,
  }) {
    final Future<void>? running = _downloadFuture;
    if (running != null) return running;
    final Future<void> future = _ensureDownloaded(
      force: force,
      onProgress: onProgress,
    );
    _downloadFuture = future;
    return future.whenComplete(() {
      if (identical(_downloadFuture, future)) _downloadFuture = null;
    });
  }

  Future<CitybusRouteData?> routeData(RouteEntry route, String language) async {
    final CitybusRoutelistReader? reader = await _readerFor(language);
    return reader?.routeData(route, language);
  }

  /// The Citybus route [route] is, with its own stop sequence, or null when the
  /// source is off or has nothing for it.
  Future<CitybusRouteData?> routeFor(RouteEntry route, String language) async {
    if (!route.companies.contains(BusCompany.ctb)) return null;
    final CitybusRoutelistReader? reader = await _readerFor(language);
    return reader?.routeData(route, language);
  }

  /// The Citybus row [route] is, or null where its stops are only part of one.
  ///
  /// See [CitybusRoutelistReader.rowKeyFor]: 101's 聯邦新樓, 卑路乍街 departure is
  /// the first 33 of the 35 stops Citybus gives that direction, so it is a trip of
  /// its own and not row 10499.
  Future<String?> rowKeyFor(RouteEntry route, String language) async {
    if (!route.companies.contains(BusCompany.ctb)) return null;
    final CitybusRoutelistReader? reader = await _readerFor(language);
    return reader?.rowKeyFor(route, language);
  }

  /// The departures Citybus publishes for [route]'s number in its direction, as
  /// route entries the page can open.
  ///
  /// The bundled list lags: 14 runs west to 赤柱 seven ways and the list carries
  /// four, so the picker offered fewer than Citybus' own app. Each entry keeps
  /// the bundled entry's own slug, service type and alignment where one answers
  /// the same row, and is a fresh entry of its own where none does. The returned
  /// ``destination`` is Citybus' name for the whole direction.
  Future<({List<RouteEntry> routes, String? destination})> departuresFor(
    RouteEntry route,
    String language,
    Iterable<RouteEntry> bundled,
  ) async {
    const ({List<RouteEntry> routes, String? destination}) none = (
      routes: <RouteEntry>[],
      destination: null,
    );
    if (!citybusDrawsRow(route)) return none;
    final CitybusRoutelistReader? reader = await _readerFor(language);
    if (reader == null) return none;
    final CitybusRouteData? anchor = reader.routeData(route, language);
    if (anchor == null) return none;
    final String? bound = anchor.bound;
    final List<CitybusDepartureData> rows = <CitybusDepartureData>[
      for (final CitybusDepartureData departure in reader.departuresFor(
        route.route,
      ))
        // The direction is Citybus' own `BOUND`, not the name it gives that
        // direction: 14's outbound rows that come back carry `CDEST` 嘉亨灣 as
        // well, because that is where the line returns to, so reading the name
        // put 10409/O (`經赤柱村、赤柱炮台往赤柱廣場班次`) among the 嘉亨灣-bound
        // departures and offered eight where Citybus offers five. A database
        // stored before `CDEST` was there has the index to go by.
        if (bound == null || bound.isEmpty
            ? departure.routeIndex == anchor.routeIndex
            : departure.bound == bound)
          departure,
    ];
    if (rows.isEmpty) return none;
    // The direction's own name, as its rows agree on it: the row the page opened
    // can carry the way back's name — 14's 10409/O reads 嘉亨灣 on the 赤柱 run.
    final String? name = citybusDirectionName(rows) ?? anchor.destinationName;

    // Which bundled entry answers which Citybus row, so the entries keep the
    // slug the app already knows the row by. One entry per row, and the plain
    // one where the list carries two: 796P towards 尖沙咀東 is an `O` entry of 20
    // stops and an `OI` round trip of 21, numbered 2. Taking the `OI` entry's
    // service type for the row marked the page 特別班 while Citybus calls the row
    // 正常路線. The `OI` entry is still read — for the alignment it names, which
    // the plain one does not carry.
    final Map<String, RouteEntry> byRow = <String, RouteEntry>{};
    for (final RouteEntry entry in reader.uniqueDepartures(
      bundled.toList(growable: false),
      language,
    )) {
      final String? row = reader.rowKeyFor(entry, language);
      if (row == null) continue;
      byRow[row] = entry;
    }
    final String locale = language == 'en' ? 'en' : 'zh';
    final List<RouteEntry> entries = <RouteEntry>[];
    // Every printing of the number, not only the ones this page shows together: a
    // row is named by the entry of the list that matches it.
    final List<RouteEntry> listed = <RouteEntry>[
      ...bundled,
      ...?entriesProvider?.call(route.route),
    ];
    final Set<String> taken = <String>{};
    for (final CitybusDepartureData departure in rows) {
      final RouteEntry? source =
          byRow['${departure.routeIndex}|${departure.bound ?? ''}'];
      final RouteEntry entry = _entryFor(
        route,
        departure,
        source,
        // A row no entry answers still runs its direction's trip, and the page
        // needs the road it drives and the trip it is.
        source == null ? citybusRoadFor(departure, listed) : null,
      );
      // Two rows can be one entry, and the picker opens a departure by its key:
      // 14's 10405/O and 10409/O drive the same thirty stops and carry the same
      // wording, so the row already found answers for the second too and both
      // came back under the one key — the picker then offered that departure
      // twice, in one chip drawn as two lines.
      if (!taken.add(entry.key)) continue;
      entries.add(entry);
      // An entry built from a row answers that row's wording: the picker names
      // every departure of the number, and the rows of one direction can share
      // their stops — 14's 10409/O and 10889/O both drive the 赤柱 road, and 25's
      // 10438, 10439 and 10440 are one road under three timetables — so a row
      // found again by matching stops can be the neighbouring departure and
      // print its wording instead of its own.
      _descriptionCache['${entry.key}|$locale'] = Future<String?>.value(
        departure.specialDescription,
      );
    }
    return (routes: entries, destination: name);
  }

  /// [departure] as the route entry the page opens, [source] being the bundled
  /// entry answering the same row when there is one, and [road] what the list says
  /// about the trip where none answers it.
  RouteEntry _entryFor(
    RouteEntry route,
    CitybusDepartureData departure,
    RouteEntry? source,
    ({String? alignment, String? serviceType})? road,
  ) {
    final List<String> stopIds = <String>[
      for (final CitybusStopData stop in departure.stops) stop.stopId,
    ];
    final List<String> fares = <String>[];
    for (int index = 0; index < departure.stops.length - 1; index++) {
      final double? fare = departure.stops[index].adultFare;
      if (fare == null || fare <= 0) {
        fares.clear();
        break;
      }
      fares.add(_formatFare(fare));
    }
    final List<String>? usable = fares.length == stopIds.length - 1
        ? fares
        : null;
    final String bound = departure.bound ?? 'O';
    // Citybus names a direction in Chinese only, so that name serves both; the
    // English name is the bundled one where the row has an entry.
    final String? destination = departure.destination;
    return RouteEntry(
      key: source?.key ?? '${route.route}+ctb+${departure.routeIndex}+$bound',
      slug:
          source?.slug ??
          '${route.route.toLowerCase()}-ctb-'
              '${departure.routeIndex}${bound.toLowerCase()}',
      route: route.route,
      serviceType: source?.serviceType ?? road?.serviceType ?? '1',
      companies: <BusCompany>[BusCompany.ctb],
      orig:
          source?.orig ??
          Terminal(en: departure.origin ?? '', zh: departure.origin ?? ''),
      dest:
          source?.dest ??
          Terminal(en: destination ?? '', zh: destination ?? ''),
      stops: <BusCompany, List<String>>{
        ...?source?.stops,
        BusCompany.ctb: stopIds,
      },
      bound: <BusCompany, String>{BusCompany.ctb: bound},
      seq: stopIds.length,
      fares: usable,
      faresHoliday: usable,
      freq: source?.freq,
      jt: source?.jt,
      journeyTimes: source?.journeyTimes,
      gtfsId: source?.gtfsId ?? road?.alignment,
      nlbId: null,
    );
  }

  String _formatFare(double fare) {
    final String text = fare.toStringAsFixed(2);
    return text
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }

  /// [routes] with the entries Citybus does not publish as departures of their
  /// own taken out; see [CitybusRoutelistReader.uniqueDepartures].
  Future<List<RouteEntry>> uniqueDepartures(
    Iterable<RouteEntry> routes,
    String language,
  ) async {
    final List<RouteEntry> list = routes.toList(growable: false);
    final CitybusRoutelistReader? reader = await _readerFor(language);
    if (reader == null) return list;
    return reader.uniqueDepartures(list, language);
  }

  /// The trip's own wording for [route], or null when Citybus has none.
  ///
  /// A number's departures each carry the wording of the trip they run, and a
  /// plain departure can carry one too — `h1` on a weekday reads `平日經銅鑼灣`.
  /// The reader answers null for the normal route's own `正常路線`, so the words
  /// come back only when they describe something.
  Future<String?> specialDescription(RouteEntry route, String language) {
    if (!route.companies.contains(BusCompany.ctb)) {
      return Future<String?>.value(null);
    }
    final String locale = language == 'en' ? 'en' : 'zh';
    final String key = '${route.key}|$locale';
    return _descriptionCache.putIfAbsent(key, () async {
      final CitybusRouteData? data = await routeData(route, language);
      return data?.specialDescription;
    });
  }

  Future<CitybusStopData?> stopData(
    RouteEntry route,
    int stopIndex,
    String language,
  ) async {
    final CitybusRoutelistReader? reader = await _readerFor(language);
    return reader?.stopData(route, stopIndex, language);
  }

  Future<CitybusEtaArguments?> etaArguments(
    RouteEntry route,
    int stopIndex,
    String language,
  ) async {
    final CitybusRoutelistReader? reader = await _readerFor(language);
    return reader?.etaArguments(route, stopIndex, language);
  }

  Future<String?> routeName(RouteEntry route, String language) async {
    final CitybusRoutelistReader? reader = await _readerFor(language);
    return reader?.routeName(route, language);
  }

  Future<List<String>> remarkInfoKeys(RouteEntry route) async {
    final CitybusRoutelistReader? zh = await _readerFor('zh');
    final List<String> keys = zh?.remarkInfoKeys(route) ?? const <String>[];
    if (keys.isNotEmpty) return keys;
    final CitybusRoutelistReader? en = await _readerFor('en');
    return en?.remarkInfoKeys(route) ?? const <String>[];
  }

  Future<void> delete() async {
    await _closeReaders();
    _descriptionCache.clear();
    final Directory directory = await _directory();
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
    sp.setInt(_updatedAtKey, 0);
    await _deleteLegacyRouteNameCache();
  }

  Future<void> _ensureDownloaded({
    required bool force,
    void Function(double? progress)? onProgress,
  }) async {
    final Directory directory = await _directory();
    await _deleteLegacyRouteNameCache();
    if (!force && await isDownloaded) return;

    final List<File> zips = <File>[];
    final Map<String, File> pendingDatabases = <String, File>{};
    try {
      for (int index = 0; index < _locales.length; index++) {
        final String locale = _locales[index];
        final File zip = File('${directory.path}/routelist$locale.zip.tmp');
        zips.add(zip);
        await _downloadZip(
          locale,
          zip,
          onProgress: (double? fraction) {
            if (fraction == null) {
              onProgress?.call(null);
            } else {
              onProgress?.call((index + fraction) / _locales.length);
            }
          },
        );
        final Uint8List database = extractCitybusDatabaseBytes(
          await zip.readAsBytes(),
          locale,
        );
        final File pending = File('${directory.path}/routelist$locale.db.new');
        await pending.writeAsBytes(database, flush: true);
        final Database prepared = sqlite3.open(pending.path);
        try {
          prepareCitybusRoutelistDatabase(prepared);
        } finally {
          prepared.close();
        }
        pendingDatabases[locale] = pending;
      }

      await _closeReaders();
      _descriptionCache.clear();
      for (final String locale in _locales) {
        final File pending = pendingDatabases[locale]!;
        final File target = await _databaseFile(locale);
        if (await target.exists()) await target.delete();
        await pending.rename(target.path);
      }
      sp.setInt(_updatedAtKey, DateTime.now().millisecondsSinceEpoch ~/ 1000);
      onProgress?.call(1);
    } finally {
      for (final File zip in zips) {
        if (await zip.exists()) await zip.delete();
      }
      for (final File pending in pendingDatabases.values) {
        if (await pending.exists()) await pending.delete();
      }
    }
  }

  Future<void> _downloadZip(
    String locale,
    File target, {
    void Function(double? progress)? onProgress,
  }) async {
    final Uri uri = Uri.https(_host, _downloadPath, <String, String>{
      'l': locale,
    });
    final http.Client client = http.Client();
    try {
      final http.Request request = http.Request('GET', uri)
        ..headers.addAll(_headers);
      final http.StreamedResponse response = await client
          .send(request)
          .timeout(_timeout);
      if (response.statusCode != 200) {
        throw HttpException(
          'Citybus routelist download failed: ${response.statusCode}',
        );
      }
      final int? total = response.contentLength;
      final IOSink sink = target.openWrite();
      int received = 0;
      try {
        await for (final List<int> chunk in response.stream.timeout(
          const Duration(seconds: 90),
        )) {
          sink.add(chunk);
          received += chunk.length;
          if (total != null && total > 0) {
            onProgress?.call(received / total);
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (received == 0) {
        throw const FormatException('Citybus routelist download was empty');
      }
    } finally {
      client.close();
    }
  }

  Future<CitybusRoutelistReader?> _readerFor(String language) {
    final String locale = language == 'en' ? '1' : '0';
    return _readers.putIfAbsent(locale, () => _openReader(locale));
  }

  Future<CitybusRoutelistReader?> _openReader(String locale) async {
    final File file = await _databaseFile(locale);
    if (!await _isSqliteFile(file)) return null;
    try {
      final Database database = sqlite3.open(file.path);
      return CitybusRoutelistReader(database);
    } catch (error) {
      debugPrint('Unable to open Citybus routelist database: $error');
      return null;
    }
  }

  Future<void> _closeReaders() async {
    final List<MapEntry<String, Future<CitybusRoutelistReader?>>> readers =
        _readers.entries.toList(growable: false);
    _readers.clear();
    for (final MapEntry<String, Future<CitybusRoutelistReader?>> entry
        in readers) {
      try {
        final CitybusRoutelistReader? reader = await entry.value;
        reader?.dispose();
      } catch (error) {
        debugPrint('Unable to close Citybus routelist database: $error');
      }
    }
  }

  Future<Directory> _directory() async {
    final Directory support = await getApplicationSupportDirectory();
    final Directory directory = Directory(
      '${support.path}/hktransports/citybus',
    );
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  Future<File> _databaseFile(String locale) async {
    final Directory directory = await _directory();
    return File('${directory.path}/routelist$locale.db');
  }

  Future<void> _deleteLegacyRouteNameCache() async {
    try {
      final Directory support = await getApplicationSupportDirectory();
      final File legacy = File(
        '${support.path}/hktransports/cache/citybus_route_names.json',
      );
      if (await legacy.exists()) await legacy.delete();
    } catch (error) {
      debugPrint('Unable to delete legacy Citybus route name cache: $error');
    }
  }
}

/// Extracts and validates the SQLite database from a Citybus routelist ZIP.
Uint8List extractCitybusDatabaseBytes(List<int> zipBytes, String locale) {
  final Archive archive = ZipDecoder().decodeBytes(zipBytes, verify: true);
  final String expected = 'routelist$locale.db';
  ArchiveFile? databaseFile;
  for (final ArchiveFile file in archive.files) {
    if (!file.isFile) continue;
    final String name = file.name.split(RegExp(r'[/\\]')).last;
    if (name == expected) {
      databaseFile = file;
      break;
    }
  }
  if (databaseFile == null) {
    throw FormatException('Citybus routelist ZIP does not contain $expected');
  }
  final Uint8List? bytes = databaseFile.readBytes();
  if (bytes == null || !isCitybusDatabaseBytes(bytes)) {
    throw const FormatException('Citybus routelist database is invalid');
  }
  return bytes;
}

bool isCitybusDatabaseBytes(List<int> bytes) {
  const String header = 'SQLite format 3\u0000';
  if (bytes.length < header.length) return false;
  for (int index = 0; index < header.length; index++) {
    if (bytes[index] != header.codeUnitAt(index)) return false;
  }
  return true;
}

Future<bool> _isSqliteFile(File file) async {
  if (!await file.exists()) return false;
  if (await file.length() < 1024) return false;
  RandomAccessFile? reader;
  try {
    reader = await file.open();
    return isCitybusDatabaseBytes(await reader.read(16));
  } catch (error) {
    debugPrint('Unable to validate Citybus routelist database: $error');
    return false;
  } finally {
    await reader?.close();
  }
}
