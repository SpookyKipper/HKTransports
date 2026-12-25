import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hktransports/bus/citybus/citybus_routelist_reader.dart';
import 'package:hktransports/bus/citybus/citybus_routelist_service.dart';
import 'package:hktransports/bus/eta/citybus_eta_match.dart';
import 'package:hktransports/bus/eta/citybus_eta_status_client.dart';
import 'package:hktransports/bus/eta/clients/ctb_eta_client.dart';
import 'package:hktransports/bus/eta/clients/ferry_eta_client.dart';
import 'package:hktransports/bus/eta/clients/gmb_eta_client.dart';
import 'package:hktransports/bus/eta/clients/kmb_eta_client.dart';
import 'package:hktransports/bus/eta/clients/kmb_eta_v3_client.dart';
import 'package:hktransports/bus/eta/clients/lightrail_eta_client.dart';
import 'package:hktransports/bus/eta/clients/lrtfeeder_eta_client.dart';
import 'package:hktransports/bus/eta/clients/mtr_eta_client.dart';
import 'package:hktransports/bus/eta/clients/nlb_eta_client.dart';
import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:hktransports/bus/state/app_settings.dart';

/// How long an answer this service fetched may be reused, given the interval
/// the page refreshes at.
///
/// One cycle, less a second. A page's countdown promises that everything on it
/// was read for the cycle the countdown belongs to, so no memory may outlive
/// one: a row kept from the cycle before makes the countdown run out with
/// nothing changing on screen. The Citybus proprietary popup was kept for a
/// flat 90 seconds, which is three cycles at the default interval.
///
/// A second is taken off because the tick lands one request's latency after the
/// answer was stored: an answer kept for a whole interval is still inside it at
/// the next tick, and would be reused on every tick after that.
///
/// The memory still spans one scan, which is what keeps the banner and the
/// marker from reading the same stop twice.
Duration cycleCacheTtl(int refreshSeconds) =>
    Duration(seconds: refreshSeconds.clamp(5, 120)) -
    const Duration(seconds: 1);

class EtaService {
  EtaService({
    String language = 'zh',
    AppSettings? settings,
    BusDatabase? Function()? databaseProvider,
    KmbEtaV3Client? kmbV3,
    bool Function()? kmbEtaAllowed,
  }) : _language = language,
       _settings = settings,
       _databaseProvider = databaseProvider,
       _kmbV3 = kmbV3 ?? KmbEtaV3Client(),
       _kmbEtaAllowed = kmbEtaAllowed;

  String _language;
  final AppSettings? _settings;
  final BusDatabase? Function()? _databaseProvider;

  final KmbEtaClient _kmb = KmbEtaClient();
  final KmbEtaV3Client _kmbV3;
  final bool Function()? _kmbEtaAllowed;
  final CtbEtaClient _ctb = CtbEtaClient();
  final NlbEtaClient _nlb = NlbEtaClient();
  final GmbEtaClient _gmb = GmbEtaClient();
  final LrtFeederEtaClient _lrtFeeder = LrtFeederEtaClient();
  final MtrEtaClient _mtr = MtrEtaClient();
  final LightRailEtaClient _lightRail = LightRailEtaClient();
  final FerryEtaClient _ferry = FerryEtaClient();
  final CitybusEtaStatusClient _ctbStatus = CitybusEtaStatusClient();

  /// The memory every cached answer gets, see [cycleCacheTtl].
  Duration get _cacheTtl => cycleCacheTtl(_settings?.refreshSeconds ?? 30);

  final StreamController<EtaStatusUpdate> _statusUpdates =
      StreamController<EtaStatusUpdate>.broadcast();
  final Map<String, _CachedCitybusStatus> _statusCache =
      <String, _CachedCitybusStatus>{};
  final Map<String, _CachedKmbRouteEtas> _kmbRouteCache =
      <String, _CachedKmbRouteEtas>{};
  final Map<String, Future<Map<int, List<BusEta>>?>> _kmbRouteRequests =
      <String, Future<Map<int, List<BusEta>>?>>{};
  final Map<String, _CachedKmbV3RouteEtas> _kmbV3RouteCache =
      <String, _CachedKmbV3RouteEtas>{};
  final Map<String, Future<KmbRouteEtas?>> _kmbV3RouteRequests =
      <String, Future<KmbRouteEtas?>>{};

