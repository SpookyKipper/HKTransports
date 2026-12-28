import 'package:hktransports/bus/eta/bus_position_resolver.dart';
import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:hktransports/bus/state/app_settings.dart';

String? proprietaryClockLabel(BusEta eta) {
  final String? value = eta.proprietaryTime?.trim();
  return value == null || value.isEmpty ? null : value;
}

String? proprietaryMinutesLabel(BusEta eta) {
  final String? value = eta.proprietaryMinutes?.trim();
  if (value == null || value.isEmpty) return null;
  return value;
}

bool _statusArrived(BusEta eta) {
  final String text = '${eta.statusZh ?? ''} ${eta.statusEn ?? ''}'
      .toLowerCase();
  return text.contains('已到達') ||
      text.contains('已到站') ||
      text.contains('arrived');
}

/// Whether the row says its bus is arriving, which the Citybus popup words
/// `即將到達`.
bool _statusArriving(BusEta eta) {
  final String text = '${eta.statusZh ?? ''} ${eta.statusEn ?? ''}'
      .toLowerCase();
  return text.contains('即將到達') || text.contains('arriving');
}

bool _statusLeaving(BusEta eta) {
  final String text = '${eta.statusZh ?? ''} ${eta.statusEn ?? ''}'
      .toLowerCase();
  return text.contains('正在離') ||
      text.contains('正在離開') ||
      text.contains('leaving');
}

bool _literalUnderOneMinute(String literal) {
  final String text = literal.toLowerCase();
  return text.contains('<') ||
      text.contains('少於') ||
      text.contains('即將到達') ||
      text.contains('arriving') ||
      text.contains('正在離') ||
      text.contains('leaving');
}

bool _isCitybusProprietary(BusEta eta) {
  if (eta.company != BusCompany.ctb) return false;
  return proprietaryClockLabel(eta) != null ||
      proprietaryMinutesLabel(eta) != null ||
      eta.distanceKm != null ||
      (eta.statusZh?.trim().isNotEmpty ?? false) ||
      (eta.statusEn?.trim().isNotEmpty ?? false);
}

bool _isKmbProprietary(BusEta eta) {
  return eta.company == BusCompany.kmb && eta.kmbProprietary;
}

/// KMB's proprietary board reports 0.0 km once the bus reaches the stop.
bool etaArrivedAtStop(BusEta eta) {
  final double? distance = etaReadableDistanceKm(eta);
  return _isKmbProprietary(eta) && distance != null && distance < 0.05;
}

/// Whether the row puts its bus at the stop, which the list draws as `已到達`.
///
/// Only a proprietary feed can say this, because it is the distance that marks
/// the arrival: KMB reports under 0.05 km at a stop the bus has reached, and the
/// Citybus popup says `已到達` or `正在離開` beside a distance of its own. Open
/// data carries neither, so a times-only read never has an arrived stop.
///
/// A stop whose row says this cannot be the stop the bus is heading for: the bus
/// is on it, and the next one it calls at is the stop after it.
///
/// The words only count while they are still this departure's: past the minute
/// the row drops them ([etaStatusLabel]), so a stop whose `已到達` was dropped is
/// not a stop the bus is standing on.
bool etaBusAtStop(BusEta eta) {
  if (etaArrivedAtStop(eta)) return true;
  final double? distance = etaReadableDistanceKm(eta);
  if (distance != null && distance <= 0) return true;
  if (_statusIsStale(eta)) return false;
  final String text = '${eta.statusZh ?? ''} ${eta.statusEn ?? ''}'
      .toLowerCase();
  return _statusArrived(eta) ||
      _statusLeaving(eta) ||
      text.contains('departing');
}

/// How far ahead a departure has to be before a distance that says it is at the
/// stop is taken to describe another bus.
const int staleDistanceMinutes = 10;

/// Whether the distance a row reports cannot belong to the departure beside it.
///
/// A stop's board answers where the bus it last saw at that stop is, so a
/// departure still ten minutes out can come back with `0.0 公里` — the bus in
/// front, already at the stop. [unarrivedDistanceKm] is the same tenth of a
/// kilometre the walk treats as road still to drive, so a bus a few streets away
/// keeps its number.
bool etaDistanceIsStale(BusEta eta) {
  // The board's words for a bus at the stop are dropped past
  // [staleArrivedStatusSeconds] because a departure that long out cannot be
  // there. The reading that came with them cannot be this departure's either, so
  // a row claiming `已到達` or `即將到達` a minute or more out carries no distance
  // — the popup sends those words with no `距離` at all, which is why the row
  // looked like it had simply lost its number.
  if (_statusIsStale(eta)) return true;
  final double? distance = eta.distanceKm;
  if (distance == null || distance >= unarrivedDistanceKm) return false;
  final int? minutes = etaMinutesAway(eta);
  return minutes != null && minutes >= staleDistanceMinutes;
}

/// The distance a row reports, or null when the board's number cannot be this
/// departure's.
///
/// Every reader of a distance takes it from here, so a number the list will not
/// print is a number nothing else acts on, and without that a bus ten minutes
/// away waved at the stop it was measured at.
double? etaReadableDistanceKm(BusEta eta) =>
    etaDistanceIsStale(eta) ? null : eta.distanceKm;

