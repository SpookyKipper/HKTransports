import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hktransports/dataStore/objectbox.dart';
import 'package:http/http.dart' as http;

/// Which of KMB and LWB runs a route number, as the Transport Department lists
/// it.
///
/// The Department publishes every route's company in its routes-and-fares file /
/// and keeps it current weekly. That file is 77 MB of stop points — the app
/// keeps only the two numbers lists, which is four kilobytes — so the app reads
/// the stripped answer from its own data host on first launch and again when the
/// copy it holds is a week old, and stores it: nothing here is bundled with the
/// app, and nothing here is a download the reader can delete.
///
/// The app used to read the company off the number's shape alone, where A, E, R,
/// S and X mean Long Win, and that is a guess: `77` is KMB while `A41` is LWB,
/// and `X42C` is KMB although its shape says otherwise. So this answers only the
/// numbers the file names; one it does not carry yet — 49E is newer than this
/// week's copy — answers null and the caller keeps its own rule. Citybus'
/// Cityflyer split is untouched: it is not a company question.
class TdRouteOperators {
  TdRouteOperators._();

  /// The stripped file: the numbers KMB answers for and the numbers LWB answers
  /// for, `{"kmb": [...], "lwb": [...]}`.
  static const String url =
      'https://static.data.gov.hk/td/routes-fares-geojson/JSON_BUS.json';
  static const Duration timeout = Duration(seconds: 20);

  /// The Department republishes weekly, so a copy this old is read again.
  static const Duration lifetime = Duration(days: 7);

  static const String _dataKey = 'td.operators.data';
  static const String _fetchedKey = 'td.operators.fetchedAt';

  static Set<String> _kmb = <String>{};
  static Set<String> _lwb = <String>{};
  static Future<void>? _loading;

  static bool get isLoaded => _kmb.isNotEmpty || _lwb.isNotEmpty;

  /// Whether [routeNumber] is Long Win's, or null when the file does not name it.
  ///
  /// A number LWB answers for alone is Long Win's; anything else the file names
  /// is KMB's.
  static bool? isLongWin(String routeNumber) {
    final String number = routeNumber.trim().toUpperCase();
    if (number.isEmpty || !isLoaded) return null;
    if (_lwb.contains(number)) return true;
    if (_kmb.contains(number)) return false;
    return null;
  }

  /// The size of the copy this device holds, for the update page.
  static int get storedBytes => (sp.getString(_dataKey) ?? '').length;

  /// When this device last read the Department's file, or null when it never has.
  static DateTime? get storedUpdatedAt {
    final int? seconds = sp.getInt(_fetchedKey);
    if (seconds == null || seconds <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  }

  /// Reads the Department's file now, whatever the device already holds.
  static Future<bool> refresh({http.Client? client}) async {
    _loading = null;
    await _load(client, force: true);
    return isLoaded;
  }

  /// Reads what the device holds and asks for a newer copy when that is a week
  /// old or missing. Safe to call more than once; a failure keeps what it had.
  static Future<void> load({http.Client? client}) {
    final Future<void>? running = _loading;
    if (running != null) return running;
    final Future<void> future = _load(client);
    _loading = future;
    return future;
  }

  static Future<void> _load(http.Client? client, {bool force = false}) async {
    final String? stored = sp.getString(_dataKey);
    if (stored != null) _apply(stored);
    final int? fetchedAt = sp.getInt(_fetchedKey);
    final bool fresh =
        fetchedAt != null &&
        DateTime.now().millisecondsSinceEpoch - fetchedAt * 1000 <
            lifetime.inMilliseconds;
    if (!force && fresh && isLoaded) return;
    final http.Client httpClient = client ?? http.Client();
    try {
      final TrimmedOperators? trimmed = await trimOperators(
        httpClient,
        Uri.parse(url),
        timeout: timeout,
      );
      if (trimmed == null) return;
      _kmb = trimmed.kmb;
      _lwb = trimmed.lwb;
      sp.setString(_dataKey, trimmed.json);
      sp.setInt(_fetchedKey, DateTime.now().millisecondsSinceEpoch ~/ 1000);
    } catch (error) {
      // The numbers' shape still answers without the file: a fetch that failed
      // is not worth failing a page over, and the next launch asks again.
      debugPrint('Unable to read the TD route operators: $error');
    } finally {
      if (client == null) httpClient.close();
    }
  }

  static void _apply(String raw) {
    final ({Set<String> kmb, Set<String> lwb}) answer = tdOperatorsFromJson(
      raw,
    );
    _kmb = answer.kmb;
    _lwb = answer.lwb;
  }

  @visibleForTesting
  static void setForTesting({
    Set<String> kmb = const <String>{},
    Set<String> lwb = const <String>{},
  }) {
    _kmb = kmb;
    _lwb = lwb;
    _loading = null;
  }
}

/// The numbers KMB and LWB answer for, as read from the Department's file.
class TrimmedOperators {
  const TrimmedOperators({
    required this.kmb,
    required this.lwb,
    required this.json,
  });