  String get language => _language;

  Stream<EtaStatusUpdate> get statusUpdates => _statusUpdates.stream;

  void setLanguage(String language) {
    _language = language == 'en' ? 'en' : 'zh';
  }

  void dispose() {
    _statusUpdates.close();
    unawaited(_ctbStatus.dispose());
  }

  Future<List<BusEta>> fetchRouteStop(RouteEntry route, int seq) async {
    final List<BusCompany> companies = route.sortedCompanies.where((company) {
      final List<String>? stops = route.stops[company];
      return stops != null && seq >= 0 && seq < stops.length;
    }).toList();
    if (companies.isEmpty) return const <BusEta>[];

    int failures = 0;
    final List<Future<List<BusEta>>> tasks = companies.map((company) {
      return _fetchCompany(route, company, seq).catchError((Object error) {
        debugPrint('ETA fetch failed for ${company.name}: $error');
        failures++;
        return <BusEta>[];
      });
    }).toList();

    final List<List<BusEta>> results = await Future.wait(tasks);
    if (failures == companies.length) {
      throw const EtaRequestFailedException();
    }
    final List<BusEta> merged = [];
    for (final List<BusEta> result in results) {
      merged.addAll(result);
    }
    final List<BusEta> tripped = await _nameJointCitybusTrips(
      route,
      seq,
      merged,
    );
    return _normalise(filterJointOperatorEtas(route, tripped));
  }

  /// Lends a Citybus departure the trip type KMB reports for it.
  ///
  /// A line Citybus runs alone has no such answer, so its rows keep no cheaper
  /// guess either: the page shows no trip, because nothing proved one.
  Future<List<BusEta>> _nameJointCitybusTrips(
    RouteEntry route,
    int seq,
    List<BusEta> rows,
  ) async {
    if (!route.companies.contains(BusCompany.ctb) ||
        !route.companies.contains(BusCompany.kmb)) {
      return rows;
    }
    // The two stop lists run in the same order for a joint line, so the index
    // the Citybus row was read at is the index KMB answers with. When they do
    // not line up the rows are left unnamed rather than matched by guesswork.
    final List<String>? ctbStops = route.stops[BusCompany.ctb];
    final List<String>? kmbStops = route.stops[BusCompany.kmb];
    if (ctbStops == null ||
        kmbStops == null ||
        ctbStops.isEmpty ||
        ctbStops.length != kmbStops.length) {
      return rows;
    }
    final Map<int, List<BusEta>>? joint = await fetchKmbJointCitybusRouteEtas(
      route,
    );
    final List<BusEta>? jointRows = joint?[seq];
    if (jointRows == null || jointRows.isEmpty) return rows;
    return labelJointCitybusTrips(rows: rows, jointRows: jointRows);
  }

  /// Open-data KMB route ETAs, keyed by the 1-based stop sequence.
  Future<Map<int, List<BusEta>>?> fetchKmbOpenRouteEtas(RouteEntry route) {
    return _kmbRouteEtas(route, _kmbRouteCacheKey(route));
  }

  /// Proprietary KMB route ETAs, keyed by the 0-based route stop index.
  Future<Map<int, List<BusEta>>?> fetchKmbProprietaryRouteEtas(
    RouteEntry route,
  ) async {
    final KmbRouteEtas? etas = await _fetchKmbRouteAnswer(route);
    return etas?.kmb;
  }

  /// The Citybus departures KMB's proprietary answer lists, by stop index.
  ///
  /// Only the service type of these rows is read: it names the trip of the
  /// Citybus departure they answer for, which Citybus' own board never does.
  Future<Map<int, List<BusEta>>?> fetchKmbJointCitybusRouteEtas(
    RouteEntry route,
  ) async {
    final KmbRouteEtas? etas = await _fetchKmbRouteAnswer(route);
    return etas?.jointCitybus;
  }

