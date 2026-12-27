import 'dart:convert';

import 'package:hktransports/bus/kmb/kmb_route_list.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:http/http.dart' as http;

/// KMB's own route list and stop sequences, read over its API.
///
/// The app's bundled route list is built from the open data, which lags KMB:
/// 49E is not in it at all, `X42C` is missing two of its four trips towards
/// 油塘, and 43 directions are still named after the stop the open list ends
/// them at — 77 reads 上水(太平) where KMB itself reads 古洞北. The list read
/// here is KMB's, and the page shows it in place of the bundled one when the KMB
/// route data toggle is on.
///
/// One answer is kept for the session: a route list changes when KMB changes it,
/// not between two ticks of the page's countdown, so it is read once and dropped
/// by [invalidate] when the route data is updated.
class KmbRouteListService {
  KmbRouteListService({http.Client? client})
    : _client = client ?? http.Client();

  static final KmbRouteListService instance = KmbRouteListService();

  static const String _base = 'https://data.etabus.gov.hk/v1/transport/kmb';
  static const Duration _timeout = Duration(seconds: 20);

  final http.Client _client;
  Future<List<KmbRouteRow>?>? _rows;
  final Map<String, Future<List<String>?>> _stopIds =
      <String, Future<List<String>?>>{};
  final Map<String, Future<StopEntry?>> _stops = <String, Future<StopEntry?>>{};

  /// KMB's whole route list, or null when it cannot be read.
  Future<List<KmbRouteRow>?> rows() {
    return _rows ??= _readRows();
  }

  Future<List<KmbRouteRow>?> _readRows() async {
    final List<dynamic>? data = await _read(
      Uri.parse('$_base/route/'),
      list: true,
    );
    if (data == null) return null;
    final List<KmbRouteRow> rows = <KmbRouteRow>[
      for (final dynamic value in data)
        if (value is Map<String, dynamic>) KmbRouteRow.fromJson(value),
    ];
    return rows.isEmpty ? null : rows;
  }

  /// KMB's own row for [route]: the direction and trip it names, or null when
  /// the list does not answer for it.
  Future<KmbRouteRow?> rowFor(RouteEntry route) async {
    final List<KmbRouteRow>? list = await rows();
    if (list == null) return null;
    final String number = route.route.trim().toUpperCase();
    final String? bound = route.boundFor(BusCompany.kmb)?.trim().toUpperCase();
    final String serviceType = route.serviceType.trim();
    for (final KmbRouteRow row in list) {
      if (row.route != number || row.bound != bound) continue;
      if (row.serviceType != serviceType) continue;
      return row;
    }
    return null;
  }

  /// The stops [route] calls at, in order, as KMB numbers them, or null when the
  /// answer cannot be read.
  Future<List<String>?> stopIds(RouteEntry route) {
    if (!route.companies.contains(BusCompany.kmb)) {
      return Future<List<String>?>.value(const <String>[]);
    }
    final String? bound = _geometryBound(route.boundFor(BusCompany.kmb));
    if (bound == null) return Future<List<String>?>.value(const <String>[]);
    final String serviceType = route.serviceType.trim().isEmpty
        ? '1'
        : route.serviceType.trim();
    final String key = '${route.route}|$bound|$serviceType';
    return _stopIds[key] ??= _readStopIds(route.route, bound, serviceType);
  }

  Future<List<String>?> _readStopIds(
    String route,
    String bound,
    String serviceType,
  ) async {
    final List<dynamic>? data = await _read(
      Uri.parse('$_base/route-stop/$route/$bound/$serviceType'),
      list: true,
    );
    if (data == null) return null;
    final List<({int seq, String stop})> stops = <({int seq, String stop})>[];
    for (final dynamic value in data) {
      if (value is! Map<String, dynamic>) continue;
      final int? seq = int.tryParse((value['seq'] ?? '').toString().trim());
      final String stop = (value['stop'] ?? '').toString().trim();
      if (seq == null || stop.isEmpty) continue;
      stops.add((seq: seq, stop: stop));
    }
    stops.sort(
      (({int seq, String stop}) a, ({int seq, String stop}) b) =>
          a.seq.compareTo(b.seq),
    );
    return <String>[
      for (final ({int seq, String stop}) stop in stops) stop.stop,
    ];
  }

  /// The stop [id] is, as KMB names it, or null when it cannot be read.
  ///
  /// Only the stops the bundled list does not carry are read this way: a stop it
  /// does carry keeps the name and the cluster it already answers to, so the
  /// same platform reads the same across every operator's page.
  Future<StopEntry?> stop(String id) {
    return _stops[id] ??= _readStop(id);
  }

  Future<StopEntry?> _readStop(String id) async {
    final Map<String, dynamic>? data = await _read(
      Uri.parse('$_base/stop/$id'),
      list: false,
    );
    if (data == null) return null;
    final String nameEn = (data['name_en'] ?? '').toString().trim();
    final String nameZh = (data['name_tc'] ?? '').toString().trim();
    final double? lat = double.tryParse((data['lat'] ?? '').toString().trim());
    final double? lng = double.tryParse((data['long'] ?? '').toString().trim());
    if ((nameEn.isEmpty && nameZh.isEmpty) || lat == null || lng == null) {
      return null;
    }
    return StopEntry(
      id: id,
      nameEn: nameEn,
      displayEn: nameEn,
      nameZh: nameZh,
      displayZh: nameZh,
      lat: lat,
      lng: lng,
    );
  }

  /// Drops every answer kept, so the next read asks KMB again.
  void invalidate() {
    _rows = null;
    _stopIds.clear();
    _stops.clear();
  }

  Future<dynamic> _read(Uri uri, {required bool list}) async {
    final http.Response response;
    try {
      response = await _client.get(uri).timeout(_timeout);
    } catch (_) {
      return null;
    }
    if (response.statusCode != 200) return null;
    try {
      final dynamic decoded = jsonDecode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
      if (decoded is! Map<String, dynamic>) return null;
      final dynamic data = decoded['data'];
      return list ? (data is List<dynamic> ? data : null) : data;
    } catch (_) {
      return null;
    }
  }

  /// KMB's stop-sequence endpoint names the direction in words.
  String? _geometryBound(String? bound) {
    switch (bound?.trim().toUpperCase()) {
      case 'O':
        return 'outbound';
      case 'I':
        return 'inbound';
      default:
        return null;
    }
  }
}
