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
const List<String> _serviceChangeWords = <String>[
  '改道',
  '服務改動',
  'service adjustment',
  'temporary diversion',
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

/// Citybus writes the same thing as a heading inside its route remarks.
///
/// 793 carries 短途分段收費 / `Short-haul Section Fare` above the priced stops,
/// in the farewell remark block, with no title of its own.
const List<String> _citybusSectionFareWords = <String>[
  '短途分段收費',
  'short-haul section fare',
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

/// Whether KMB announces section fares for this route.
bool kmbAnnouncesSectionFare(List<ProprietaryNotice> notices) {
  return notices.any(
    (ProprietaryNotice notice) => _mentions(notice.title, _kmbSectionFareWords),
  );
}

/// Whether Citybus announces section fares in this route's remarks.
bool citybusAnnouncesSectionFare(List<CitybusRemarkLine>? remarks) {
  if (remarks == null) return false;
  return remarks.any(
    (CitybusRemarkLine line) => _mentions(line.text, _citybusSectionFareWords),
  );
}