  Future<KmbRouteEtas?> _fetchKmbRouteAnswer(RouteEntry route) {
    if (!_kmbV3Enabled) return Future<KmbRouteEtas?>.value();
    return _kmbV3RouteEtas(route, _kmbV3RouteCacheKey(route));
  }

  Future<List<BusEta>> _fetchCompany(
    RouteEntry route,
    BusCompany company,
    int seq,
  ) {
    switch (company) {
      case BusCompany.kmb:
        return _fetchKmbRouteStop(route, company, seq);
      case BusCompany.ctb:
        return _fetchCitybus(route, company, seq);
      case BusCompany.nlb:
        return _fetchNlb(route, company, seq);
      case BusCompany.gmb:
        return _gmb.fetch(
          route: route,
          company: company,
          seq: seq,
          language: _language,
        );
      case BusCompany.lrtfeeder:
        return _lrtFeeder.fetch(
          route: route,
          company: company,
          seq: seq,
          language: _language,
          cacheTtl: _cacheTtl,
        );
      case BusCompany.mtr:
        return _mtr.fetch(
          route: route,
          company: company,
          seq: seq,
          language: _language,
        );
      case BusCompany.lightRail:
        return _lightRail.fetch(
          route: route,
          company: company,
          seq: seq,
          language: _language,
        );
      case BusCompany.sunferry:
      case BusCompany.fortuneferry:
      case BusCompany.hkkf:
        return _ferry.fetch(
          route: route,
          company: company,
          seq: seq,
          database: _databaseProvider?.call(),
        );
    }
  }

  bool get _kmbRouteCacheEnabled => _settings?.upstreamEtaScan ?? false;

  bool get _kmbV3Enabled =>
      _settings?.isProprietaryEnabled(ProprietaryEndpoint.kmbEtaStatus) ==
          true &&
      (_kmbEtaAllowed?.call() ?? true) &&
      _kmbV3.isConfigured;

  Future<List<BusEta>> _fetchKmbRouteStop(
    RouteEntry route,
    BusCompany company,
    int seq,
  ) async {
    if (_kmbV3Enabled) {
      final String key = _kmbV3RouteCacheKey(route);
      final KmbRouteEtas? etas = await _kmbV3RouteEtas(route, key);
      final List<BusEta>? rows = etas?.kmb[seq];
      if (rows != null) return List<BusEta>.of(rows);
    }
    return _fetchPublicKmbRouteStop(route, company, seq);
  }

  Future<List<BusEta>> _fetchPublicKmbRouteStop(
    RouteEntry route,
    BusCompany company,
    int seq,
  ) async {
    if (!_kmbRouteCacheEnabled) {
      return _kmb.fetch(
        route: route,
        company: company,
        seq: seq,
        language: _language,
      );
    }

    final String key = _kmbRouteCacheKey(route);
    final Map<int, List<BusEta>>? bySeq = await _kmbRouteEtas(route, key);
    if (bySeq == null) {
      return _kmb.fetch(
        route: route,
        company: company,
        seq: seq,
        language: _language,
      );
    }
    return _selectKmbRouteStopEtas(bySeq, route, seq);
  }

  void invalidateKmbRouteCache(RouteEntry route) {
    _kmbRouteCache.remove(_kmbRouteCacheKey(route));
    _kmbV3RouteCache.remove(_kmbV3RouteCacheKey(route));
  }

  /// Forgets every proprietary Citybus status, so the next read asks again.
  ///
  /// The popup is remembered for [statusCacheTtl] so that one scan reads a stop
  /// once for the banner and once for the marker. A reload pressed by the user
  /// has to see the feed, not that memory: without this the button only reset
  /// the countdown and drew the same rows back.
  void invalidateCitybusStatuses() => _statusCache.clear();

