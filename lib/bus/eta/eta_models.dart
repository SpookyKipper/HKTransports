import 'package:hktransports/bus/model/bus_models.dart';

class BusEta {
  const BusEta({
    required this.company,
    required this.eta,
    required this.remarkZh,
    required this.remarkEn,
    required this.destZh,
    required this.destEn,
    required this.etaSeq,
    this.scheduled = false,
    this.platform,
    this.statusZh,
    this.statusEn,
    this.distanceKm,
    this.proprietaryTime,
    this.proprietaryMinutes,
    this.solarPowered = false,
    this.occupancyPercent,
    this.occupancyMinPercent,
    this.occupancyMaxPercent,
    this.doubleWheelchair = false,
    this.kmbProprietary = false,
    this.wheelchair = false,
    this.placeholderEta = false,
    this.otherServiceBus = false,
    this.busServiceType,
  });

  final BusCompany company;
  final DateTime? eta;
  final String remarkZh;
  final String remarkEn;
  final String destZh;
  final String destEn;
  final int etaSeq;
  final bool scheduled;
  final String? platform;

  /// Live ETA status from a proprietary source, for example `未開出`.
  final String? statusZh;
  final String? statusEn;

  /// Distance to the stop reported by a proprietary source.
  final double? distanceKm;

  /// Literal time and minutes strings reported by a proprietary source.
  final String? proprietaryTime;
  final String? proprietaryMinutes;

  /// Whether the source row marks this vehicle as solar-powered.
  final bool solarPowered;

  /// Midpoint of the passenger-load range reported by the source.
  final int? occupancyPercent;

  /// Lower bound of the passenger-load range.
  final int? occupancyMinPercent;

  /// Upper bound of the passenger-load range.
  final int? occupancyMaxPercent;

  /// Whether the source marks this vehicle as double-wheelchair accessible.
  final bool doubleWheelchair;

  /// Whether the row came from the KMB proprietary ETA feed.
  final bool kmbProprietary;

  /// Whether the vehicle is wheelchair accessible.
  final bool wheelchair;

  /// Set when [isRepeatedPlaceholderClock] proves the `23:59:59` on this row
  /// is the feed's "no departure" placeholder. A lone 23:59:59 that is not
  /// flagged stays a real arrival.
  final bool placeholderEta;

  /// Whether the bus serving this row runs another service type than the route
  /// being read, such as a regular trip answering a special trip's stops.
  ///
  /// KMB reports the type for every row (`bus_service_type`), and it can differ
  /// from the page: `290A` 特別班 from 上秀茂坪 is served at its early stops by
  /// buses running the regular 彩明 trip. A bus on another trip is on another
  /// trip's road, so the distance it reports was measured from that trip's first
  /// stop and cannot be placed along this route's line.
  final bool otherServiceBus;

  /// The service type of the bus serving this row, as the KMB proprietary feed
  /// reports it: 1 for the regular trip, 2 and up for a special one.
  ///
  /// Unlike [otherServiceBus] this keeps the number, because the page shows the
  /// trip type on every row of a line that runs both kinds.
  final int? busServiceType;

  /// Whether the row's bus runs a special trip, or null when the feed did not
  /// say. A line with no special trip has nothing to tell apart, so callers show
  /// this only where the line has variants.
  bool? get isSpecialTrip {
    final int? type = busServiceType;
    if (type == null) return null;
    return type >= 2;
  }

  /// The trip type for a row that reports one, e.g. `特別班`.
  String? tripTypeLabel(String language) {
    final bool? special = isSpecialTrip;
    if (special == null) return null;
    return tripTypeText(special, language);
  }

  String remark(String language) =>
      normalizeEtaStatusText(language == 'en' ? remarkEn : remarkZh, language);

  String dest(String language) => language == 'en' ? destEn : destZh;

  String? status(String language) {
    final String? value = language == 'en' ? statusEn : statusZh;
    if (value == null || value.trim().isEmpty) return null;
    return normalizeEtaStatusText(value, language);
  }

  String? distanceLabel(String language) {
    final double? value = distanceKm;
    if (value == null) return null;
    if (kmbProprietary && value < 0.05) return null;
    final String distance = value.toStringAsFixed(1);
    // The word before the number costs the width of two glyphs in a row that
    // already carries the clock, the trip type and the company.
    return language == 'en' ? '$distance km' : '$distance 公里';
  }

