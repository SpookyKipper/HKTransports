import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:hktransports/app/app_config.dart';
import 'package:hktransports/bus/data/nearby_routes.dart';
import 'package:hktransports/bus/kmb/kmb_route_list.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:hktransports/dataStore/objectbox.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

const String defaultKmbRouteDataCheckUrl =
    'https://kmb-m4.socif.co/kmb-ws/checkupdateapp.php?version=1.3.5';
const String _fallbackBaseLastUpdate = '20250509022620';
const String _lastUpdateKey = 'kmb.routeData.lastUpdate';
const String _updatedAtKey = 'kmb.routeData.updatedAt';
const String _downloadedSchemaKey = 'kmb.routeData.downloadedSchema';

const String _fullStopSchema = '''
CREATE TABLE IF NOT EXISTS kmb_routestopfile_ST (
  route_no TEXT, bound TEXT, stop_seq INTEGER, area TEXT,
  normal_fare REAL, air_cond_fare REAL,
  stop_loc1 TEXT, stop_loc2 TEXT, stop_loc3 TEXT, dummy TEXT,
  stop_loc_chi1 TEXT, stop_loc_chi2 TEXT, stop_loc_chi3 TEXT,
  stop_loc_cn1 TEXT, stop_loc_cn2 TEXT, stop_loc_cn3 TEXT,
  subarea TEXT, stop_name TEXT, stop_name_chi TEXT, stop_name_cn TEXT,
  district TEXT, service_type TEXT, lat TEXT, lng TEXT
)''';

const String _fullBoundSchema = '''
CREATE TABLE IF NOT EXISTS kmb_routeboundmaster_ST (
  route_no TEXT, bound_no INTEGER, origin TEXT,
  origin_chi TEXT, origin_cn TEXT, destination TEXT,
  destination_chi TEXT, destination_cn TEXT,
  wf_first_trip INTEGER, wf_last_trip INTEGER,
  hd_first_trip INTEGER, hd_last_trip INTEGER,
  sat_first_trip INTEGER, sat_last_trip INTEGER,
  service_type TEXT, service_type_desc_eng TEXT,
  service_type_desc_chi TEXT, service_type_desc_cn TEXT
)''';

const String _fullStopIndexes = '''
CREATE INDEX IF NOT EXISTS kmb_routestopfile_ST_idx
ON kmb_routestopfile_ST (route_no, bound, stop_seq, service_type);
CREATE INDEX IF NOT EXISTS kmb_routeboundmaster_ST_idx
ON kmb_routeboundmaster_ST (route_no, bound_no, service_type);
''';

/// The schema this app builds and reads, stamped into the slim file's
/// `user_version`.
///
/// 10 is the first that answers a route page on its own: it keeps the stop's
/// place in the app (`stop_id`), where it stands (`lat`, `lng`), what boarding
/// there costs (`normal_fare`, `air_cond_fare`) and the names KMB gives the
/// direction (`origin`, `destination`). KMB's own feed carries no stop id — it
/// numbers a stop by its sequence on a route — so `stop_id` is resolved against
/// the app's own stop list by coordinates when the slim file is built, which is
/// the one join between the two.
const int kmbRouteDataSchema = 10;

/// The slim stop table, which keeps the stop names as well as the address
/// lines, and the road the page draws from it.
///
/// KMB prints a code on the pole that appears nowhere else in the data the app
/// holds: `CHOI MING BUS TERMINUS` in the route-fare list, and the slim
/// database's `CHOI MING PUBLIC TRANSPORT` address line, carry no `TK915`. The
/// code is at the end of KMB's own `stop_name` (`CHOI MING BUS TERMINUS
/// (TK915)`), so the name is kept and read with `stopCodeInName`.
const String _slimStopSchema = '''
CREATE TABLE IF NOT EXISTS slim.kmb_stop (
  route_no TEXT NOT NULL, bound TEXT NOT NULL,
  stop_seq INTEGER NOT NULL, service_type TEXT NOT NULL,
  stop_loc1 TEXT, stop_loc2 TEXT, stop_loc3 TEXT,
  stop_loc_chi1 TEXT, stop_loc_chi2 TEXT, stop_loc_chi3 TEXT,
  stop_name TEXT, stop_name_chi TEXT,
  stop_id TEXT, lat TEXT, lng TEXT,
  normal_fare REAL, air_cond_fare REAL,
  PRIMARY KEY (route_no, bound, stop_seq, service_type)
)''';

const String _slimBoundSchema = '''
CREATE TABLE IF NOT EXISTS slim.kmb_bound (
  route_no TEXT NOT NULL, bound_no INTEGER NOT NULL,
  service_type TEXT NOT NULL,
  service_type_desc_eng TEXT, service_type_desc_chi TEXT,
  origin TEXT, origin_chi TEXT, destination TEXT, destination_chi TEXT,
  PRIMARY KEY (route_no, bound_no, service_type)
)''';

/// Whether the installed KMB database has to be downloaded again as a whole.
///
/// The slim file carries the app version code its schema belongs to in SQLite's
/// `user_version`, and appconfig's `schema` names the version the download url
/// is compatible with. A device holding a file from another version does not
/// take a delta onto a schema it does not know; it reads the url instead. Every
/// device that updated from 0.1.4 holds an unstamped file, so `0` against the
/// `8` of 0.2.0 downloads once.
///
/// [downloaded] is the schema this device last downloaded, which keeps a url
/// that arrives without a stamp from downloading on every check.
bool kmbDatabaseNeedsDownload({
  required int stored,
  required int schema,
  required int downloaded,
}) => schema > 0 && stored != schema && downloaded != schema;

class KmbRouteDataException implements Exception {
  const KmbRouteDataException(this.message);

  final String message;

  @override
  String toString() => message;
}

