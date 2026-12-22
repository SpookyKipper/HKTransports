import 'dart:convert';

import 'package:http/http.dart' as http;

class AppNotice {
  const AppNotice({
    required this.id,
    required this.icon,
    required this.contentZh,
    required this.contentEn,
    required this.linkZh,
    required this.linkEn,
    required this.url,
    required this.startDate,
    required this.endDate,
    required this.probability,
    required this.isShown,
  });

  final String id;
  final String icon;
  final List<String> contentZh;
  final List<String> contentEn;
  final String linkZh;
  final String linkEn;
  final String url;
  final DateTime? startDate;
  final DateTime? endDate;
  final double probability;
  final bool isShown;

  List<String> content(String language) =>
      language == 'en' ? contentEn : contentZh;

  String link(String language) => language == 'en' ? linkEn : linkZh;

  factory AppNotice.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> content =
        (json['content'] as Map<String, dynamic>?) ?? const {};
    final Map<String, dynamic> link =
        (json['link'] as Map<String, dynamic>?) ?? const {};
    return AppNotice(
      id: (json['id'] ?? '').toString(),
      icon: (json['icon'] ?? 'info').toString(),
      contentZh: _strings(content['zh']),
      contentEn: _strings(content['en']),
      linkZh: (link['zh'] ?? '').toString(),
      linkEn: (link['en'] ?? '').toString(),
      url: (json['url'] ?? '').toString(),
      startDate: DateTime.tryParse((json['startDate'] ?? '').toString()),
      endDate: DateTime.tryParse((json['endDate'] ?? '').toString()),
      probability: (json['probability'] as num?)?.toDouble() ?? 1,
      isShown: json['isShown'] != false,
    );
  }

  static List<String> _strings(dynamic value) {
    if (value is! List) return const [];
    return value.map((dynamic item) => item.toString()).toList();
  }
}

/// Whether the feed publishes this notice outright.
///
/// `probability` is how often the feed wants a notice shown, and 1 is every
/// time; the feed leaves the field out for a notice it always shows. Anything
/// else is a notice that is only sometimes wanted, and a notice that appears on
/// some launches and not others, with nothing in the app to ask for it back, is
/// worse than one that is simply not listed. The live feed marks
/// `遇到或見到非禮、偷拍` with 0.5.
///
/// A `isShown` of false, and a date range that has not started or has ended, are
/// the feed withdrawing a notice: there is nothing to list.
bool noticeIsPublished(AppNotice notice, DateTime now) {
  if (!notice.isShown) return false;
  if (notice.probability != 1) return false;
  if (notice.startDate != null && notice.startDate!.isAfter(now)) return false;
  if (notice.endDate != null && notice.endDate!.isBefore(now)) return false;
  return true;
}

/// The notices HK Bus ETA publishes, read as the feed sends them.
///
/// Nothing is hidden and nothing is remembered across reads: the page that shows
/// them has no dismiss, so a notice the feed lists is a notice the reader can
/// find again. What is listed is what [noticeIsPublished] accepts, so the same
/// feed always gives the same page.
class NoticeService {
  Future<List<AppNotice>> load() async {
    final http.Response response = await http
        .get(Uri.parse('https://notice.hkbus.app/notices.json'))
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) return const [];
    final dynamic decoded = jsonDecode(response.body);
    if (decoded is! List) return const [];
    final DateTime now = DateTime.now();
    final List<AppNotice> result = [];
    for (final dynamic value in decoded) {
      if (value is! Map<String, dynamic>) continue;
      final AppNotice notice = AppNotice.fromJson(value);
      if (!noticeIsPublished(notice, now)) continue;
      result.add(notice);
    }
    return result;
  }
}