  String? occupancyLabel(String language) {
    final int? value = occupancyPercent;
    if (value == null) return null;
    final int? min = occupancyMinPercent;
    final int? max = occupancyMaxPercent;
    if (min == null || max == null || min == max) {
      return language == 'en' ? '$value% full' : '載客 $value%';
    }
    return language == 'en' ? '$min% - $max% full' : '載客 $min% - $max%';
  }

  bool get hasEta => eta != null;

  BusEta copyWith({
    String? statusZh,
    String? statusEn,
    double? distanceKm,
    String? proprietaryTime,
    String? proprietaryMinutes,
    int? etaSeq,
    bool? solarPowered,
    int? occupancyPercent,
    int? occupancyMinPercent,
    int? occupancyMaxPercent,
    bool? doubleWheelchair,
    bool? kmbProprietary,
    bool? wheelchair,
    bool? placeholderEta,
    bool? otherServiceBus,
    int? busServiceType,
  }) {
    return BusEta(
      company: company,
      eta: eta,
      remarkZh: remarkZh,
      remarkEn: remarkEn,
      destZh: destZh,
      destEn: destEn,
      etaSeq: etaSeq ?? this.etaSeq,
      scheduled: scheduled,
      platform: platform,
      statusZh: statusZh ?? this.statusZh,
      statusEn: statusEn ?? this.statusEn,
      distanceKm: distanceKm ?? this.distanceKm,
      proprietaryTime: proprietaryTime ?? this.proprietaryTime,
      proprietaryMinutes: proprietaryMinutes ?? this.proprietaryMinutes,
      solarPowered: solarPowered ?? this.solarPowered,
      occupancyPercent: occupancyPercent ?? this.occupancyPercent,
      occupancyMinPercent: occupancyMinPercent ?? this.occupancyMinPercent,
      occupancyMaxPercent: occupancyMaxPercent ?? this.occupancyMaxPercent,
      doubleWheelchair: doubleWheelchair ?? this.doubleWheelchair,
      kmbProprietary: kmbProprietary ?? this.kmbProprietary,
      wheelchair: wheelchair ?? this.wheelchair,
      placeholderEta: placeholderEta ?? this.placeholderEta,
      otherServiceBus: otherServiceBus ?? this.otherServiceBus,
      busServiceType: busServiceType ?? this.busServiceType,
    );
  }

  bool hasDepartedAt(
    DateTime now, {
    Duration grace = const Duration(seconds: 30),
  }) {
    final DateTime? time = eta;
    if (time == null) return false;
    return now.toUtc().difference(time.toUtc()) >= grace;
  }

  bool get isScheduledMark {
    final String en = '$remarkEn ${statusEn ?? ''}'.toLowerCase();
    final String zh = '$remarkZh ${statusZh ?? ''}';
    return en.contains('scheduled') ||
        zh.contains('預定') ||
        zh.contains('原定') ||
        zh.contains('未開出') ||
        zh.contains('not yet departed');
  }

  bool get isScheduledLike => scheduled || isScheduledMark;

  /// Whether the source sent a notice instead of a departure, for example
  /// `此路線只於星期一至五提供服務`.
  bool get isNoDeparture =>
      eta == null && isNoDepartureRemark(remarkEn, remarkZh);

  /// The arrival time, or null when the row only carries a service notice or a
  /// placeholder proven by [isRepeatedPlaceholderClock]. Display and upstream
  /// scans use this instead of [eta].
  DateTime? get usableEta {
    final DateTime? time = eta;
    if (time == null || placeholderEta) return null;
    return time;
  }

  /// Whether this row is a departure the app can display as a time.
  bool get hasUsableEta => usableEta != null;

  bool shouldShowScheduleIcon(DateTime now) {
    if (!isScheduledLike) return false;
    final DateTime? time = eta;
    if (time == null) return true;
    if (hasDepartedAt(now)) return false;
    return time.toUtc().difference(now.toUtc()).inMinutes >= 1;
  }

  bool get isDelayedJourney {
    final String en = remarkEn.toLowerCase();
    return en.contains('delayed journey') ||
        remarkZh.contains('受阻於') ||
        remarkZh.contains('受困於');
  }

