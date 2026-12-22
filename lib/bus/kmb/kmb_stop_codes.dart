import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:http/http.dart' as http;

/// The stop codes KMB prints beside each stop of a route.
///
/// Nothing the app already holds carries them: the route-fare list names a stop
/// `CHOI MING BUS TERMINUS`, and the slim route database keeps only the address
/// lines. KMB's own route-stop feed appends the code to the name in brackets,
/// `CHOI MING BUS TERMINUS (TK915)`, and that number is the one printed on the
/// pole, so that feed is where the codes come from.
///
/// The code belongs to the stop on one direction of one service type, so the
/// answer is keyed by the stop's place on the route and cached per route.
class KmbStopCodes {
  KmbStopCodes._();

  static const String baseUrl =
      'https://search.kmb.hk/KMBWebSite/Function/FunctionRequest.ashx';
  static const Duration timeout = Duration(seconds: 15);

  static final Map<String, Map<int, String>> _cache = {};

  /// Stop position on the route -> the code KMB prints for it.
  ///
  /// Empty for a route KMB does not run, when the request fails, or when the
  /// answer carries no codes. KMB truncates a long name, which drops the code
  /// with it, so a stop can legitimately have none.
  static Future<Map<int, String>> fetch(
    RouteEntry route, {
    http.Client? client,
  }) async {
    final int? bound = _boundNumber(route);
    if (bound == null) return const <int, String>{};
    final String serviceType = _serviceTypeOf(route);
    final String key = '${route.key}|$bound|$serviceType';
    final Map<int, String>? cached = _cache[key];
    if (cached != null) return cached;

    final Uri uri = Uri.parse(
      '$baseUrl?action=getstops'
      '&route=${Uri.encodeQueryComponent(route.route.trim())}'
      '&bound=$bound&serviceType=${Uri.encodeQueryComponent(serviceType)}',
    );
    final http.Client httpClient = client ?? http.Client();
    try {
      final http.Response response = await httpClient.get(uri).timeout(timeout);
      if (response.statusCode != 200) return const <int, String>{};
      final Map<int, String> codes = kmbStopCodesFromResponse(
        jsonDecode(utf8.decode(response.bodyBytes)),
        stopCount: route.primaryStops.length,
        serviceType: serviceType,
      );
      if (codes.isEmpty) return const <int, String>{};
      _cache[key] = codes;
      return codes;
    } catch (error) {
      debugPrint('KMB stop codes failed: $error');
      return const <int, String>{};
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

/// Reads the codes out of a KMB route-stop answer.
///
/// [stopCount] bounds the route because KMB reports the terminus as `Seq` 999
/// rather than by its place in the list. Rows of another service type are
/// skipped: they describe a different trip's stops.
Map<int, String> kmbStopCodesFromResponse(
  dynamic json, {
  required int stopCount,
  required String serviceType,
}) {
  final dynamic data = json is Map<String, dynamic> ? json['data'] : null;
  final dynamic stops = data is Map<String, dynamic>
      ? data['routeStops']
      : null;
  if (stops is! List) return const <int, String>{};
  final int? wantedServiceType = int.tryParse(serviceType.trim());
  final Map<int, String> codes = <int, String>{};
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
    if (code == null) continue;
    codes[index] = code;
  }
  return codes;
}
