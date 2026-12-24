import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:http/http.dart' as http;

class ProprietaryNotice {
  const ProprietaryNotice({
    required this.title,
    this.direction,
    this.date,
    this.detail,
    this.url,
  });

  final String title;
  final String? direction;
  final String? date;
  final String? detail;
  final Uri? url;
}

class ProprietaryNoticeException implements Exception {
  const ProprietaryNoticeException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ProprietaryNoticeService {
  static const Duration _timeout = Duration(seconds: 20);
  static const String kmbHost = 'search.kmb.hk';
  static const String citybusHost = 'mobile.citybus.com.hk';

  const ProprietaryNoticeService();

  Future<List<ProprietaryNotice>> fetchKmbAnnouncements(
    RouteEntry route, {
    required bool zh,
  }) async {
    final Uri uri = Uri.https(
      kmbHost,
      '/kmbwebsite/Function/FunctionRequest.ashx',
      {
        'action': 'getAnnounce',
        'route': route.route,
        'bound': _kmbBound(route),
      },
    );
    final Map<String, dynamic> json = await _getJson(uri);
    final dynamic data = json['data'];
    if (data is! List) return const [];
    final List<ProprietaryNotice> notices = [];
    for (final dynamic value in data) {
      if (value is! Map) continue;
      final String titleZh = _string(value['kpi_title_chi']);
      final String titleEn = _string(value['kpi_title']);
      final String title = zh
          ? (titleZh.isNotEmpty ? titleZh : titleEn)
          : (titleEn.isNotEmpty ? titleEn : titleZh);
      if (title.isEmpty) continue;
      notices.add(
        ProprietaryNotice(
          title: title,
          url: _kmbAnnouncementUri(_string(value['kpi_noticeimageurl'])),
        ),
      );
    }
    return notices;
  }

  Future<List<ProprietaryNotice>> fetchCitybusSpecialNotices(
    RouteEntry route, {
    required bool zh,
  }) async {
    final Uri uri = Uri.https(citybusHost, '/nwp3/specialNote.php', {
      'r': route.route,
      'l': zh ? '0' : '1',
    });
    final List<ProprietaryNotice> notices = parseCitybusSpecialNoticeHtml(
      await _getText(uri),
    );
    final String label = zh ? '城巴特別通告' : 'Citybus special notice';
    return <ProprietaryNotice>[
      for (final ProprietaryNotice notice in notices)
        ProprietaryNotice(
          title: notice.direction == null ? notice.title : label,
          direction: notice.direction,
          date: notice.date,
          detail: notice.detail,
          url: notice.url ?? uri,
        ),
    ];
  }

  Future<List<ProprietaryNotice>> fetchCitybusRouteNotices(
    RouteEntry route, {
    required bool zh,
  }) async {
    final Uri uri = Uri.https(citybusHost, '/nwp3/getnotice.php', {
      'id': route.route,
      'l': zh ? '0' : '1',
    });
    return parseCitybusNoticeHtml(await _getText(uri));
  }

  Future<List<ProprietaryNotice>> fetchCitybusStopNotices(
    String stopId, {
    required bool zh,
  }) async {
    final Uri uri = Uri.https(citybusHost, '/nwp3/getnotice_stop.php', {
      'stopid': stopId,
      'l': zh ? '0' : '1',
    });
    return parseCitybusNoticeHtml(await _getText(uri));
  }

  String _kmbBound(RouteEntry route) {
    final String? bound = route.boundFor(BusCompany.kmb);
    return switch (bound) {
      'I' => '2',
      'O' => '1',
      null || '' => '1',
      _ => bound,
    };
  }

  Uri? _kmbAnnouncementUri(String value) {
    final String raw = value.trim();
    if (raw.isEmpty) return null;
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      final Uri? uri = Uri.tryParse(raw);
      if (uri != null && uri.host == kmbHost) {
        return uri.replace(scheme: 'https');
      }
      return uri;
    }
    return Uri.https(kmbHost, '/kmbwebsite/AnnouncementPicture.ashx', {
      'url': raw,
    });
  }

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final String body = await _getText(uri);
    final dynamic decoded = jsonDecode(body);
    if (decoded is! Map) {
      throw const ProprietaryNoticeException('Unexpected JSON response');
    }
    return decoded.map(
      (dynamic key, dynamic value) => MapEntry(key.toString(), value),
    );
  }

  Future<String> _getText(Uri uri) async {
    final http.Response response = await http.get(uri).timeout(_timeout);
    if (response.statusCode != 200) {
      throw ProprietaryNoticeException(
        'Request failed with HTTP ${response.statusCode}',
      );
    }
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }
}