  String _kmbV3RouteCacheKey(RouteEntry route) {
    return '${route.key}|${route.serviceType}|'
        '${route.boundFor(BusCompany.kmb) ?? ''}|$_language';
  }

  Future<KmbRouteEtas?> _kmbV3RouteEtas(RouteEntry route, String key) async {
    final _CachedKmbV3RouteEtas? cached = _kmbV3RouteCache[key];
    if (cached != null) {
      if (DateTime.now().difference(cached.fetchedAt) <= _cacheTtl) {
        return cached.etas;
      }
      _kmbV3RouteCache.remove(key);
    }

    final Future<KmbRouteEtas?>? running = _kmbV3RouteRequests[key];
    if (running != null) return running;

    final Future<KmbRouteEtas?> future = _kmbV3.fetchRouteEtas(
      route,
      language: _language,
    );
    _kmbV3RouteRequests[key] = future;
    try {
      final KmbRouteEtas? etas = await future;
      if (etas != null) {
        _kmbV3RouteCache[key] = _CachedKmbV3RouteEtas(
          etas: etas,
          fetchedAt: DateTime.now(),
        );
      }
      return etas;
    } finally {
      if (identical(_kmbV3RouteRequests[key], future)) {
        _kmbV3RouteRequests.remove(key);
      }
    }
  }

  String _kmbRouteCacheKey(RouteEntry route) {
    return '${route.key}|${route.serviceType}|'
        '${route.boundFor(BusCompany.kmb) ?? ''}';
  }

  Future<Map<int, List<BusEta>>?> _kmbRouteEtas(
    RouteEntry route,
    String key,
  ) async {
    final _CachedKmbRouteEtas? cached = _kmbRouteCache[key];
    if (cached != null) {
      if (DateTime.now().difference(cached.fetchedAt) <= _cacheTtl) {
        return cached.bySeq;
      }
      _kmbRouteCache.remove(key);
    }

    final Future<Map<int, List<BusEta>>?>? running = _kmbRouteRequests[key];
    if (running != null) return running;

    final Future<Map<int, List<BusEta>>?> future = _kmb.fetchRouteEtas(route);
    _kmbRouteRequests[key] = future;
    try {
      final Map<int, List<BusEta>>? bySeq = await future;
      if (bySeq != null) {
        _kmbRouteCache[key] = _CachedKmbRouteEtas(
          bySeq: bySeq,
          fetchedAt: DateTime.now(),
        );
      }
      return bySeq;
    } finally {
      if (identical(_kmbRouteRequests[key], future)) {
        _kmbRouteRequests.remove(key);
      }
    }
  }

  List<BusEta> _selectKmbRouteStopEtas(
    Map<int, List<BusEta>> bySeq,
    RouteEntry route,
    int seq,
  ) {
    if (bySeq.isEmpty) return const <BusEta>[];
    final int targetSeq = seq + 1;
    int? nearest;
    for (final int value in bySeq.keys) {
      if (nearest == null ||
          (value - targetSeq).abs() < (nearest - targetSeq).abs()) {
        nearest = value;
      }
    }
    if (nearest == null) return const <BusEta>[];
    if (route.companies.length == 1 && nearest != targetSeq) {
      return const <BusEta>[];
    }
    final List<String> stops = route.primaryStops;
    if (stops.length > 1 &&
        stops.first == stops.last &&
        seq == 0 &&
        nearest != targetSeq) {
      return const <BusEta>[];
    }
    return List<BusEta>.of(bySeq[nearest] ?? const <BusEta>[]);
  }

  Future<List<BusEta>> _fetchCitybus(
    RouteEntry route,
    BusCompany company,
    int seq,
  ) {
    return _fetchCitybusOnce(route, company, seq);
  }

  Future<List<BusEta>> _fetchCitybusOnce(
    RouteEntry route,
    BusCompany company,
    int seq,
  ) async {
    final AppSettings? settings = _settings;
    if (settings != null &&
        settings.isProprietaryEnabled(ProprietaryEndpoint.citybusEtaStatus)) {
      return _fetchCitybusProprietary(route, seq);
    }
    return _ctb.fetch(
      route: route,
      company: company,
      seq: seq,
      language: _language,
    );
  }