  final Set<String> kmb;
  final Set<String> lwb;

  /// The stripped answer in the shape [tdOperatorsFromJson] reads.
  final String json;
}

/// Reads the Department's file as it streams and keeps only the two numbers
/// lists.
///
/// The file is 77 MB of stop points, and parsing it whole would hold every
/// feature's properties in memory at once. Only the company and the number of
/// each feature are needed and they sit beside each other, so the document is
/// scanned in chunks and everything before the last pair seen is dropped.
Future<TrimmedOperators?> trimOperators(
  http.Client client,
  Uri uri, {
  Duration timeout = const Duration(minutes: 2),
}) async {
  final Set<String> kmb = <String>{};
  final Set<String> lwb = <String>{};
  final RegExp company = RegExp(r'"companyCode"\s*:\s*"([^"]*)"');
  final RegExp number = RegExp(r'"routeNameC"\s*:\s*"([^"]*)"');
  final http.StreamedResponse response = await client
      .send(http.Request('GET', uri))
      .timeout(timeout);
  if (response.statusCode != 200) return null;
  String carry = '';
  await for (final List<int> chunk in response.stream.timeout(timeout)) {
    carry += utf8.decode(chunk, allowMalformed: true);
    final List<RegExpMatch> companies = company.allMatches(carry).toList();
    for (final RegExpMatch match in companies) {
      final RegExpMatch? name = number.firstMatch(carry.substring(match.end));
      if (name == null) continue;
      final String code = match.group(1)!.toUpperCase();
      final String route = name.group(1)!.trim().toUpperCase();
      if (route.isEmpty) continue;
      if (code.contains('LWB')) {
        lwb.add(route);
      } else if (code.contains('KMB')) {
        kmb.add(route);
      }
    }
    // Keep the last company seen: its number may still be on its way, and
    // everything before it has been read.
    if (companies.isNotEmpty) {
      carry = carry.substring(companies.last.start);
    } else if (carry.length > 1 << 16) {
      carry = carry.substring(carry.length - (1 << 16));
    }
  }
  if (kmb.isEmpty && lwb.isEmpty) return null;
  final String json = jsonEncode(<String, List<String>>{
    'kmb': kmb.toList()..sort(),
    'lwb': lwb.toList()..sort(),
  });
  return TrimmedOperators(kmb: kmb, lwb: lwb, json: json);
}

/// Reads the stripped file: the numbers KMB answers for and the numbers LWB
/// answers for.
({Set<String> kmb, Set<String> lwb}) tdOperatorsFromJson(String raw) {
  const ({Set<String> kmb, Set<String> lwb}) none = (
    kmb: <String>{},
    lwb: <String>{},
  );
  final dynamic decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return none;
  }
  if (decoded is! Map<String, dynamic>) return none;
  Set<String> read(Object? value) {
    if (value is! List) return <String>{};
    return <String>{
      for (final Object? number in value)
        if (number != null && number.toString().trim().isNotEmpty)
          number.toString().trim().toUpperCase(),
    };
  }

  return (kmb: read(decoded['kmb']), lwb: read(decoded['lwb']));
}
