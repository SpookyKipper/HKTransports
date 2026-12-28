import 'package:hktransports/bus/notice/citybus_remarks_service.dart';
import 'package:hktransports/bus/notice/proprietary_notice_service.dart';

/// The words KMB uses in the title of a notice that changes how a route runs.
///
/// The route page has to say these out loud, and KMB gives them away only in the
/// title: route 1 lists 平安夜 - 巴士改道安排 as `Temporary Diversion on Christmas
/// Eve`, and 690S lists 2026 冬至, 平安夜及除夕服務改動(將軍澳區) as `Service
/// Adjustments for Winter Solstice, Christmas Eve and New Y`. Everything else in
/// the same list is stop housekeeping — 巴士站暫時遷移, 新增龍庭里巴士站 — which is
/// worth a line in the notices tab and not worth covering the page with.
///
/// KMB also names a new timetable the same way: 62P and 68X both read 修訂行車時間表
/// / `Frequency Adjustment`, which changes when the buses run and belongs over the
/// page for the same reason a diversion does.
const List<String> _serviceChangeWords = <String>[
  '改道',
  '服務改動',
  '修訂行車時間表',
  'service adjustment',
  'temporary diversion',
  'frequency adjustment',
];

/// KMB's title for the notice that a route sells section fares.
///
/// It is a notice rather than a remark or a fare line, so the only place the app
/// can read it is the same announcements list, and the title is the whole of
/// what differs: 296D and 290A both list exactly 八達通及電子支付分段收費 /
/// `Octopus and E-payment Section Fare` and nothing else about it.
const List<String> _kmbSectionFareWords = <String>[
  '八達通及電子支付分段收費',
  'octopus and e-payment section fare',
];

/// KMB's title for the notice that lists a route's fares in detail.
///
/// 96 lists `96 車費詳情` / `Fare Details of Route 96`, the route number written
/// into the title, so the match is on the words alone. It is a fare rather than a
/// change to the route, and it belongs in the fares tab with the other fares.
const List<String> _kmbFareDetailsWords = <String>['車費詳情', 'fare details'];

/// Citybus writes the same thing as a heading inside its route remarks.
///
/// 793 carries 短途分段收費 / `Short-haul Section Fare` above the priced stops,
/// in the farewell remark block, with no title of its own.
const List<String> _citybusSectionFareWords = <String>[
  '短途分段收費',
  'short-haul section fare',
];

/// NLB writes the same thing as the whole note above its fare table.
///
/// Route 1 reads 所有班次均設雙程分段收費 / `Two-way sectional fares are available
/// on all departures` as the note itself, so the words are the note and the line
/// the page shows under the arrivals is that note, not the app's own wording.
const List<String> _nlbSectionFareWords = <String>[
  '雙程分段收費',
  'two-way sectional fares',
];

bool _mentions(String text, List<String> words) {
  final String lowered = text.toLowerCase();
  for (final String word in words) {
    if (lowered.contains(word.toLowerCase())) return true;
  }
  return false;
}

/// The KMB notices that change how the route runs, in the order KMB lists them.
List<ProprietaryNotice> kmbServiceChangeNotices(
  List<ProprietaryNotice> notices,
) {
  return <ProprietaryNotice>[
    for (final ProprietaryNotice notice in notices)
      if (_mentions(notice.title, _serviceChangeWords)) notice,
  ];
}

/// KMB's announcement that the route sells section fares, or null.
///
/// The fares tab offers it as a button of its own, and the notices tab leaves it
/// out: it is a fare, not a change to the route.
ProprietaryNotice? kmbSectionFareNotice(List<ProprietaryNotice> notices) {
  for (final ProprietaryNotice notice in notices) {
    if (_mentions(notice.title, _kmbSectionFareWords)) return notice;
  }
  return null;
}

/// KMB's announcement of a route's fares in detail, or null.
///
/// The fares tab shows it above everything else it holds, and the notices tab
/// leaves it out for the same reason it leaves the section-fare one out: a fare
/// is not a change to the route.
ProprietaryNotice? kmbFareDetailsNotice(List<ProprietaryNotice> notices) {
  for (final ProprietaryNotice notice in notices) {
    if (_mentions(notice.title, _kmbFareDetailsWords)) return notice;
  }
  return null;
}

/// The KMB notices the notices tab lists, which is all of them but the fares.
List<ProprietaryNotice> kmbNoticesWithoutFares(
  List<ProprietaryNotice> notices,
) {
  return <ProprietaryNotice>[
    for (final ProprietaryNotice notice in notices)
      if (!_mentions(notice.title, _kmbSectionFareWords) &&
          !_mentions(notice.title, _kmbFareDetailsWords))
        notice,
  ];
}

/// The line of NLB's fare note that says the route sells two-way section fares,
/// or null when the note does not say it.
///
/// The note is the operator's own text and the page shows it as it is written:
/// NLB route 1 reads 所有班次均設雙程分段收費, which is the whole note and also
/// the line. A note with several lines gives the one that mentions the fares.
String? nlbSectionFareLine(String? fareNote) {
  final String note = fareNote?.trim() ?? '';
  if (note.isEmpty) return null;
  for (final String line in note.split(RegExp(r'[\r\n]+'))) {
    final String trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    if (_mentions(trimmed, _nlbSectionFareWords)) return trimmed;
  }
  return null;
}

/// Whether Citybus announces section fares in this route's remarks.
bool citybusAnnouncesSectionFare(List<CitybusRemarkLine>? remarks) {
  if (remarks == null) return false;
  return remarks.any(
    (CitybusRemarkLine line) => _mentions(line.text, _citybusSectionFareWords),
  );
}