/// Whether the board at one stop reports a distance that cannot belong to the
/// departure beside it.
///
/// One such row takes the whole stop with it: the board answered with the bus it
/// last saw there, so the other rows printed beside that answer were read off
/// the same position. The stop then has no distance at all, and a scan that would
/// compare it with the stops above has nothing to compare with.
bool stopDistancesAreStale(Iterable<BusEta> rows) =>
    rows.any(etaDistanceIsStale);

/// The distance a row shows, or null when the board's reading cannot be this
/// departure's — or when it cannot be any other row's at the same stop.
///
/// Printed next to the clock a distance of `0.0 公里` on a departure ten minutes
/// out reads as a contradiction, a bus ten minutes away that is already here, so
/// the row leaves it out; see [etaReadableDistanceKm]. And because the board
/// answered with the bus it last saw there, every row beside it was read off that
/// same position, so [rows] — the stop's rows — decides for all of them at once.
String? etaDistanceLabel(Iterable<BusEta> rows, BusEta eta, String language) {
  if (stopDistancesAreStale(rows)) return null;
  if (etaReadableDistanceKm(eta) == null) return null;
  return eta.distanceLabel(language);
}

/// The seconds this row still has to run, worked out from the row itself.
///
/// The clock is the row's own when the feed sends one. Citybus' popup can answer
/// only `9 分鐘` with no clock at all, and then the count is read from those words:
/// a board saying nine minutes is nine minutes away, and the readings below need
/// that number to be judged even though there is no time to subtract from. Words
/// for a bus at the stop — `即將到達`, `<1 分鐘` — count as no seconds at all.
int? etaSecondsAway(BusEta eta) {
  final DateTime? time = eta.eta;
  if (time != null) return time.difference(DateTime.now().toUtc()).inSeconds;
  final String? literal = proprietaryMinutesLabel(eta);
  if (literal == null) return null;
  final Match? digits = RegExp(r'\d+').firstMatch(literal);
  if (digits != null) {
    final int? minutes = int.tryParse(digits.group(0) ?? '');
    return minutes == null ? null : minutes * 60;
  }
  return _literalUnderOneMinute(literal) ? 0 : null;
}

/// The minutes this row still has to run, worked out from the row itself.
int? etaMinutesAway(BusEta eta) {
  final int? seconds = etaSecondsAway(eta);
  return seconds == null ? null : seconds ~/ 60;
}

/// How far ahead a departure has to be before a Citybus `已到達` or `即將到達`
/// beside it is taken to describe the bus in front rather than this one.
///
/// The boards answer where the bus they last saw at the stop is, and a row
/// sixty-one seconds out cannot already be there, so from that long on those
/// words describe another bus. Under a minute they are the same moment the clock
/// names, read two ways, and the row keeps them.
const int staleArrivedStatusSeconds = 61;

/// Whether the row's status says its bus is at the stop, arrived or arriving.
bool _statusSaysHere(BusEta eta) => _statusArrived(eta) || _statusArriving(eta);

/// Whether the row's own clock is far enough out that the board's words for a bus
/// at the stop cannot be this departure's.
bool _boardIsStale(BusEta eta) {
  final int? seconds = etaSecondsAway(eta);
  return seconds != null && seconds >= staleArrivedStatusSeconds;
}

/// Whether that claim is past the shelf life [staleArrivedStatusSeconds] gives it.
bool _statusIsStale(BusEta eta) => _statusSaysHere(eta) && _boardIsStale(eta);

/// The live status a row shows, or null when the feed's words cannot be this
/// departure's.
///
/// A departure a minute or more out that still comes back `已到達` or `即將到達`
/// drops those words: the bus is not here yet, and a reader who sees both trusts
/// the clock. The row then counts down from its own clock, so nothing is lost but
/// the claim.
String? etaStatusLabel(BusEta eta, String language) {
  final String? status = eta.status(language);
  if (status == null) return null;
  if (eta.company != BusCompany.ctb) return status;
  return _statusIsStale(eta) ? null : status;
}

/// The words a compact tile shows for a row that has no departure at all.
///
/// KMB's own board explains its silence — route 96 answers `暫時沒有預定班次` /
/// `No scheduled departure at this moment` at every hour it is not running — and
/// that explanation belongs on the route page, where the reader asked about this
/// route. On a home tile, a nearby row or a pinned stop it is a sentence where a
/// time belongs and reads as a fault, so the tile says `--` instead.
String compactNoDepartureLabel(BusEta? notice, String language) {
  if (notice == null) return '--';
  if (notice.kmbProprietary) return '--';
  final String text = notice.remark(language).trim();
  return text.isEmpty ? '--' : text;
}