  Future<List<BusEta>> _fetchCitybusProprietary(
    RouteEntry route,
    int seq,
  ) async {
    final CitybusEtaArguments? args = await CitybusRoutelistService.instance
        .etaArguments(route, seq, _language);
    if (args == null) return const <BusEta>[];

    final List<CitybusEtaStatus> statuses = await _citybusStatuses(
      _statusKey(route, seq),
      args,
    );
    if (statuses.isEmpty) return const <BusEta>[];

    final bool english = _language == 'en';
    final String destination = english ? route.dest.en : route.dest.zh;
    final List<BusEta> result = <BusEta>[];
    for (int index = 0; index < statuses.length; index++) {
      final CitybusEtaStatus status = statuses[index];
      // The popup names the trip's own wording after the destination it serves,
      // and the row shows that wording underneath rather than inside its line.
      final String? note = citybusDestinationNote(
        status.destinationText ?? '',
        destination,
      );
      result.add(
        BusEta(
          company: BusCompany.ctb,
          eta: _parseCitybusTime(status.timeText),
          remarkZh: english ? '' : note ?? '',
          remarkEn: english ? note ?? '' : '',
          destZh: route.dest.zh,
          destEn: route.dest.en,
          etaSeq: index + 1,
          statusZh: status.statusZh,
          statusEn: status.statusEn,
          distanceKm: status.distanceKm,
          proprietaryTime: status.timeText,
          proprietaryMinutes: status.minutesText,
        ),
      );
    }
    return result;
  }

  DateTime? _parseCitybusTime(String? text) {
    final RegExpMatch? match = RegExp(
      r'^(\d{1,2}):(\d{2})$',
    ).firstMatch(text?.trim() ?? '');
    if (match == null) return null;
    final int? hour = int.tryParse(match.group(1) ?? '');
    final int? minute = int.tryParse(match.group(2) ?? '');
    if (hour == null || minute == null || hour > 23 || minute > 59) {
      return null;
    }
    final DateTime hkTime = hkNow();
    DateTime value = DateTime.utc(
      hkTime.year,
      hkTime.month,
      hkTime.day,
      hour,
      minute,
    ).subtract(const Duration(hours: 8));
    final DateTime nowUtc = DateTime.now().toUtc();
    if (value.isBefore(nowUtc.subtract(const Duration(hours: 12)))) {
      value = value.add(const Duration(days: 1));
    }
    return value;
  }

  List<BusEta> applyCachedStatuses(
    RouteEntry route,
    int seq,
    List<BusEta> etas,
  ) {
    final String key = _statusKey(route, seq);
    return applyCitybusStatusesByTime(etas, _cachedStatuses(key));
  }

  Future<List<BusEta>> _fetchNlb(
    RouteEntry route,
    BusCompany company,
    int seq,
  ) {
    return _nlb.fetch(
      route: route,
      company: company,
      seq: seq,
      language: _language,
    );
  }

  List<CitybusEtaStatus>? _cachedStatuses(String key) {
    final _CachedCitybusStatus? cached = _statusCache[key];
    if (cached == null) return null;
    if (DateTime.now().difference(cached.fetchedAt) > _cacheTtl) {
      _statusCache.remove(key);
      return null;
    }
    return cached.statuses;
  }

  /// One stop's proprietary statuses, remembered for [statusCacheTtl].
  ///
  /// The upstream walk reads the same stop for the banner and for the marker,
  /// and the proprietary popup is the most expensive request per stop the app
  /// makes, so a short memory keeps one scan to one read per stop. Rows that
  /// come back empty are not remembered: Citybus drops a stop's arrivals while
  /// it republishes them, and the short retry has to see the next answer.
  Future<List<CitybusEtaStatus>> _citybusStatuses(
    String key,
    CitybusEtaArguments args,
  ) async {
    final List<CitybusEtaStatus>? cached = _cachedStatuses(key);
    if (cached != null) return cached;
    final List<CitybusEtaStatus> statuses = await _ctbStatus.fetch(
      args,
      language: _language,
    );
    if (statuses.isNotEmpty) {
      _statusCache[key] = _CachedCitybusStatus(
        statuses: statuses,
        fetchedAt: DateTime.now(),
      );
    }
    return statuses;
  }