List<ProprietaryNotice> parseCitybusNoticeHtml(String source) {
  final dom.Document document = html_parser.parse(source);
  final List<ProprietaryNotice> notices = [];
  for (final dom.Element row in document.querySelectorAll('tr')) {
    final Uri? url = _citybusLinkFromRow(row);
    if (url == null) continue;
    final dom.Element? dateElement = row.querySelector('font');
    final String date = _cleanText(dateElement?.text ?? '');
    String title = _cleanText(row.text);
    if (date.isNotEmpty && title.startsWith(date)) {
      title = title.substring(date.length).trim();
    }
    String? detail;
    final int routeIndex = title.indexOf('路線:');
    if (routeIndex >= 0) {
      detail = title.substring(routeIndex).trim();
      title = title.substring(0, routeIndex).trim();
    }
    if (title.isEmpty) continue;
    notices.add(
      ProprietaryNotice(
        title: title,
        date: date.isEmpty ? null : date,
        detail: detail,
        url: url,
      ),
    );
  }
  return notices;
}

List<ProprietaryNotice> parseCitybusSpecialNoticeHtml(String source) {
  final dom.Document document = html_parser.parse(source);
  final dom.Element? container = document.querySelector('#specialnotelist');
  if (container == null) return const [];

  final List<ProprietaryNotice> structured = [];
  for (final dom.Element table in container.querySelectorAll('table')) {
    final List<MapEntry<String, String>> fields = _citybusSpecialFields(table);
    if (fields.isEmpty) continue;
    Uri? url;
    for (final dom.Element row in table.querySelectorAll('tr')) {
      url ??= _citybusLinkFromRow(row);
    }
    for (final List<MapEntry<String, String>> block in _citybusSpecialBlocks(
      fields,
    )) {
      final String route = _fieldValue(block, _isRouteLabel);
      final String direction = _fieldValue(block, _isDirectionLabel);
      final List<String> details = [
        for (final MapEntry<String, String> field in block)
          if (!_isRouteLabel(field.key) && !_isDirectionLabel(field.key))
            '${field.key}: ${field.value}',
      ];
      structured.add(
        ProprietaryNotice(
          title: route.isEmpty ? '路線服務狀況' : route,
          direction: direction.isEmpty ? null : direction,
          detail: details.isEmpty ? null : details.join('\n'),
          url: url,
        ),
      );
    }
  }
  if (structured.isNotEmpty) return structured;

  final List<ProprietaryNotice> notices = [];
  for (final dom.Element row in container.querySelectorAll('tr')) {
    final String text = _cleanText(row.text);
    if (text.isEmpty || text.contains('路線服務狀況') || text == '關閉') {
      continue;
    }
    if (row.querySelector('img[src*="close"], img[title="關閉"]') != null) {
      continue;
    }
    final dom.Element? dateElement = row.querySelector('font');
    final String date = _cleanText(dateElement?.text ?? '');
    String title = text;
    if (date.isNotEmpty && title.startsWith(date)) {
      title = title.substring(date.length).trim();
    }
    if (title.isEmpty) continue;
    notices.add(
      ProprietaryNotice(
        title: title,
        date: date.isEmpty ? null : date,
        url: _citybusLinkFromRow(row),
      ),
    );
  }
  return notices;
}

/// The special notices that speak for one bound of a route.
///
/// Citybus answers one block per direction on a route-wide change, and a route
/// page is one direction. 796P on Christmas Eve answered twice in one table, and
/// the page towards 尖沙咀東 was shown the `將軍澳站` block because it came first,
/// carrying the last departure from the other end. A block's 方向 is the
/// terminal its trip runs to, so it is matched against the destination the page
/// shows: `將軍澳站 Tseung Kwan O Station` matches 往將軍澳站 and not 往尖沙咀東.
///
/// A page whose destination matches no block keeps every notice, because
/// dropping a real one is worse than showing both.
List<ProprietaryNotice> citybusSpecialNoticesForBound(
  List<ProprietaryNotice> notices,
  Terminal destination,
) {
  final List<String> names = <String>[
    destination.zh,
    destination.en,
  ].map(_bareName).where((String name) => name.isNotEmpty).toList();
  if (names.isEmpty) return notices;
  final List<ProprietaryNotice> matched = <ProprietaryNotice>[
    for (final ProprietaryNotice notice in notices)
      if (notice.direction == null ||
          names.any(_bareName(notice.direction!).contains))
        notice,
  ];
  return matched.isEmpty ? notices : matched;
}