/// The wording of the trip the row's bus runs, when it is not the page's own.
///
/// The board stamps every row with the service type of the bus serving it
/// (`bus_service_type`), and KMB's own route data names each of those types:
/// B10 towards 皇崗口岸 runs `04` on the departures that skip 青衣站, which it
/// calls `不經青衣`. A row says that on the line under it, which is where Citybus'
/// trip wording already sits; the page's own trip is named in the bar above, so
/// a bus on that trip adds nothing.
String? rowTripDescription(
  BusEta eta,
  int? pageServiceType,
  Map<int, String> byServiceType,
) {
  final int? serviceType = eta.busServiceType;
  if (serviceType == null || serviceType == pageServiceType) return null;
  final String text = (byServiceType[serviceType] ?? '').trim();
  return text.isEmpty ? null : text;
}

/// The minute portion of an ETA row.
///
/// Citybus proprietary rows keep their literal minute text and special states.
/// Other rows show a dash once the ETA is at or before now, and "<1" for a
/// future arrival less than a minute away.
String? etaWaitLabel(
  BusEta eta,
  AppSettings settings,
  int? minutes, {
  bool atOrigin = false,
  bool shortMinuteUnit = false,
}) {
  final String minuteUnit = settings.text(shortMinuteUnit ? '分' : '分鐘', 'min');
  final bool citybusProprietary = _isCitybusProprietary(eta);
  if (_isKmbProprietary(eta)) {
    if (etaArrivedAtStop(eta)) {
      return settings.text('已到達', 'Arrived');
    }
    if (minutes != null && minutes < 1) {
      return eta.distanceKm != null ? '<1 $minuteUnit' : '- $minuteUnit';
    }
    return etaMinuteWaitLabel(eta.eta, minuteUnit);
  }
  if (!citybusProprietary) {
    if (atOrigin &&
        minutes != null &&
        minutes < 1 &&
        eta.company != BusCompany.ctb) {
      return settings.text('即場開出', 'Departing now');
    }
    return etaMinuteWaitLabel(eta.eta, minuteUnit);
  }

  return citybusWaitLabel(
    eta,
    minutes,
    minuteUnit,
    shortMinuteUnit: shortMinuteUnit,
  );
}

/// The minute portion of a Citybus proprietary row.
///
/// The popup answers words of its own — `9 分鐘`, `即將到達`, and the `已到達`
/// status shown in place of a countdown — beside a clock for the same bus. Its
/// words are the answer while they can be this departure's; past a minute out
/// they describe the bus in front (see [staleArrivedStatusSeconds]), so the clock
/// counts down instead.
String? citybusWaitLabel(
  BusEta eta,
  int? minutes,
  String minuteUnit, {
  bool shortMinuteUnit = false,
}) {
  final bool boardIsStale = _boardIsStale(eta);
  final String? literal = proprietaryMinutesLabel(eta);
  final bool literalSaysHere =
      literal != null && _literalUnderOneMinute(literal);
  if (_statusArrived(eta) && !boardIsStale) return null;
  if (_statusLeaving(eta)) {
    return '- $minuteUnit';
  }
  final bool underOne =
      (minutes != null && minutes < 1) || (!boardIsStale && literalSaysHere);
  if (underOne) {
    return etaUnderOneWaitLabel(eta.distanceKm != null, minuteUnit);
  }
  if (literal != null && !(boardIsStale && literalSaysHere)) {
    return shortMinuteUnit ? literal.replaceAll('分鐘', '分') : literal;
  }
  if (minutes == null) return null;
  return '$minutes $minuteUnit';
}

String etaUnderOneWaitLabel(bool hasDistance, String minuteUnit) {
  return hasDistance ? '<1 $minuteUnit' : '- $minuteUnit';
}

String? etaMinuteWaitLabel(
  DateTime? etaTime,
  String minuteUnit, {
  DateTime? now,
}) {
  if (etaTime == null) return null;
  final DateTime reference = (now ?? DateTime.now()).toUtc();
  final Duration difference = etaTime.toUtc().difference(reference);
  if (difference.inMicroseconds <= 0) return '- $minuteUnit';
  if (difference.compareTo(const Duration(minutes: 1)) < 0) {
    return '<1 $minuteUnit';
  }
  return '${difference.inMinutes} $minuteUnit';
}

/// Changes whenever the base ETA content changes, excluding live status.
String etaDisplayKey(BusEta eta) {
  return <String>[
    eta.company.name,
    eta.etaSeq.toString(),
    eta.eta?.millisecondsSinceEpoch.toString() ?? '',
    eta.remarkZh,
    eta.remarkEn,
    eta.scheduled.toString(),
    eta.platform ?? '',
    eta.destZh,
    eta.destEn,
    eta.proprietaryTime ?? '',
    eta.proprietaryMinutes ?? '',
  ].join('|');
}

/// Changes whenever the appended live status or distance changes.
String etaLiveStatusKey(BusEta eta) {
  return <String>[
    eta.statusZh ?? '',
    eta.statusEn ?? '',
    eta.distanceKm?.toString() ?? '',
    eta.solarPowered.toString(),
    eta.occupancyPercent?.toString() ?? '',
    eta.occupancyMinPercent?.toString() ?? '',
    eta.occupancyMaxPercent?.toString() ?? '',
    eta.doubleWheelchair.toString(),
    eta.kmbProprietary.toString(),
  ].join('|');
}