  String _statusKey(RouteEntry route, int seq) => '${route.key}|$seq';

  List<BusEta> _normalise(List<BusEta> input) {
    if (input.isEmpty) return const [];
    // Notice rows such as `此路線只於星期一至五提供服務` carry no departure and
    // must not take the first slot from a real ETA in a joint-operator list.
    final bool hasEta = input.any((eta) => eta.hasUsableEta);
    final List<BusEta> result = hasEta
        ? input.where((eta) => eta.hasUsableEta || !eta.isNoDeparture).toList()
        : input;
    final Map<String, BusEta> deduped = {};
    for (final BusEta eta in result) {
      final int time = eta.usableEta?.millisecondsSinceEpoch ?? 0;
      final String key = '$time|${eta.destEn}|${eta.etaSeq}';
      final BusEta? existing = deduped[key];
      if (existing == null ||
          eta.company.priority < existing.company.priority) {
        deduped[key] = eta;
      }
    }
    final List<BusEta> sorted = deduped.values.toList();
    sorted.sort((a, b) {
      final DateTime? aTime = a.usableEta;
      final DateTime? bTime = b.usableEta;
      if (aTime == null && bTime == null) {
        return a.company.priority.compareTo(b.company.priority);
      }
      if (aTime == null) return 1;
      if (bTime == null) return -1;
      final int timeCompare = aTime.compareTo(bTime);
      if (timeCompare != 0) return timeCompare;
      final int companyCompare = a.company.priority.compareTo(
        b.company.priority,
      );
      if (companyCompare != 0) return companyCompare;
      return a.etaSeq.compareTo(b.etaSeq);
    });
    return sorted;
  }
}

class EtaStatusUpdate {
  const EtaStatusUpdate({required this.routeKey, required this.seq});

  final String routeKey;
  final int seq;
}

class _CachedKmbRouteEtas {
  const _CachedKmbRouteEtas({required this.bySeq, required this.fetchedAt});

  final Map<int, List<BusEta>> bySeq;
  final DateTime fetchedAt;
}

/// One proprietary KMB answer, kept whole so that the Citybus rows it carries
/// stay with the 九巴 rows they were fetched with.
class _CachedKmbV3RouteEtas {
  const _CachedKmbV3RouteEtas({required this.etas, required this.fetchedAt});

  final KmbRouteEtas etas;
  final DateTime fetchedAt;
}

class _CachedCitybusStatus {
  const _CachedCitybusStatus({required this.statuses, required this.fetchedAt});

  final List<CitybusEtaStatus> statuses;
  final DateTime fetchedAt;
}

/// How far apart the two feeds may place the same departure and still be that
/// bus.
///
/// Citybus' board answers minutes remaining, which the app turns into a wall
/// clock, while KMB sends the timetable instant. On 101 at 士美菲路 the same
/// bus read `15:17` on Citybus and `15:19:09` on KMB, so the ten second rule
/// names nothing and even a minute is too tight. Four minutes covers that drift
/// and stays under the headway of a jointly operated line, where the next bus
/// is minutes behind.
const Duration jointCitybusTolerance = Duration(minutes: 4);