  String? get delayedFromStopCode {
    if (!isDelayedJourney) return null;
    final Match? match = RegExp(
      r'\(([A-Za-z]{2}\d{3}[a-z]?)\)',
    ).firstMatch(remarkEn.isNotEmpty ? remarkEn : remarkZh);
    return match?.group(1)?.toUpperCase();
  }

  bool canShowDelayedEta({
    required int stopIndex,
    required Map<String, int> stopIndexByCode,
    required int minutes,
  }) {
    if (!isDelayedJourney) return true;
    final String? code = delayedFromStopCode;
    final int? stuckIndex = code == null ? null : stopIndexByCode[code];
    return stuckIndex != null &&
        stopIndex == stuckIndex + 1 &&
        minutes >= 0 &&
        minutes < 5;
  }
}

/// Whether [time] reads `23:59:59` on the Hong Kong clock.
///
/// On its own this is ambiguous: a last departure really can be due at
/// 23:59:59. Only use it to describe a raw feed value; [BusEta.hasUsableEta]
/// decides what to show, because it also needs the stop evidence below.
bool isPlaceholderClock(DateTime? time) {
  if (time == null) return false;
  final DateTime hk = time.toUtc().add(const Duration(hours: 8));
  return hk.hour == 23 && hk.minute == 59 && hk.second == 59;
}

/// Whether the `23:59:59` seen at consecutive stops is the feed's
/// "no departure" placeholder rather than a real arrival.
///
/// A genuine 23:59:59 departure moves along the route, so it only repeats at
/// the origin and the next stop of a circular route. A placeholder repeats at
/// every stop, so matching it two stops away means there is no departure.
///
/// [previousStopClock] and [twoStopsUpstreamClock] are the raw `23:59:59`
/// values seen at the two stops before [clock]'s stop, in route order. A null
/// entry means that stop carried no usable time. Callers handle the expanded
/// stop itself.
bool isRepeatedPlaceholderClock(
  DateTime clock,
  DateTime? previousStopClock,
  DateTime? twoStopsUpstreamClock,
) {
  if (!isPlaceholderClock(clock)) return false;
  if (!isPlaceholderClock(twoStopsUpstreamClock)) return false;
  return isPlaceholderClock(previousStopClock) || previousStopClock == null;
}

/// Whether these remark texts mean the stop has no departure rather than a
/// delayed one, for example `只於星期一至五提供服務`.
bool isNoDepartureRemark(String remarkEn, String remarkZh) {
  final String en = remarkEn.toLowerCase();
  final String zh = remarkZh;
  return en.contains('only operates on') ||
      en.contains('no scheduled departure') ||
      en.contains('no scheduled bus') ||
      en.contains('last bus has departed') ||
      zh.contains('只於') ||
      zh.contains('只提供服務') ||
      zh.contains('沒有預定班次') ||
      zh.contains('没有预定班次') ||
      zh.contains('尾班車已過本站') ||
      zh.contains('尾班车已过本站');
}

String normalizeEtaStatusText(String value, String language) {
  if (language == 'en') {
    return value.replaceAll('Scheduled Bus', 'Scheduled');
  }
  return value.replaceAll('原定班次', '預定班次');
}

/// The words a trip type is written in, e.g. `特別班`.
String tripTypeText(bool special, String language) {
  if (language == 'en') return special ? 'Special' : 'Regular';
  return special ? '特別班' : '常規班';
}

/// The trip a row of [route] belongs to, for the pages that name it.
///
/// KMB's proprietary feed marks every row with the type of the bus serving it
/// (`bus_service_type`), so the row answers for itself. Citybus reports no
/// service type in either feed, and a variant of its line is a separate entry
/// of the same number and bound in this database, so a Citybus row answers with
/// the trip of the page it was opened on: the special entry's stops are the
/// special trip, the regular entry's stops the regular one. The proprietary
/// Citybus popup is asked for that variant's own route id (`rdv`), which is the
/// same trip the page was opened for.
///
/// A row of any other company, or one whose feed named no trip on a page that
/// has only one, says nothing: the label exists to tell rows apart on a line
/// that runs both.
String? etaTripTypeLabel(BusEta eta, RouteEntry route, String language) {
  final String? reported = eta.tripTypeLabel(language);
  if (reported != null) return reported;
  if (eta.company != BusCompany.ctb) return null;
  return tripTypeText(route.isSpecial, language);
}