class KmbRouteDataService {
  KmbRouteDataService({http.Client? client, Directory? directory})
    : _client = client,
      _directoryOverride = directory;

  static final KmbRouteDataService instance = KmbRouteDataService();

  final http.Client? _client;
  final Directory? _directoryOverride;
  Future<void>? _updateFuture;
  Future<KmbRouteDataReader?>? _readerFuture;

  /// The app's own stops, as the coordinates a slim build resolves KMB's stops
  /// against. Set where the repository is built; a build that runs without it
  /// keeps no stop ids, and the pages read the bundled road instead.
  List<(double lat, double lng, String id)> Function()? stopsProvider;

  String? get storedLastUpdate {
    final String? value = sp.getString(_lastUpdateKey)?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  DateTime? get storedUpdatedAt {
    final int? seconds = sp.getInt(_updatedAtKey);
    return seconds == null || seconds <= 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  }

  /// The app version code the installed database's schema belongs to.
  ///
  /// 0 when there is no database, or one written before the stamp existed, which
  /// is every device that came up from 0.1.4.
  Future<int> storedSchema() async {
    final File file = await _databaseFile();
    if (!await file.exists() || await file.length() == 0) return 0;
    try {
      final Database db = sqlite3.open(file.path, mode: OpenMode.readOnly);
      try {
        return db.userVersion;
      } finally {
        db.close();
      }
    } catch (_) {
      return 0;
    }
  }

  Future<int> storedBytes() async {
    final File file = await _databaseFile();
    return await file.exists() ? file.length() : 0;
  }

  Future<bool> isDownloaded() async {
    final File file = await _databaseFile();
    if (!await file.exists() || await file.length() == 0) return false;
    try {
      final Database db = sqlite3.open(file.path, mode: OpenMode.readOnly);
      try {
        return db
            .select(
              "SELECT 1 FROM sqlite_master WHERE type='table' AND name='kmb_stop'",
            )
            .isNotEmpty;
      } finally {
        db.close();
      }
    } catch (_) {
      return false;
    }
  }

  Future<void> ensureDownloaded({
    required KmbRouteDataConfig? remote,
    bool force = false,
    void Function(double? progress)? onProgress,
  }) {
    final Future<void>? running = _updateFuture;
    if (running != null) return running;
    final Future<void> future = _ensureDownloaded(
      remote: remote,
      force: force,
      onProgress: onProgress,
    );
    _updateFuture = future;
    return future.whenComplete(() {
      if (identical(_updateFuture, future)) _updateFuture = null;
    });
  }

  Future<List<String>> stopLocations(
    RouteEntry route,
    int stopIndex,
    String language,
  ) async {
    final KmbRouteDataReader? reader = await _reader();
    return reader?.stopLocations(route, stopIndex, language) ??
        const <String>[];
  }

  Future<String?> serviceDescription(RouteEntry route, String language) async {
    final KmbRouteDataReader? reader = await _reader();
    return reader?.serviceDescription(route, language);
  }

  /// The wording of each trip [route] runs in this direction, by service type.
  Future<Map<int, String>?> serviceDescriptions(
    RouteEntry route,
    String language,
  ) async {
    final KmbRouteDataReader? reader = await _reader();
    return reader?.serviceDescriptions(route, language);
  }

  /// Stop position on the route -> the code KMB prints on the pole there.
  ///
  /// Null when the answer cannot come from the database, either because it is
  /// not downloaded or because it predates the stop names, so a caller knows to
  /// ask KMB instead of showing nothing.
  /// The road KMB drives for [route], read from the installed file, or null
  /// when it is not downloaded or does not carry the route.
  Future<KmbRouteRoad?> road(RouteEntry route) async {
    final KmbRouteDataReader? reader = await _reader();
    return reader?.road(route);
  }

  /// KMB's own routes, read from the installed file, or null when it is not
  /// downloaded or names none.
  Future<List<KmbRouteRow>?> routeRows() async {
    final KmbRouteDataReader? reader = await _reader();
    return reader?.routeRows();
  }

  Future<Map<int, String>?> stopCodes(RouteEntry route) async {
    final KmbRouteDataReader? reader = await _reader();
    return reader?.stopCodes(route);
  }

  Future<void> delete() async {
    await _closeReader();
    final Directory directory = await _directory();
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
    sp.removeString(_lastUpdateKey);
    sp.removeInt(_updatedAtKey);
    sp.removeInt(_downloadedSchemaKey);
  }

  Future<void> _ensureDownloaded({
    required KmbRouteDataConfig? remote,
    required bool force,
    required void Function(double? progress)? onProgress,
  }) async {
    final bool staleSchema = !force && await _schemaIsStale(remote);
    if (force || staleSchema) await delete();

    if (!await isDownloaded() || storedLastUpdate == null) {
      await _bootstrap(remote, onProgress);
    }
    await _checkAndUpdate(remote, onProgress);
  }

  /// Whether the file on disk was built for another schema.
  ///
  /// The schema is the app's own ([kmbRouteDataSchema]), not the one the remote
  /// config names: the shape of the slim file is what this binary reads, so a
  /// file of another shape is rebuilt whether or not the config has caught up.
  Future<bool> _schemaIsStale(KmbRouteDataConfig? remote) async {
    if (!await isDownloaded()) return false;
    return kmbDatabaseNeedsDownload(
      stored: await storedSchema(),
      schema: kmbRouteDataSchema,
      downloaded: sp.getInt(_downloadedSchemaKey) ?? 0,
    );
  }

  Future<void> _bootstrap(
    KmbRouteDataConfig? remote,
    void Function(double? progress)? onProgress,
  ) async {
    if (remote == null || !remote.isDownloadable) {
      throw const KmbRouteDataException('KMB route data URL is not configured');
    }

    final Directory directory = await _directory();
    final File base = File('${directory.path}/base.db.tmp');
    final File newSlim = File('${directory.path}/routedata.db.new');
    try {
      await _downloadFile(
        Uri.parse(remote.downloadUrl),
        base,
        onProgress: (double? value) =>
            onProgress?.call(value == null ? null : value * 0.72),
      );
      await _closeReader();
      if (await newSlim.exists()) await newSlim.delete();
      final List<(double lat, double lng, String id)> stops =
          stopsProvider?.call() ?? const <(double, double, String)>[];
      if (_isSlimDatabase(base.path)) {
        // A slim file downloaded before this schema is expanded back into the
        // full tables and rebuilt, so the columns it never kept stay empty
        // rather than costing the device its whole road. Those empty columns
        // are filled by the delta that follows.
        await _buildIncrementalSlimInIsolate(
          currentPath: base.path,
          fullPath: '${directory.path}/seed.db.tmp',
          newSlimPath: newSlim.path,
          deltaPath: '',
          schema: kmbRouteDataSchema,
          stops: stops,
        );
      } else {
        await _buildSlimFromBaseInIsolate(
          base.path,
          newSlim.path,
          schema: kmbRouteDataSchema,
          stops: stops,
        );
      }
      await _replaceDatabase(newSlim);
      final String baseline = remote.lastUpdate.isNotEmpty
          ? remote.lastUpdate
          : _fallbackBaseLastUpdate;
      _storeMetadata(baseline);
      _storeDownloadedSchema(kmbRouteDataSchema);
      onProgress?.call(0.78);
    } finally {
      if (await base.exists()) await base.delete();
      if (await newSlim.exists()) await newSlim.delete();
      final File seed = File('${directory.path}/seed.db.tmp');
      if (await seed.exists()) await seed.delete();
    }
  }

  Future<void> _checkAndUpdate(
    KmbRouteDataConfig? remote,
    void Function(double? progress)? onProgress,
  ) async {
    final String? lastUpdate = storedLastUpdate;
    if (lastUpdate == null) return;

    final Uri uri = _checkUri(remote, lastUpdate);
    final Map<String, dynamic> json = await _fetchJson(uri);
    final String serverLast = (json['lasttime'] ?? '').toString().trim();
    final String deltaUrl = (json['deltadataurl'] ?? '').toString().trim();

    if (deltaUrl.isEmpty) {
      if (serverLast.isNotEmpty) sp.setString(_lastUpdateKey, serverLast);
      onProgress?.call(1);
      return;
    }
    if (serverLast.isEmpty) {
      throw const KmbRouteDataException('KMB update has no lasttime');
    }

    final Directory directory = await _directory();
    final File delta = File('${directory.path}/update.xml.tmp');
    final File full = File('${directory.path}/working.db.tmp');
    final File newSlim = File('${directory.path}/routedata.db.new');
    try {
      await _downloadFile(
        Uri.parse(deltaUrl),
        delta,
        onProgress: (double? value) =>
            onProgress?.call(value == null ? null : 0.78 + value * 0.17),
      );
      await _closeReader();
      if (await full.exists()) await full.delete();
      if (await newSlim.exists()) await newSlim.delete();
      final File current = await _databaseFile();
      await _buildIncrementalSlimInIsolate(
        currentPath: current.path,
        fullPath: full.path,
        newSlimPath: newSlim.path,
        deltaPath: delta.path,
        schema: kmbRouteDataSchema,
        stops: stopsProvider?.call() ?? const <(double, double, String)>[],
      );
      await _replaceDatabase(newSlim);
      _storeMetadata(serverLast);
      onProgress?.call(1);
    } finally {
      if (await delta.exists()) await delta.delete();
      if (await full.exists()) await full.delete();
      if (await newSlim.exists()) await newSlim.delete();
    }
  }

  Uri _checkUri(KmbRouteDataConfig? remote, String lastUpdate) {
    final String configured = remote?.checkUpdateUrl.trim() ?? '';
    final String base = configured.isEmpty
        ? defaultKmbRouteDataCheckUrl
        : configured;
    final Uri uri = Uri.parse(base);
    final Map<String, String> params = <String, String>{
      ...uri.queryParameters,
      'lastupdate': lastUpdate,
    };
    if (!params.containsKey('version')) params['version'] = '1.3.5';
    return uri.replace(queryParameters: params);
  }

  Future<Map<String, dynamic>> _fetchJson(Uri uri) async {
    final http.Client client = _client ?? http.Client();
    try {
      final http.Response response = await client
          .get(
            uri,
            headers: const <String, String>{'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw KmbRouteDataException(
          'KMB update check failed (${response.statusCode})',
        );
      }
      final Object? decoded = jsonDecode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
      if (decoded is! Map<String, dynamic>) {
        throw const KmbRouteDataException(
          'KMB update check returned invalid JSON',
        );
      }
      return decoded;
    } finally {
      if (_client == null) client.close();
    }
  }

  Future<void> _downloadFile(
    Uri uri,
    File target, {
    void Function(double? progress)? onProgress,
  }) async {
    final http.Client client = _client ?? http.Client();
    try {
      final http.Request request = http.Request('GET', uri)
        ..headers['User-Agent'] = 'HKTransports'
        ..headers['Accept'] = '*/*';
      final http.StreamedResponse response = await client
          .send(request)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw KmbRouteDataException(
          'KMB data download failed (${response.statusCode})',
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
        throw const KmbRouteDataException('Downloaded KMB data was empty');
      }
    } finally {
      if (_client == null) client.close();
    }
  }

  Future<void> _replaceDatabase(File newSlim) async {
    await _closeReader();
    final File target = await _databaseFile();
    if (await target.exists()) await target.delete();
    await newSlim.rename(target.path);
  }

  void _storeMetadata(String lastUpdate) {
    final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    sp.setString(_lastUpdateKey, lastUpdate);
    sp.setInt(_updatedAtKey, now);
  }

  /// Remembers the schema this device downloaded, so a url that arrives without
  /// a stamp is not downloaded again on every check.
  void _storeDownloadedSchema(int schema) {
    if (schema <= 0) return;
    sp.setInt(_downloadedSchemaKey, schema);
  }

  Future<KmbRouteDataReader?> _reader() async {
    final Future<KmbRouteDataReader?>? cached = _readerFuture;
    if (cached != null) return cached;
    if (!await isDownloaded()) return null;
    try {
      final File file = await _databaseFile();
      final KmbRouteDataReader reader = KmbRouteDataReader(
        sqlite3.open(file.path, mode: OpenMode.readOnly),
      );
      final Future<KmbRouteDataReader?> future =
          Future<KmbRouteDataReader?>.value(reader);
      _readerFuture = future;
      return reader;
    } catch (error) {
      debugPrint('Unable to open KMB route data: $error');
      return null;
    }
  }

  Future<void> _closeReader() async {
    final Future<KmbRouteDataReader?>? future = _readerFuture;
    _readerFuture = null;
    if (future == null) return;
    try {
      final KmbRouteDataReader? reader = await future;
      reader?.dispose();
    } catch (_) {}
  }

  Future<Directory> _directory() async {
    final Directory base =
        _directoryOverride ?? await getApplicationSupportDirectory();
    final Directory directory = Directory('${base.path}/hktransports/kmb');
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  Future<File> _databaseFile() async {
    final Directory directory = await _directory();
    return File('${directory.path}/routedata.db');
  }
}

/// One stop of a route as KMB's own data describes it.
class KmbRouteStop {
  const KmbRouteStop({
    required this.seq,
    required this.stopId,
    required this.nameEn,
    required this.nameZh,
    required this.code,
    required this.lat,
    required this.lng,
    required this.fare,
  });

  final int seq;

  /// The app's own id for the stop standing here, or null when the app holds no
  /// stop at these coordinates.
  final String? stopId;

  final String nameEn;
  final String nameZh;
  final String? code;
  final double? lat;
  final double? lng;

  /// What KMB charges from this stop, or null where it charges nothing (the
  /// terminus) or the file predates the fares.
  final String? fare;
}

/// A route's own road and the names KMB gives its direction.
class KmbRouteRoad {
  const KmbRouteRoad({
    required this.orig,
    required this.dest,
    required this.stops,
  });

  final Terminal orig;
  final Terminal dest;
  final List<KmbRouteStop> stops;
}

/// Whether [road] is the road [bundled] names, [stopAt] answering an app stop by
/// its id.
///
/// The ids cannot answer it. The app's stop list holds two ids at one pole — the
/// same name at the same coordinates, twice over — and the slim build keeps
/// whichever one it reads last, so 290A's inbound road comes back with another id
/// at three of its forty-two stops although every one of them stands exactly
/// where the bundled list puts it. Read as another road, the page threw the
/// bundled entry away and with it the `gtfsId` its alignment is drawn by, and 1319
/// of KMB's 1590 directions were left joining their stops with straight lines.
///
/// Two stops are the same stop when they stand at the same coordinates, within the
/// distance the join that named the id itself allows.
bool kmbRoadMatches({
  required List<KmbRouteStop> road,
  required List<String> bundled,
  required StopEntry? Function(String id) stopAt,
}) {
  if (road.length != bundled.length) return false;
  for (int index = 0; index < road.length; index++) {
    final KmbRouteStop stop = road[index];
    final String id = bundled[index];
    if (stop.stopId == id) continue;
    final StopEntry? appStop = stopAt(id);
    final double? lat = stop.lat;
    final double? lng = stop.lng;
    if (appStop == null || lat == null || lng == null) return false;
    if (distanceMetersBetween(appStop.lat, appStop.lng, lat, lng) >
        _samePoleMeters) {
      return false;
    }
  }
  return true;
}

/// The reach of [_StopIndex], the join that names a stop's id: two stops within
/// it stand at one pole and are the same stop to the page.
const double _samePoleMeters = 30;

class KmbRouteDataReader {
  KmbRouteDataReader(this._database);

  final Database _database;
  Set<String>? _stopColumns;

  /// Stop position on the route -> the code KMB prints on the pole there.
  ///
  /// Null when the installed database has no `stop_name` column, which is a
  /// database built before the slim table kept the names: it cannot answer at
  /// all, and that is not the same as a route whose stops carry no code. KMB
  /// truncates a long name and drops the code with it, so an empty map is a
  /// real answer.
  Map<int, String>? stopCodes(RouteEntry route) {
    final int? bound = _kmbBound(route.boundFor(BusCompany.kmb));
    if (bound == null || !route.companies.contains(BusCompany.kmb)) {
      return const <int, String>{};
    }
    final Set<String> columns = _stopColumns ??= _database
        .select('PRAGMA table_info(kmb_stop)')
        .map((Row row) => row['name'].toString())
        .toSet();
    if (!columns.contains('stop_name')) return null;

    final int stopCount = route.primaryStops.length;
    final ResultSet rows = _database.select(
      '''
      SELECT stop_seq, stop_name, stop_name_chi
      FROM kmb_stop
      WHERE route_no = ? AND bound = ? AND service_type = ?
      ''',
      <Object?>[
        route.route.trim().toUpperCase(),
        bound.toString(),
        _kmbServiceType(route.serviceType),
      ],
    );
    final Map<int, String> codes = <int, String>{};
    for (final Row row in rows) {
      final int? seq = int.tryParse(_text(row['stop_seq']));
      if (seq == null) continue;
      final int index = seq == kmbTerminusSeq ? stopCount - 1 : seq;
      if (index < 0 || index >= stopCount) continue;
      final String? code =
          stopCodeInName(_text(row['stop_name'])) ??
          stopCodeInName(_text(row['stop_name_chi']));
      if (code == null) continue;
      codes[index] = code;
    }
    return codes;
  }

  List<String> stopLocations(RouteEntry route, int stopIndex, String language) {
    final int? bound = _kmbBound(route.boundFor(BusCompany.kmb));
    if (bound == null || !route.companies.contains(BusCompany.kmb)) {
      return const <String>[];
    }
    final ResultSet rows = _database.select(
      '''
      SELECT stop_loc1, stop_loc2, stop_loc3,
             stop_loc_chi1, stop_loc_chi2, stop_loc_chi3
      FROM kmb_stop
      WHERE route_no = ? AND bound = ? AND stop_seq = ? AND service_type = ?
      LIMIT 1
      ''',
      <Object?>[
        route.route.trim().toUpperCase(),
        bound.toString(),
        stopIndex,
        _kmbServiceType(route.serviceType),
      ],
    );
    if (rows.isEmpty) return const <String>[];
    final Row row = rows.first;
    final bool english = language == 'en';
    final List<String> values = english
        ? <String>[
            _text(row['stop_loc1']),
            _text(row['stop_loc2']),
            _text(row['stop_loc3']),
          ]
        : <String>[
            _text(row['stop_loc_chi1']),
            _text(row['stop_loc_chi2']),
            _text(row['stop_loc_chi3']),
          ];
    return values.where((String value) => value.isNotEmpty).toList();
  }

  /// The road KMB drives for [route], or null when the database has none.
  ///
  /// This is the whole page's worth of route data with no request behind it:
  /// the direction's own names, and every stop in order with the id the app
  /// holds it by, the code on the pole and what boarding there costs. A stop
  /// the app's stop list does not answer for keeps a null [KmbRouteStop.stopId]
  /// and is placed by its coordinates.
  KmbRouteRoad? road(RouteEntry route) {
    final int? bound = _kmbBound(route.boundFor(BusCompany.kmb));
    if (bound == null || !route.companies.contains(BusCompany.kmb)) return null;
    final String number = route.route.trim().toUpperCase();
    final String serviceType = _kmbServiceType(route.serviceType);
    final ResultSet rows = _database.select(
      '''
      SELECT stop_seq, stop_id, stop_name, stop_name_chi, lat, lng,
             normal_fare, air_cond_fare
      FROM kmb_stop
      WHERE route_no = ? AND bound = ? AND service_type = ?
      ORDER BY stop_seq
      ''',
      <Object?>[number, bound.toString(), serviceType],
    );
    if (rows.isEmpty) return null;
    final List<KmbRouteStop> stops = <KmbRouteStop>[];
    for (final Row row in rows) {
      final double? lat = double.tryParse(_text(row['lat']));
      final double? lng = double.tryParse(_text(row['lng']));
      final String nameEn = _text(row['stop_name']);
      final String nameZh = _text(row['stop_name_chi']);
      stops.add(
        KmbRouteStop(
          seq: int.tryParse(_text(row['stop_seq'])) ?? stops.length,
          stopId: _emptyToNull(_text(row['stop_id'])),
          nameEn: nameEn,
          nameZh: nameZh,
          code: stopCodeInName(nameEn) ?? stopCodeInName(nameZh),
          lat: lat,
          lng: lng,
          fare: _kmbFare(row['normal_fare']) ?? _kmbFare(row['air_cond_fare']),
        ),
      );
    }
    final ResultSet names = _database.select(
      '''
      SELECT origin, origin_chi, destination, destination_chi
      FROM kmb_bound
      WHERE route_no = ? AND bound_no = ? AND service_type = ?
      LIMIT 1
      ''',
      <Object?>[number, bound, serviceType],
    );
    final Row? name = names.isEmpty ? null : names.first;
    final Terminal orig = Terminal(
      en: _text(name?['origin']),
      zh: _text(name?['origin_chi']),
    );
    final Terminal dest = Terminal(
      en: _text(name?['destination']),
      zh: _text(name?['destination_chi']),
    );
    return KmbRouteRoad(
      orig: orig.en.isEmpty && orig.zh.isEmpty ? route.orig : orig,
      dest: dest.en.isEmpty && dest.zh.isEmpty ? route.dest : dest,
      stops: stops,
    );
  }

  /// KMB's own routes, as the search list draws them, or null when the database
  /// names none.
  ///
  /// A file built before the direction names were kept names none, and the list
  /// keeps the bundled rows rather than blank ones.
  List<KmbRouteRow>? routeRows() {
    final ResultSet rows = _database.select('''
      SELECT route_no, bound_no, service_type, origin, origin_chi,
             destination, destination_chi
      FROM kmb_bound
      WHERE bound_no IN (1, 2)
      ORDER BY route_no
      ''');
    final List<KmbRouteRow> list = <KmbRouteRow>[];
    for (final Row row in rows) {
      final String originEn = _text(row['origin']);
      final String originZh = _text(row['origin_chi']);
      final String destEn = _text(row['destination']);
      final String destZh = _text(row['destination_chi']);
      if (originEn.isEmpty && originZh.isEmpty) continue;
      if (destEn.isEmpty && destZh.isEmpty) continue;
      final String bound = _text(row['bound_no']) == '2' ? 'I' : 'O';
      list.add(
        KmbRouteRow(
          route: _text(row['route_no']).toUpperCase(),
          bound: bound,
          serviceType: _text(
            row['service_type'],
          ).replaceFirst(RegExp(r'^0+(?=\d)'), ''),
          orig: Terminal(en: originEn, zh: originZh),
          dest: Terminal(en: destEn, zh: destZh),
        ),
      );
    }
    return list.isEmpty ? null : list;
  }

  String? serviceDescription(RouteEntry route, String language) {
    final int? bound = _kmbBound(route.boundFor(BusCompany.kmb));
    if (bound == null || !route.companies.contains(BusCompany.kmb)) {
      return null;
    }
    final ResultSet rows = _database.select(
      '''
      SELECT service_type_desc_eng, service_type_desc_chi
      FROM kmb_bound
      WHERE route_no = ? AND bound_no = ? AND service_type = ?
      LIMIT 1
      ''',
      <Object?>[
        route.route.trim().toUpperCase(),
        bound,
        _kmbServiceType(route.serviceType),
      ],
    );
    if (rows.isEmpty) return null;
    final Row row = rows.first;
    return _tripWording(
      _text(row['service_type_desc_eng']),
      _text(row['service_type_desc_chi']),
      language,
    );
  }

  /// The wording KMB gives each of [route]'s trips in this direction, by the
  /// service type that the arrival board reports a row's bus as.
  ///
  /// B10 towards 皇崗口岸 runs three of them: `01` says nothing, `02` reads
  /// `由青衣站開出` and `04` reads `不經青衣`, and the board stamps every row with
  /// the type of the bus serving it. The page's own trip is already named above
  /// the list, so this is what lets a row say which other trip its bus is on.
  Map<int, String>? serviceDescriptions(RouteEntry route, String language) {
    final int? bound = _kmbBound(route.boundFor(BusCompany.kmb));
    if (bound == null || !route.companies.contains(BusCompany.kmb)) {
      return null;
    }
    final ResultSet rows = _database.select(
      '''
      SELECT service_type, service_type_desc_eng, service_type_desc_chi
      FROM kmb_bound
      WHERE route_no = ? AND bound_no = ?
      ''',
      <Object?>[route.route.trim().toUpperCase(), bound],
    );
    final Map<int, String> descriptions = <int, String>{};
    for (final Row row in rows) {
      final int? serviceType = int.tryParse(_text(row['service_type']));
      if (serviceType == null) continue;
      final String? wording = _tripWording(
        _text(row['service_type_desc_eng']),
        _text(row['service_type_desc_chi']),
        language,
      );
      if (wording == null) continue;
      descriptions[serviceType] = wording;
    }
    return descriptions.isEmpty ? null : descriptions;
  }

  void dispose() => _database.close();
}

/// One trip's own wording in the language being read.
///
/// KMB's words, without the brackets some of its rows carry (`(不經青衣)`).
/// A wording it writes in English only is not put on a Chinese page: 63 of its
/// rows describe a trip in English and have nothing beside it — 41A's and
/// X42C's plain trip read `Express`, 8P's and 110's read `Circular`, 102P's read
/// `Peak Special` — and that string on a page written in Chinese reads as a
/// fault rather than as the operator's own wording. The English page still takes
/// the Chinese name where that is the only one KMB wrote: PB1's trips are
/// `Normal` in English against 星期六日及公眾假期, and nothing else names them.
String? _tripWording(String english, String chinese, String language) {
  final String englishText = _stripDescriptionBrackets(english);
  final String chineseText = _stripDescriptionBrackets(chinese);
  if (language == 'en') {
    if (!_isNormalDescription(englishText)) return englishText;
    return _isNormalDescription(chineseText) ? null : chineseText;
  }
  if (_isNormalDescription(chineseText)) return null;
  // A trip with nothing written beside it in Chinese keeps that: an English
  // word here would read as a fault.
  return chineseText;
}

String? _emptyToNull(String value) =>
    value.trim().isEmpty ? null : value.trim();

/// A fare column as the app writes it: `5.8`, `15.7`, and `8` for a whole
/// dollar. Null for nothing, which is what KMB reports at a stop it charges
/// nothing at.
String? _kmbFare(Object? value) {
  final double? fare = double.tryParse(_text(value));
  if (fare == null || fare <= 0) return null;
  return fare
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

int? _kmbBound(String? value) {
  switch (value?.trim().toUpperCase()) {
    case 'O':
    case '1':
      return 1;
    case 'I':
    case '2':
      return 2;
    default:
      return null;
  }
}

String _kmbServiceType(String value) {
  final String trimmed = value.trim();
  return trimmed.isEmpty ? '01' : trimmed.padLeft(2, '0');
}

String _text(Object? value) => value?.toString().trim() ?? '';

String _stripDescriptionBrackets(String value) {
  String text = value.trim();
  final RegExpMatch? outer = RegExp(
    r'^[（(\[【]\s*(.*?)\s*[）)\]】]$',
  ).firstMatch(text);
  if (outer != null) text = outer.group(1) ?? text;
  text = text.replaceAll(RegExp(r'[（）()\[\]【】]'), ' ');
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

bool _isNormalDescription(String value) {
  final String text = value.trim().toLowerCase();
  return text.isEmpty ||
      text == 'normal' ||
      text == 'normal route' ||
      text == '正常' ||
      text == '正常路線';
}

bool _isSlimDatabase(String path) {
  try {
    final Database db = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      final Set<String> tables = db
          .select("SELECT name FROM sqlite_master WHERE type='table'")
          .map((Row row) => row['name'].toString())
          .toSet();
      if (!tables.contains('kmb_stop') || !tables.contains('kmb_bound')) {
        return false;
      }
      final Set<String> stopColumns = _columns(db, 'kmb_stop');
      final Set<String> boundColumns = _columns(db, 'kmb_bound');
      return <String>{
            'route_no',
            'bound',
            'stop_seq',
            'service_type',
            'stop_loc1',
            'stop_loc2',
            'stop_loc3',
            'stop_loc_chi1',
            'stop_loc_chi2',
            'stop_loc_chi3',
          }.every(stopColumns.contains) &&
          <String>{
            'route_no',
            'bound_no',
            'service_type',
            'service_type_desc_eng',
            'service_type_desc_chi',
          }.every(boundColumns.contains);
    } finally {
      db.close();
    }
  } catch (_) {
    return false;
  }
}

Set<String> _columns(Database db, String table) {
  return db
      .select('PRAGMA table_info($table)')
      .map((Row row) => row['name'].toString())
      .toSet();
}

Future<void> _buildSlimFromBaseInIsolate(
  String basePath,
  String slimPath, {
  required int schema,
  required List<(double lat, double lng, String id)> stops,
}) {
  return Isolate.run(
    () => _buildSlimFromBase(basePath, slimPath, schema: schema, stops: stops),
  );
}

Future<void> _buildIncrementalSlimInIsolate({
  required String currentPath,
  required String fullPath,
  required String newSlimPath,
  required String deltaPath,
  required int schema,
  required List<(double lat, double lng, String id)> stops,
}) {
  return Isolate.run(
    () => _buildIncrementalSlim(
      currentPath: currentPath,
      fullPath: fullPath,
      newSlimPath: newSlimPath,
      deltaPath: deltaPath,
      schema: schema,
      stops: stops,
    ),
  );
}

Future<void> _buildSlimFromBase(
  String basePath,
  String slimPath, {
  required int schema,
  required List<(double lat, double lng, String id)> stops,
}) async {
  final Database base = sqlite3.open(basePath);
  try {
    final bool valid = base
        .select(
          "SELECT 1 FROM sqlite_master WHERE type='table' AND name='kmb_routestopfile_ST'",
        )
        .isNotEmpty;
    if (!valid) {
      throw const KmbRouteDataException('KMB base database has no route table');
    }
    _createSlimDatabase(base, slimPath, schema, stops);
  } finally {
    base.close();
  }
}

Future<void> _buildIncrementalSlim({
  required String currentPath,
  required String fullPath,
  required String newSlimPath,
  required String deltaPath,
  required int schema,
  required List<(double lat, double lng, String id)> stops,
}) async {
  final Database full = sqlite3.open(fullPath);
  try {
    full.execute(_fullStopSchema);
    full.execute(_fullBoundSchema);
    full.execute('ATTACH DATABASE ? AS old', <Object?>[currentPath]);
    // A slim database downloaded under an older schema lacks the columns that
    // were added since, and its delta updates never bring them: those arrive
    // with the next full download. Reading the columns first keeps the update
    // working instead of failing on a missing one, and leaves what the file
    // never kept empty rather than filling it with a made-up answer.
    final Set<String> stopColumns = full
        .select('PRAGMA old.table_info(kmb_stop)')
        .map((Row row) => row['name'].toString())
        .toSet();
    final Set<String> boundColumns = full
        .select('PRAGMA old.table_info(kmb_bound)')
        .map((Row row) => row['name'].toString())
        .toSet();
    String kept(String column, String fallback) =>
        stopColumns.contains(column) ? column : '$fallback AS $column';
    String keptBound(String column) =>
        boundColumns.contains(column) ? column : "'' AS $column";
    full.execute('''
      INSERT INTO kmb_routestopfile_ST
        (route_no, bound, stop_seq, service_type, stop_loc1, stop_loc2,
         stop_loc3, stop_loc_chi1, stop_loc_chi2, stop_loc_chi3,
         stop_name, stop_name_chi, lat, lng, normal_fare, air_cond_fare)
      SELECT route_no, bound, stop_seq, service_type, stop_loc1, stop_loc2,
             stop_loc3, stop_loc_chi1, stop_loc_chi2, stop_loc_chi3,
             ${kept('stop_name', "''")}, ${kept('stop_name_chi', "''")},
             ${kept('lat', "''")}, ${kept('lng', "''")},
             ${kept('normal_fare', '0')}, ${kept('air_cond_fare', '0')}
      FROM old.kmb_stop
      ''');
    full.execute('''
      INSERT INTO kmb_routeboundmaster_ST
        (route_no, bound_no, service_type, service_type_desc_eng,
         service_type_desc_chi, origin, origin_chi, destination,
         destination_chi)
      SELECT route_no, bound_no, service_type, service_type_desc_eng,
             service_type_desc_chi, ${keptBound('origin')},
             ${keptBound('origin_chi')}, ${keptBound('destination')},
             ${keptBound('destination_chi')}
      FROM old.kmb_bound
      ''');
    full.execute('DETACH DATABASE old');
    full.execute(_fullStopIndexes);
    if (deltaPath.isNotEmpty) await _applyDelta(full, deltaPath);
    _createSlimDatabase(full, newSlimPath, schema, stops);
  } finally {
    full.close();
  }
}

/// Writes the slim database, stamped with the schema it belongs to.
///
/// The stamp travels with the file so a device can tell an older one from a
/// newer one without a second source of truth, and a file rebuilt here from a
/// delta keeps the stamp of the schema that defines its shape.
///
/// [stops] is the app's own stop list, which is the only place a stop id exists:
/// a KMB row names a stop by its sequence and coordinates, so the id is taken
/// from the stop standing at those coordinates. A row no stop answers for keeps
/// no id, and the page reads that road from the bundled list instead.
void _createSlimDatabase(
  Database source,
  String slimPath,
  int schema,
  List<(double lat, double lng, String id)> stops,
) {
  final File slimFile = File(slimPath);
  if (slimFile.existsSync()) slimFile.deleteSync();
  source.execute('ATTACH DATABASE ? AS slim', <Object?>[slimPath]);
  try {
    source.execute(_slimStopSchema);
    source.execute(_slimBoundSchema);
    source.execute('BEGIN IMMEDIATE');
    try {
      final _StopIndex index = _StopIndex(stops);
      final ResultSet rows = source.select('''
        SELECT route_no, bound, stop_seq, service_type, stop_loc1, stop_loc2,
               stop_loc3, stop_loc_chi1, stop_loc_chi2, stop_loc_chi3,
               stop_name, stop_name_chi, lat, lng, normal_fare, air_cond_fare
        FROM main.kmb_routestopfile_ST
        ''');
      final PreparedStatement insert = source.prepare('''
        INSERT OR REPLACE INTO slim.kmb_stop
          (route_no, bound, stop_seq, service_type, stop_loc1, stop_loc2,
           stop_loc3, stop_loc_chi1, stop_loc_chi2, stop_loc_chi3,
           stop_name, stop_name_chi, stop_id, lat, lng,
           normal_fare, air_cond_fare)
        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        ''');
      try {
        for (final Row row in rows) {
          final String lat = _text(row['lat']);
          final String lng = _text(row['lng']);
          insert.execute(<Object?>[
            row['route_no'],
            row['bound'],
            row['stop_seq'],
            row['service_type'],
            row['stop_loc1'],
            row['stop_loc2'],
            row['stop_loc3'],
            row['stop_loc_chi1'],
            row['stop_loc_chi2'],
            row['stop_loc_chi3'],
            row['stop_name'],
            row['stop_name_chi'],
            index.idAt(lat, lng),
            lat,
            lng,
            row['normal_fare'],
            row['air_cond_fare'],
          ]);
        }
      } finally {
        insert.close();
      }
      source.execute('''
        INSERT OR REPLACE INTO slim.kmb_bound
          (route_no, bound_no, service_type, service_type_desc_eng,
           service_type_desc_chi, origin, origin_chi, destination,
           destination_chi)
        SELECT route_no, bound_no, service_type, service_type_desc_eng,
               service_type_desc_chi, origin, origin_chi, destination,
               destination_chi
        FROM main.kmb_routeboundmaster_ST
        ''');
      source.execute('COMMIT');
    } catch (_) {
      try {
        source.execute('ROLLBACK');
      } catch (_) {}
      rethrow;
    }
  } finally {
    if (schema > 0) source.execute('PRAGMA slim.user_version = $schema');
    source.execute('DETACH DATABASE slim');
  }
  final Database slim = sqlite3.open(slimPath);
  try {
    slim.execute('VACUUM');
  } finally {
    slim.close();
  }
}

/// The app's stops, on a grid coarse enough to look in a few cells.
///
/// KMB's route data and the app's stop list describe the same poles, so a KMB
/// stop is the app stop standing at its coordinates: the nearest one within
/// [_radius], which covers the platforms of one cluster without reaching the
/// stop next along the road.
class _StopIndex {
  _StopIndex(List<(double lat, double lng, String id)> stops) {
    for (final (double lat, double lng, String id) in stops) {
      if (lat == 0 || lng == 0) continue;
      _cells
          .putIfAbsent(
            _key(lat, lng),
            () => <(double lat, double lng, String id)>[],
          )
          .add((lat, lng, id));
    }
  }

  static const double _radius = 30;

  final Map<String, List<(double, double, String)>> _cells =
      <String, List<(double, double, String)>>{};

  /// The app's stop standing at [lat], [lng], or null when none does.
  String? idAt(String lat, String lng) {
    final double? latitude = double.tryParse(lat.trim());
    final double? longitude = double.tryParse(lng.trim());
    if (latitude == null || longitude == null) return null;
    String? best;
    double bestDistance = _radius;
    for (int dLat = -1; dLat <= 1; dLat++) {
      for (int dLng = -1; dLng <= 1; dLng++) {
        final List<(double, double, String)>? cell =
            _cells[_key(latitude + dLat * _cell, longitude + dLng * _cell)];
        if (cell == null) continue;
        for (final (double stopLat, double stopLng, String id) in cell) {
          final double distance = distanceMetersBetween(
            latitude,
            longitude,
            stopLat,
            stopLng,
          );
          if (distance > bestDistance) continue;
          bestDistance = distance;
          best = id;
        }
      }
    }
    return best;
  }

  /// A thousandth of a degree, about 110 m: a stop is never more than one cell
  /// away from the cell its coordinates fall in, so the nine cells around it
  /// hold every candidate within [_radius].
  static const double _cell = 0.001;

  String _key(double lat, double lng) {
    return '${(lat / _cell).floor()}:${(lng / _cell).floor()}';
  }
}

Future<void> _applyDelta(Database db, String deltaPath) async {
  db.execute('BEGIN IMMEDIATE');
  try {
    final RegExp allowed = RegExp(
      r'^\s*(?:insert\s+into|update|delete\s+from)\s+(?:kmb_routestopfile_ST|kmb_routeboundmaster_ST)\b',
      caseSensitive: false,
    );
    final Stream<String> stream = File(
      deltaPath,
    ).openRead().transform(utf8.decoder);
    String pending = '';
    bool inCdata = false;
    await for (final String chunk in stream) {
      pending += chunk;
      while (true) {
        if (!inCdata) {
          final int start = pending.indexOf('<![CDATA[');
          if (start < 0) {
            if (pending.length > 8) {
              pending = pending.substring(pending.length - 8);
            }
            break;
          }
          pending = pending.substring(start + 9);
          inCdata = true;
        } else {
          final int end = pending.indexOf(']]>');
          if (end < 0) break;
          final String sql = pending.substring(0, end).trim();
          pending = pending.substring(end + 3);
          inCdata = false;
          if (sql.isEmpty || !allowed.hasMatch(sql)) continue;
          try {
            db.execute(sql);
          } catch (error) {
            throw KmbRouteDataException(
              'KMB delta statement failed: $error\n${sql.substring(0, sql.length.clamp(0, 180))}',
            );
          }
        }
      }
    }
    db.execute('COMMIT');
  } catch (error) {
    try {
      db.execute('ROLLBACK');
    } catch (_) {}
    rethrow;
  }
}
