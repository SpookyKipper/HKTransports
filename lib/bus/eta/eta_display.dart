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
bool etaBusAtStop(BusEta eta) {
  if (etaArrivedAtStop(eta)) return true;
  final double? distance = etaReadableDistanceKm(eta);
  if (distance != null && distance <= 0) return true;
  final String text = '${eta.statusZh ?? ''} ${eta.statusEn ?? ''}'
      .toLowerCase();
  return _statusArrived(eta) ||
      _statusLeaving(eta) ||
      text.contains('departing');
}

/// How far ahead a departure has to be before a distance that says it is at the
/// stop is taken to describe another bus.
const int staleDistanceMinutes = 10;

/// The distance a row reports, or null when the board's number cannot be this
/// departure's.
///
/// A stop's board answers where the bus it last saw at that stop is, so a
/// departure still ten minutes out can come back with `0.0 公里` — the bus in
/// front, already at the stop. Every reader of a distance takes it from here, so
/// a number the list will not print is a number nothing else acts on: the
/// upstream scan reads such a row by its clock alone, and the stop the distance
/// seemed to prove reached is not reached. Without that, a bus ten minutes away
/// waved at the stop it was measured at. [unarrivedDistanceKm] is the same tenth
/// of a kilometre the walk treats as road still to drive, so a bus a few streets
/// away keeps its number.
double? etaReadableDistanceKm(BusEta eta) {
  final double? distance = eta.distanceKm;
  if (distance == null || distance >= unarrivedDistanceKm) return distance;
  final int? minutes = etaMinutesAway(eta);
  if (minutes != null && minutes >= staleDistanceMinutes) return null;
  return distance;
}

/// The distance a row shows, or null when the board's reading cannot be this
/// departure's.
///
/// Printed next to the clock a distance of `0.0 公里` on a departure ten minutes
/// out reads as a contradiction, a bus ten minutes away that is already here, so
/// the row leaves it out; see [etaReadableDistanceKm].
String? etaDistanceLabel(BusEta eta, String language) {
  if (etaReadableDistanceKm(eta) == null) return null;
  return eta.distanceLabel(language);
}

/// The minutes this row still has to run, worked out from the row itself.
///
/// The clock is the row's own when the feed sends one. Citybus' popup can answer
/// only `9 分鐘` with no clock at all, and then the count is read from those words:
/// a board saying nine minutes is nine minutes away, and the readings below need
/// that number to be judged even though there is no time to subtract from.
int? etaMinutesAway(BusEta eta) {
  final DateTime? time = eta.eta;
  if (time != null) return time.difference(DateTime.now().toUtc()).inMinutes;
  final String? literal = proprietaryMinutesLabel(eta);
  if (literal == null) return null;
  final Match? digits = RegExp(r'\d+').firstMatch(literal);
  if (digits != null) return int.tryParse(digits.group(0) ?? '');
  return _literalUnderOneMinute(literal) ? 0 : null;
}

/// How far ahead a departure has to be before a Citybus `已到達` beside it is
/// taken to describe the bus in front rather than this one.
const int staleArrivedStatusMinutes = 3;

/// The live status a row shows, or null when the feed's words cannot be this
/// departure's.
///
/// Citybus answers where the bus last seen at the stop is, so a departure three
/// minutes or more out can still come back `已到達`. The row drops those words at
/// that distance: the bus is not here yet, and a reader who sees both stops
/// trusting the clock. A closer departure keeps them, because a board that says
/// the bus is at the stop and a clock that says a minute is the same moment read
/// two ways.
String? etaStatusLabel(BusEta eta, String language) {
  final String? status = eta.status(language);
  if (status == null) return null;
  if (eta.company != BusCompany.ctb) return status;
  final int? minutes = etaMinutesAway(eta);
  if (minutes != null &&
      minutes >= staleArrivedStatusMinutes &&
      _statusArrived(eta)) {
    return null;
  }
  return status;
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

  if (_statusArrived(eta)) return null;
  final String? literal = proprietaryMinutesLabel(eta);
  final bool underOne =
      (minutes != null && minutes < 1) ||
      (literal != null && _literalUnderOneMinute(literal));
  if (_statusLeaving(eta)) {
    return '- $minuteUnit';
  }
  if (underOne) {
    return etaUnderOneWaitLabel(eta.distanceKm != null, minuteUnit);
  }
  if (literal != null) {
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