/// Names the trip of a Citybus departure from what KMB reports about it.
///
/// A jointly operated line is read from Citybus' own board for its Citybus
/// buses, and that board never names a trip. KMB's proprietary answer lists the
/// same buses, each marked with the service type of the trip it runs: `101X`
/// reads 2, `606X` reads 3, while the regular buses on the same answer read 1.
/// A Citybus row therefore borrows the type of the KMB row announcing the same
/// departure at the same stop, and keeps none when no row matches.
///
/// Each KMB row names one departure only: rows are claimed nearest first, so a
/// stop with two Citybus buses cannot have both wear the first one's trip.
@visibleForTesting
List<BusEta> labelJointCitybusTrips({
  required List<BusEta> rows,
  required List<BusEta> jointRows,
}) {
  if (rows.isEmpty || jointRows.isEmpty) return rows;
  final List<BusEta?> claimed = List<BusEta?>.of(jointRows);
  final List<BusEta> result = <BusEta>[];
  for (final BusEta row in rows) {
    final DateTime? time = row.eta;
    if (row.company != BusCompany.ctb || time == null) {
      result.add(row);
      continue;
    }
    final int match = _nearestJointRow(claimed, time);
    if (match < 0) {
      result.add(row);
      continue;
    }
    final int? serviceType = claimed[match]?.busServiceType;
    claimed[match] = null;
    result.add(
      serviceType == null ? row : row.copyWith(busServiceType: serviceType),
    );
  }
  return result;
}

/// The index of the unclaimed row closest to [time], or -1 when none is close.
int _nearestJointRow(List<BusEta?> jointRows, DateTime time) {
  int nearest = -1;
  Duration closest = jointCitybusTolerance;
  for (int index = 0; index < jointRows.length; index++) {
    final DateTime? jointTime = jointRows[index]?.eta;
    if (jointTime == null) continue;
    final Duration gap = jointTime.difference(time).abs();
    if (gap <= closest) {
      closest = gap;
      nearest = index;
    }
  }
  return nearest;
}

/// Cleans the rows of a jointly operated route.
///
/// Citybus proprietary rows that represent the KMB/LWB half are removed, since
/// they duplicate the KMB open-data entries, and the rows that stay lose a
/// remark that only names an operator's own turn (`九巴時段`), because on a joint
/// line the row already says which company runs it.
@visibleForTesting
List<BusEta> filterJointOperatorEtas(RouteEntry route, Iterable<BusEta> etas) {
  final bool jointWithKmb =
      route.companies.contains(BusCompany.ctb) &&
      route.companies.contains(BusCompany.kmb);
  if (!jointWithKmb) return etas.toList(growable: false);

  final List<BusEta> kmbEtas = etas
      .where((BusEta eta) => eta.company == BusCompany.kmb && eta.eta != null)
      .toList(growable: false);
  return etas
      .where((BusEta eta) {
        if (eta.company != BusCompany.ctb) return true;
        final String status = '${eta.statusZh ?? ''} ${eta.statusEn ?? ''}'
            .toLowerCase();
        if (status.contains('九巴') ||
            status.contains('龍運') ||
            status.contains('kmb') ||
            status.contains('lwb')) {
          return false;
        }
        return !_isDuplicateCitybusJourney(eta, kmbEtas);
      })
      .map(
        (BusEta eta) => isOperatorPeriodRemark(eta.remarkEn, eta.remarkZh)
            ? eta.copyWith(remarkZh: '', remarkEn: '')
            : eta,
      )
      .toList(growable: false);
}

/// Citybus' proprietary board sometimes lists an LWB departure with no operator
/// label, no status, and no Citybus distance. Its clock time can differ from the
/// KMB open-data timestamp by up to a minute because nwp3 only shows minutes.
bool _isDuplicateCitybusJourney(BusEta eta, List<BusEta> kmbEtas) {
  final DateTime? time = eta.eta;
  if (time == null || eta.proprietaryTime == null) return false;
  // A live Citybus vehicle has a distance and is not a scheduled LWB row.
  if (eta.distanceKm != null) return false;

  const Duration duplicateWindow = Duration(seconds: 90);
  for (final BusEta kmb in kmbEtas) {
    final DateTime? kmbTime = kmb.eta;
    if (kmbTime == null) continue;
    if (time.difference(kmbTime).abs() <= duplicateWindow) return true;
  }
  return false;
}

class EtaRequestFailedException implements Exception {
  const EtaRequestFailedException();
}