/// A station name without the spacing or brackets that separate the two
/// languages, so `尖沙咀 (東)` and `尖沙咀東 Tsim Sha Tsui East` compare equal.
String _bareName(String text) =>
    text.replaceAll(RegExp(r'[\s()（）]'), '').toLowerCase();

/// One table's fields, split where a new route label starts.
///
/// A route-wide change answers once per bound, both blocks inside one table:
/// 796P on Christmas Eve read `796P / 將軍澳站 / 由尖沙咀 (東) 開出…` and then
/// `796P / 尖沙咀東 / 由將軍澳站開出…`. Read as one block, the app showed the first
/// direction's label with both arrangements under it, so the page towards
/// 尖沙咀東 was told the other bound's last departure. Each 路線 / Route label
/// opens a block, and the block runs until the next one.
List<List<MapEntry<String, String>>> _citybusSpecialBlocks(
  List<MapEntry<String, String>> fields,
) {
  final List<List<MapEntry<String, String>>> blocks =
      <List<MapEntry<String, String>>>[];
  for (final MapEntry<String, String> field in fields) {
    // A table whose first label is not a route still describes one notice, so
    // the first field opens a block whatever it says.
    if (blocks.isEmpty || _isRouteLabel(field.key)) {
      blocks.add(<MapEntry<String, String>>[]);
    }
    blocks.last.add(field);
  }
  return blocks;
}

bool _isRouteLabel(String label) =>
    label.contains('路線') || label.contains('Route');

bool _isDirectionLabel(String label) =>
    label.contains('方向') || label.contains('Direction');

List<MapEntry<String, String>> _citybusSpecialFields(dom.Element table) {
  final List<MapEntry<String, String>> fields = [];
  String? label;
  for (final dom.Element row in table.querySelectorAll('tr')) {
    final List<dom.Element> cells = row.children
        .where((dom.Element element) => element.localName == 'td')
        .toList();
    if (cells.length != 1) continue;
    final dom.Element cell = cells.single;
    final String text = _cleanTextWithBreaks(cell);
    if (text.isEmpty) continue;
    if (_isCitybusSpecialLabel(cell)) {
      label = text;
      continue;
    }
    if (label == null) continue;
    fields.add(MapEntry<String, String>(label, text));
    label = null;
  }
  return fields;
}

bool _isCitybusSpecialLabel(dom.Element cell) {
  final String style = cell.attributes['style']?.toLowerCase() ?? '';
  return style.contains('font-weight:bold') ||
      style.contains('font-weight: bold') ||
      cell.querySelector('b, strong') != null;
}

String _fieldValue(
  List<MapEntry<String, String>> fields,
  bool Function(String label) matches,
) {
  for (final MapEntry<String, String> field in fields) {
    if (matches(field.key)) return field.value;
  }
  return '';
}

String _cleanTextWithBreaks(dom.Element element) {
  final String html = element.innerHtml.replaceAll(
    RegExp(r'<br\s*/?>', caseSensitive: false),
    '\n',
  );
  final String text = html_parser.parseFragment(html).text ?? '';
  return text
      .split('\n')
      .map(_cleanText)
      .where((String line) => line.isNotEmpty)
      .join('\n');
}

Uri? _citybusLinkFromRow(dom.Element row) {
  final RegExp windowOpen = RegExp(r'''window\.open\(\s*["']([^"']+)["']''');
  final List<String> candidates = [
    if (row.attributes['onclick'] != null) row.attributes['onclick']!,
    for (final dom.Element element in row.querySelectorAll('[onclick]'))
      element.attributes['onclick'] ?? '',
  ];
  for (final String onclick in candidates) {
    final RegExpMatch? match = windowOpen.firstMatch(onclick);
    final String? value = match?.group(1)?.trim();
    final Uri? uri = _citybusUri(value);
    if (uri != null) return uri;
  }
  final String? href = row.querySelector('a[href]')?.attributes['href']?.trim();
  return _citybusUri(href);
}

Uri? _citybusUri(String? value) {
  if (value == null || value.isEmpty || value.startsWith('javascript:')) {
    return null;
  }
  if (value.startsWith('http://') || value.startsWith('https://')) {
    final Uri? uri = Uri.tryParse(value);
    if (uri != null && uri.host == 'mobile.citybus.com.hk') {
      return uri.replace(scheme: 'https');
    }
    return uri;
  }
  return Uri.parse('https://mobile.citybus.com.hk/nwp3/').resolve(value);
}

String _cleanText(String value) =>
    value.replaceAll('\u00a0', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

String _string(dynamic value) => value?.toString().trim() ?? '';
