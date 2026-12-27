import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:http/http.dart' as http;

/// What KMB's own route-stop answer carries for each stop of a route: the code
/// printed on the pole, and the fare charged when boarding there.
///
/// Neither comes with anything the app already holds. The route-fare list names
/// a stop `CHOI MING BUS TERMINUS` with no `TK915`, and the slim route database
/// keeps only the address lines, so the code is nowhere in them. The fares that
/// list carries answer the road of the bundled list, which is not the road KMB
/// drives for 77 or 49 any more, so a route read from KMB's own sequence has no
/// fare column at all unless KMB's own answer fills it: 77 charges `5.8` from
/// every stop of the eighteen it now calls at, 49E `15.7` falling to `8.8` and
/// `6.3`.
///
/// KMB's own route-stop feed appends the code to the name in brackets, `CHOI
/// MING BUS TERMINUS (TK915)`, and reports the fare beside it as `AirFare`, so
/// both are read from one answer rather than two requests.
///
/// Both belong to the stop on one direction of one service type, so the answer
/// is keyed by the stop's place on the route and cached per route.
class KmbRouteStops {
  KmbRouteStops._();

  static const String baseUrl =
      'https://search.kmb.hk/KMBWebSite/Function/FunctionRequest.ashx';
  static const Duration timeout = Duration(seconds: 15);

  static final Map<String, ({Map<int, String> codes, Map<int, String> fares})>
  _cache = <String, ({Map<int, String> codes, Map<int, String> fares})>{};

  /// Stop position on the route -> the code KMB prints for it, and the fare it
  /// charges when boarding there.
  ///
  /// Both are empty for a route KMB does not run, when the request fails, or
  /// when the answer carries neither. KMB truncates a long stop name, which
  /// drops the code with it, so a stop can legitimately have no code.
  ///
  /// [stopCount] is how many stops the route has, which the answer does not
  /// say: KMB reports the terminus as `Seq` 999 rather than by its place in the
  /// list. The page passes KMB's own count when it has already read the road,
  /// because the bundled list can be shorter than the road KMB drives — 77 is
  /// eighteen stops to KMB and fifteen in the bundle.
  static Future<({Map<int, String> codes, Map<int, String> fares})> fetch(
    RouteEntry route, {
    http.Client? client,
    int? stopCount,
  }) async {
    const ({Map<int, String> codes, Map<int, String> fares}) none = (
      codes: <int, String>{},
      fares: <int, String>{},
    );
    final int? bound = _boundNumber(route);
    if (bound == null) return none;
    final String serviceType = _serviceTypeOf(route);
    final String key = '${route.key}|$bound|$serviceType';
    final ({Map<int, String> codes, Map<int, String> fares})? cached =
        _cache[key];
    if (cached != null) return cached;

    final Uri uri = Uri.parse(
      '$baseUrl?action=getstops'
      '&route=${Uri.encodeQueryComponent(route.route.trim())}'
      '&bound=$bound&serviceType=${Uri.encodeQueryComponent(serviceType)}',
    );
    final http.Client httpClient = client ?? http.Client();
    try {
      final http.Response response = await httpClient.get(uri).timeout(timeout);
      if (response.statusCode != 200) return none;
      final ({Map<int, String> codes, Map<int, String> fares}) answer =
          kmbRouteStopsFromResponse(
            jsonDecode(utf8.decode(response.bodyBytes)),
            stopCount: stopCount ?? route.primaryStops.length,
            serviceType: serviceType,
          );
      if (answer.codes.isEmpty && answer.fares.isEmpty) return none;
      _cache[key] = answer;
      return answer;
    } catch (error) {
      debugPrint('KMB route stops failed: $error');
      return none;
    } finally {
      if (client == null) httpClient.close();
    }
  }

  /// KMB numbers the two directions `1` and `2`; the app stores `O` and `I`.
  static int? _boundNumber(RouteEntry route) {
    if (!route.companies.contains(BusCompany.kmb)) return null;
    return switch (route.boundFor(BusCompany.kmb)) {
      'I' => 2,
      'O' => 1,
      _ => null,
    };
  }

  static String _serviceTypeOf(RouteEntry route) {
    final String serviceType = route.serviceType.trim();
    return serviceType.isEmpty ? '1' : serviceType;
  }
}

/// Reads the codes and the fares out of a KMB route-stop answer.
///
/// [stopCount] bounds the route because KMB reports the terminus as `Seq` 999
/// rather than by its place in the list. Rows of another service type are
/// skipped: they describe a different trip's stops.
///
/// The terminus carries no fare. KMB reports `0` for it, and a fare column is
/// one entry per stop short of the list for the same reason: nobody boards
/// there, so the page prints nothing rather than a free ride.
({Map<int, String> codes, Map<int, String> fares}) kmbRouteStopsFromResponse(
  dynamic json, {
  required int stopCount,
  required String serviceType,
}) {
  const ({Map<int, String> codes, Map<int, String> fares}) none = (
    codes: <int, String>{},
    fares: <int, String>{},
  );
  final dynamic data = json is Map<String, dynamic> ? json['data'] : null;
  final dynamic stops = data is Map<String, dynamic>
      ? data['routeStops']
      : null;
  if (stops is! List) return none;
  final int? wantedServiceType = int.tryParse(serviceType.trim());
  final Map<int, String> codes = <int, String>{};
  final Map<int, String> fares = <int, String>{};
  for (final dynamic value in stops) {
    if (value is! Map<String, dynamic>) continue;
    if (wantedServiceType != null) {
      final int? rowServiceType = int.tryParse(
        '${value['ServiceType'] ?? ''}'.trim(),
      );
      if (rowServiceType != null && rowServiceType != wantedServiceType) {
        continue;
      }
    }
    final int? seq = int.tryParse('${value['Seq'] ?? ''}'.trim());
    if (seq == null) continue;
    final int index = seq == kmbTerminusSeq ? stopCount - 1 : seq;
    if (index < 0 || index >= stopCount) continue;
    final String? code =
        stopCodeInName('${value['EName'] ?? ''}') ??
        stopCodeInName('${value['CName'] ?? ''}');
    if (code != null) codes[index] = code;
    if (index == stopCount - 1) continue;
    final String? fare = kmbFareText(value['AirFare']);
    if (fare != null) fares[index] = fare;
  }
  return (codes: codes, fares: fares);
}

/// A KMB `AirFare` as the app's fare column writes it: `5.8`, `15.7`, and `8`
/// for a whole dollar rather than `8.0`.
///
/// Null for `0`, which is what KMB reports at a stop it charges nothing at.
String? kmbFareText(dynamic raw) {
  final double? fare = double.tryParse('${raw ?? ''}'.trim());
  if (fare == null || fare <= 0) return null;
  return fare
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}
