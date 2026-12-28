import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hktransports/app/app_transition_page.dart';
import 'package:hktransports/app/page_bar.dart';
import 'package:hktransports/app/app_config.dart';
import 'package:go_router/go_router.dart';
import 'package:hktransports/bus/citybus/citybus_routelist_reader.dart';
import 'package:hktransports/bus/citybus/citybus_routelist_service.dart';
import 'package:hktransports/bus/data/bus_data_updater.dart';
import 'package:hktransports/bus/data/route_path.dart';
import 'package:hktransports/bus/data/route_waypoints.dart';
import 'package:hktransports/bus/data/bus_repository.dart';
import 'package:hktransports/bus/data/route_departures.dart';
import 'package:hktransports/bus/eta/eta_display.dart';
import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/eta/eta_service.dart';
import 'package:hktransports/bus/eta/upstream_eta_scan.dart';
import 'package:hktransports/bus/eta/upstream_walk.dart';
import 'package:hktransports/bus/eta/bus_position_resolver.dart';
import 'package:hktransports/bus/eta/citybus_retry.dart';
import 'package:hktransports/bus/kmb/kmb_route_data_service.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:hktransports/bus/model/route_display_name.dart';
import 'package:hktransports/bus/nlb/nlb_timetable_service.dart';
import 'package:hktransports/bus/notice/route_notice_cache.dart';
import 'package:hktransports/bus/state/app_settings.dart';
import 'package:hktransports/bus/state/pinned_stops.dart';
import 'package:hktransports/bus/ui/citybus_fare_label.dart';
import 'package:hktransports/bus/ui/route_name_subtitle.dart';
import 'package:hktransports/bus/ui/eta_text.dart';
import 'package:hktransports/bus/ui/route_service_description.dart';
import 'package:hktransports/bus/ui/fade_in.dart';
import 'package:hktransports/bus/ui/nlb_fare_label.dart';
import 'package:hktransports/bus/ui/nlb_route_special_tag.dart';
import 'package:hktransports/bus/ui/nlb_stop_landmark.dart';
import 'package:hktransports/bus/ui/proprietary_notices.dart';
import 'package:hktransports/bus/ui/route_map.dart';
import 'package:hktransports/bus/ui/stop_landmark.dart';
import 'package:hktransports/bus/ui/route_group_sheet.dart';
import 'package:hktransports/bus/ui/timetable_sheet.dart';
import 'package:hktransports/location/location_controller.dart';
import 'package:intl/intl.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// Resolves the slug to a route and opens the page on it.
///
/// With the Citybus route database on, a Citybus route is read from that database
/// instead of the bundled data. Citybus numbers a line's two directions on from
/// each other under one route index, so 14's 赤柱炮台 departure starts at sequence
/// 24 while the 嘉亨灣 run above it is 1..23, and the bundled list is read off
/// those numbers. The page is then rebuilt over the departure's own run, under a
/// key that carries it, so its rows and its ETA reads start from the new list
/// rather than a cache of the old one.
class RoutePageRoute extends StatefulWidget {
  const RoutePageRoute({super.key, required this.slug, this.initialStopId});

  final String slug;
  final String? initialStopId;

  @override
  State<RoutePageRoute> createState() => _RoutePageRouteState();
}

class _RoutePageRouteState extends State<RoutePageRoute> {
  RouteEntry? _citybusRoute;
  List<int>? _citybusStopNumbers;
  RouteEntry? _kmbRoute;
  bool _kmbFilling = false;
  RouteDepartures? _departures;

  @override
  void initState() {
    super.initState();
    unawaited(_readCitybusRoute());
    unawaited(_readKmbRoute());
  }

  @override
  void didUpdateWidget(covariant RoutePageRoute oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.slug != widget.slug) {
      _citybusRoute = null;
      _citybusStopNumbers = null;
      _kmbRoute = null;
      _kmbFilling = false;
      _departures = null;
      unawaited(_readCitybusRoute());
      unawaited(_readKmbRoute());
    }
  }

  /// [route] with the road and the name KMB gives it, read from the installed
  /// file rather than asked for.
  ///
  /// The bundled list lags KMB's road, not only KMB's numbers: 49E is in no
  /// bundled list at all, 77 towards 古洞北 is carried as the fifteen stops it
  /// ran before KMB extended it, and 49 towards 青衣碼頭 as the road it drove
  /// before the rerouting through 九龍灣, so the page named the new destination
  /// over the old stops. KMB's own route data is downloaded and kept current by
  /// the update page, and that file is what the page draws: its stop sequence,
  /// its name for the direction and what it charges from each stop, with no
  /// request behind any of it.
  ///
  /// Only a route KMB answers for alone: a jointly operated line keeps the
  /// bundled list, which is the one both operators' rows and ETA reads count
  /// along.
  Future<void> _readKmbRoute() async {
    final AppSettings settings = context.read<AppSettings>();
    if (!settings.isProprietaryEnabled(ProprietaryEndpoint.kmbRouteDatabase)) {
      return;
    }
    final BusRepository repository = context.read<BusRepository>();
    final RouteEntry? route = repository.routeBySlug(widget.slug);
    if (route == null || route.companies.length != 1) return;
    if (!route.companies.contains(BusCompany.kmb)) return;
    setState(() => _kmbFilling = true);
    final KmbRouteRoad? road = await KmbRouteDataService.instance.road(route);
    if (!mounted) return;
    if (road == null || road.stops.isEmpty) {
      setState(() => _kmbFilling = false);
      return;
    }
    final List<String> appStops = <String>[];
    final List<StopEntry> unknown = <StopEntry>[];
    for (final KmbRouteStop stop in road.stops) {
      final String? held = repository.stopById(stop.stopId ?? '')?.id;
      if (held != null) {
        appStops.add(held);
        continue;
      }
      // A stop the app's own list does not answer for still stands somewhere on
      // the road, so it is made a stop of its own from the file's coordinates.
      final StopEntry? entry = _kmbStopEntry(route, stop);
      if (entry != null) {
        unknown.add(entry);
        appStops.add(entry.id);
      }
    }
    if (!mounted) return;
    final List<String> bundled =
        route.stops[BusCompany.kmb] ?? const <String>[];
    // A file built before the schema kept the stop ids cannot place a single
    // stop, and half a road is not the road: the bundled list stands.
    if (appStops.length != road.stops.length || appStops.isEmpty) {
      setState(() => _kmbFilling = false);
      return;
    }
    final bool sameRoad = kmbRoadMatches(
      road: road.stops,
      bundled: bundled,
      stopAt: repository.stopById,
    );
    final Terminal orig = road.orig;
    final Terminal dest = road.dest;
    final bool sameNames =
        orig.en == route.orig.en &&
        orig.zh == route.orig.zh &&
        dest.en == route.dest.en &&
        dest.zh == route.dest.zh;
    // A route whose bundled road and name are KMB's already keeps that entry,
    // and with it the fare column and the alignment drawn from it.
    if (sameRoad && sameNames) {
      setState(() => _kmbFilling = false);
      return;
    }
    // The fares the file keeps for the road it names. Read only where that road
    // is not the bundled one, because the bundled column answers the bundled
    // stops and stops short of the new ones: 77's ends at 太平總站-北區醫院,
    // four stops before 古洞北.
    final List<String>? kmbFares = sameRoad
        ? null
        : _fareColumn(<String?>[
            for (final KmbRouteStop stop in road.stops) stop.fare,
          ]);
    final RouteEntry filled = _withKmb(
      route,
      sameRoad ? bundled : appStops,
      orig: orig,
      dest: dest,
      sameRoad: sameRoad,
      kmbFares: kmbFares,
    );
    repository.registerStops(unknown);
    repository.registerRoutes(<RouteEntry>[filled]);
    setState(() {
      _kmbRoute = filled;
      _kmbFilling = false;
    });
  }

  /// [stop] as a stop of the app, named and placed from KMB's own file.
  ///
  /// The id is the route's own, because the app's stop list holds no stop at
  /// these coordinates: a stop KMB has opened since the data was bundled. It
  /// answers this page and nothing else, and the ETA rows keep being read by
  /// the stop's place on the route.
  StopEntry? _kmbStopEntry(RouteEntry route, KmbRouteStop stop) {
    final double? lat = stop.lat;
    final double? lng = stop.lng;
    if (lat == null || lng == null) return null;
    final String nameZh = stop.nameZh.isEmpty ? stop.nameEn : stop.nameZh;
    final String nameEn = stop.nameEn.isEmpty ? stop.nameZh : stop.nameEn;
    if (nameZh.isEmpty) return null;
    return StopEntry(
      id: 'kmb-${route.route}-${route.serviceType}-${stop.seq}',
      nameEn: nameEn,
      displayEn: nameEn,
      nameZh: nameZh,
      displayZh: nameZh,
      lat: lat,
      lng: lng,
    );
  }

  /// [route] on KMB's road and under KMB's name, without what described the
  /// bundled road when [sameRoad] is false.
  ///
  /// The fare column answers per stop of the bundled list and the alignment by
  /// `gtfsId` is the road that list names, so a route KMB has moved keeps
  /// neither: 77's fares stop at 太平總站-北區醫院, and drawing its old
  /// alignment over the new stops would put the bus on a road it no longer
  /// drives. With no alignment the map joins the stops themselves. Its prices
  /// come back from [kmbFares], which the file keeps for the road it names, so
  /// the column stays.
  RouteEntry _withKmb(
    RouteEntry route,
    List<String> stops, {
    required Terminal orig,
    required Terminal dest,
    required bool sameRoad,
    required List<String>? kmbFares,
  }) {
    return RouteEntry(
      key: route.key,
      slug: route.slug,
      route: route.route,
      serviceType: route.serviceType,
      companies: route.companies,
      orig: orig,
      dest: dest,
      stops: <BusCompany, List<String>>{...route.stops, BusCompany.kmb: stops},
      bound: route.bound,
      seq: stops.length,
      fares: sameRoad ? route.fares : kmbFares,
      faresHoliday: sameRoad ? route.faresHoliday : kmbFares,
      freq: route.freq,
      jt: route.jt,
      journeyTimes: route.journeyTimes,
      gtfsId: sameRoad ? route.gtfsId : null,
      nlbId: route.nlbId,
    );
  }

  /// KMB's fares for a road, or null unless every stop the page draws is priced.
  ///
  /// A column that stops early would leave the stops it does not reach looking
  /// free, and one that skips a stop would price the stop below it as the stop
  /// above, so a single gap drops the whole column.
  List<String>? _fareColumn(List<String?> fares) {
    final List<String> column = <String>[];
    for (int index = 0; index < fares.length - 1; index++) {
      final String? fare = fares[index];
      if (fare == null) return null;
      column.add(fare);
    }
    return column.isEmpty ? null : column;
  }

  Future<void> _readCitybusRoute() async {
    final AppSettings settings = context.read<AppSettings>();
    if (!settings.isProprietaryEnabled(ProprietaryEndpoint.citybusDatabase)) {
      return;
    }
    final BusRepository repository = context.read<BusRepository>();
    final RouteEntry? route = repository.routeBySlug(widget.slug);
    if (route == null || !route.companies.contains(BusCompany.ctb)) return;
    // A jointly operated line draws its rows from the list of the company the
    // page leads with; replacing the other company's list there would leave the
    // rows and their ETA reads on stop lists of different lengths.
    if (route.primaryCompany != BusCompany.ctb) return;
    // Only a departure that is a Citybus row of its own is enriched from it. One
    // that works part of a row is read from the bundled list instead: 101's
    // 聯邦新樓, 卑路乍街 run is the first 33 of the 35 stops Citybus gives that
    // direction, so taking Citybus' answer for it made a 九巴 + 城巴 departure
    // read 城巴 alone, on Citybus' 35 stops, with the direction's other
    // departures nowhere to pick from.
    final String? row = await CitybusRoutelistService.instance.rowKeyFor(
      route,
      settings.language,
    );
    if (row == null) return;
    // The number's departures are Citybus' own rows, which outnumber the bundled
    // list's: 14 runs west to 赤柱 seven ways and the list carries four.
    final RouteDepartures bundled = repository.routeDepartures(route);
    final ({List<RouteEntry> routes, String? destination}) departures =
        await CitybusRoutelistService.instance.departuresFor(
          route,
          settings.language,
          bundled.routes,
        );
    final CitybusRouteData? data = await CitybusRoutelistService.instance
        .routeFor(route, settings.language);
    final List<CitybusStopData> stops =
        data?.stops ?? const <CitybusStopData>[];
    if (!mounted || stops.isEmpty) return;
    final List<int>? numbers = data?.stopNumbers;
    final bool sameStops = listEquals(<String>[
      for (final CitybusStopData stop in stops) stop.stopId,
    ], route.stops[BusCompany.ctb]);
    // The page's own departure as Citybus' row leaves it: the same trip, and the
    // `gtfsId` of the entry that names the road it drives, so the map draws the
    // alignment instead of the straight lines between its stops.
    final List<RouteEntry> own = departures.routes.isEmpty
        ? bundled.routes
        : departures.routes;
    // The picker opens a departure by its slug, so the ones the bundled list does
    // not carry have to answer to theirs.
    repository.registerRoutes(own);
    final RouteEntry current = own.firstWhere(
      (RouteEntry entry) => entry.key == route.key,
      orElse: () => own.first,
    );
    final String? destination = departures.destination;
    setState(() {
      _citybusRoute = sameStops ? current : _withCitybusStops(current, stops);
      _citybusStopNumbers = numbers;
      _departures =
          own.length == bundled.routes.length && departures.routes.isEmpty
          ? null
          : RouteDepartures(
              routes: plainDepartureFirst(own),
              destination: destination == null
                  ? null
                  : Terminal(en: destination, zh: destination),
            );
    });
  }

  /// [route] carrying the departure's own stops and fares from Citybus.
  ///
  /// The bundled fare column answers per stop of the bundled list, so it cannot
  /// be read once the list is another one; Citybus charges the same from a stop
  /// it reaches on any day, so both fare columns are the departure's own.
  RouteEntry _withCitybusStops(RouteEntry route, List<CitybusStopData> stops) {
    final List<String> stopIds = <String>[
      for (final CitybusStopData stop in stops) stop.stopId,
    ];
    final List<String> fares = <String>[];
    for (int index = 0; index < stops.length - 1; index++) {
      final double? fare = stops[index].adultFare;
      if (fare == null || fare <= 0) {
        fares.clear();
        break;
      }
      fares.add(_formatFare(fare));
    }
    final List<String>? usable = fares.length == stopIds.length - 1
        ? fares
        : null;
    return RouteEntry(
      key: route.key,
      slug: route.slug,
      route: route.route,
      serviceType: route.serviceType,
      companies: route.companies,
      orig: route.orig,
      dest: route.dest,
      stops: <BusCompany, List<String>>{
        ...route.stops,
        BusCompany.ctb: stopIds,
      },
      bound: route.bound,
      seq: route.seq,
      fares: usable,
      faresHoliday: usable,
      freq: route.freq,
      jt: route.jt,
      journeyTimes: route.journeyTimes,
      gtfsId: route.gtfsId,
      nlbId: route.nlbId,
    );
  }

  /// A Citybus fare as the bundled column writes it: `12.1`, and `8` for a whole
  /// dollar rather than `8.0`.
  String _formatFare(double fare) {
    final String text = fare.toStringAsFixed(2);
    return text
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }

  @override
  Widget build(BuildContext context) {
    final BusRepository repository = context.watch<BusRepository>();
    final RouteEntry? stored =
        _kmbRoute ?? _citybusRoute ?? repository.routeBySlug(widget.slug);
    if (stored == null) {
      final AppSettings settings = context.watch<AppSettings>();
      return Scaffold(
        appBar: buildPageBar(context, title: settings.text('路線', 'Route')),
        body: Center(child: Text(settings.text('找不到路線', 'Route not found'))),
      );
    }
    // A route KMB carries and the bundled list does not has no stops until its
    // road is read, and a list of nothing is not what the page draws.
    if (_kmbFilling && stored.primaryStops.isEmpty) {
      final AppSettings settings = context.watch<AppSettings>();
      return Scaffold(
        appBar: buildPageBar(
          context,
          title: routeDisplayName(stored, settings.language, fullEnglish: true),
        ),
        body: const Center(child: M3ELoadingIndicator()),
      );
    }
    // What the number runs in this direction. NLB answers with its variants
    // merged into the one line, and the page is then that whole line rather than
    // one departure of it.
    final RouteDepartures departures =
        _departures ?? repository.routeDepartures(stored);
    final RouteEntry route = departures.merged ? departures.primary : stored;
    return _RoutePage(
      key: ValueKey<String>(
        '${route.key}|${route.stops[BusCompany.ctb]?.join(',') ?? ''}'
        '|${_citybusStopNumbers?.join(',') ?? ''}'
        '|${route.stops[BusCompany.kmb]?.length ?? 0}'
        // The map reads its alignment once, when it is built, so the page is a
        // new one when the entry that names it does.
        '|${route.gtfsId ?? ''}',
      ),
      route: route,
      initialStopId: widget.initialStopId,
      stopNumbers: _citybusStopNumbers,
      departures: departures,
    );
  }
}

class _RoutePage extends StatefulWidget {
  const _RoutePage({
    super.key,
    required this.route,
    required this.departures,
    this.initialStopId,
    this.stopNumbers,
  });

  final RouteEntry route;

  /// The number's departures in this direction, or the line its variants were
  /// merged into.
  final RouteDepartures departures;
  final String? initialStopId;

  /// The number each stop prints, where the operator numbers its own stops.
  ///
  /// Citybus counts along the whole line, so a departure that begins partway
  /// along it is numbered from where it begins: 14's 赤柱炮台 departures print
  /// 24 upwards, the same numbers Citybus' own app shows. Empty where the
  /// operator keeps no numbering of its own, and the row prints its place in the
  /// list instead.
  final List<int>? stopNumbers;

  @override
  State<_RoutePage> createState() => _RoutePageState();
}

/// How old a first ETA row may be before the bus at the stop is treated as
/// having left and the next row takes over.
const Duration _staleEta = Duration(seconds: 15);

class _RoutePageState extends State<_RoutePage> {
  static const double _stationGap = 3;
  static const double _stationInnerRadius = 8;
  static const double _autoFocusMaxDistanceMeters = 2000;

  late final AppSettings _settings;
  late final EtaService _etaService;
  StreamSubscription<EtaStatusUpdate>? _statusSubscription;
  final Map<int, List<BusEta>?> _etas = {};
  final Map<int, _CachedRouteStopEtas> _routeStopEtaCache = {};
  final Map<int, Future<List<BusEta>>> _routeStopEtaRequests = {};
  final Set<int> _loading = {};
  final Set<int> _etaFailed = {};
  final GlobalKey<RouteMapState> _mapKey = GlobalKey<RouteMapState>();
  final Map<int, GlobalKey> _stationKeys = {};
  Timer? _timer;
  int? _expandedIndex;
  final ValueNotifier<int> _refreshCountdown = ValueNotifier<int>(0);
  DateTime? _nextRefreshAt;
  UpstreamEtaNotice? _upstreamEtaNotice;
  int _upstreamEtaRequestId = 0;
  ({BusEta eta, int stopIndex, bool atStop})? _mapBusTarget;
  int? _mapBusTargetExpanded;
  int _mapBusTargetRequestId = 0;

  /// Whether the map is drawing the bus right now.
  ///
  /// The map decides it, because a distance that runs past the start of the
  /// line draws no dot even when a row carries one. The bus button is hidden
  /// while this is false: a press could only refit the stop already centred.
  bool _busMarkerVisible = false;
  RoutePath? _mapRoutePath;
  String? _mapRoutePathKey;
  bool _upstreamEtaEnabled = false;
  bool _autoFocusAttempted = false;
  bool _userSelectedStation = false;
  int _citybusShortRetries = 0;

  /// Stop position -> the code KMB prints for it. Empty until KMB answers, and
  /// kept empty for a route whose codes the reader has not enabled.
  Map<int, String> _kmbStopCodes = const <int, String>{};

  /// Service type -> the wording KMB gives that trip, so a row whose bus runs
  /// another trip can say so under itself: B10 towards 皇崗口岸 reads
  /// `04 → 不經青衣`. Empty until KMB's own route data answers, and kept empty
  /// while that data is switched off.
  Map<int, String> _tripWording = const <int, String>{};

  /// What [_tripWording] was read for, so a rebuild asks again only when the
  /// route, the language or the data behind it has changed.
  String? _tripWordingKey;

  bool _kmbStopCodesEnabled = false;
  bool _disposed = false;

  /// What the last notice prefetch was for, so a rebuild asks again only when
  /// the route, the language or one of the two feeds behind it has changed.
  String? _routeNoticePrefetchKey;

  @override
  void initState() {
    super.initState();
    final AppSettings settings = context.read<AppSettings>();
    _settings = settings;
    _upstreamEtaEnabled = settings.upstreamEtaScan;
    settings.addListener(_onSettingsChanged);
    final BusRepository repository = context.read<BusRepository>();
    final AppConfigController appConfig = context.read<AppConfigController>();
    _etaService = EtaService(
      language: settings.language,
      settings: settings,
      databaseProvider: () => repository.database,
      kmbEtaAllowed: () =>
          appConfig.availabilityFor(ProprietaryEndpoint.kmbEtaStatus) ==
          ProprietaryAvailability.supported,
    );
    _statusSubscription = _etaService.statusUpdates.listen(_onStatusUpdate);
    _prefetchNlbPage(settings);
    _prefetchRouteNotices(settings);
    _loadKmbStopCodes();
    _loadTripWording();
    final int initialIndex = widget.route.primaryStops.indexOf(
      widget.initialStopId ?? '',
    );
    if (initialIndex >= 0) {
      _expandedIndex = initialIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _startRefresh(initialIndex);
        _mapKey.currentState?.focusStation(initialIndex);
        _scrollToStation(initialIndex);
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _autoFocusNearestStation();
      });
    }
  }

  /// Asks KMB for the codes it prints beside this route's stops.
  ///
  /// The codes belong to KMB's own route data, so the toggle that turns that
  /// data on owns them too: with it off the app shows no code rather than
  /// reaching for a feed the reader has switched away from.
  void _loadKmbStopCodes() {
    final bool enabled = _settings.isProprietaryEnabled(
      ProprietaryEndpoint.kmbRouteDatabase,
    );
    _kmbStopCodesEnabled = enabled;
    if (!enabled || !widget.route.companies.contains(BusCompany.kmb)) return;
    unawaited(_resolveKmbStopCodes());
  }

  /// The codes KMB prints beside this route's stops.
  ///
  /// KMB's own route data keeps them at the end of each stop name, so the
  /// installed file answers without a request and the chips are there as the
  /// page opens.
  Future<void> _resolveKmbStopCodes() async {
    final Map<int, String>? codes = await KmbRouteDataService.instance
        .stopCodes(widget.route);
    if (!mounted || _disposed || codes == null || codes.isEmpty) return;
    setState(() => _kmbStopCodes = codes);
  }

  /// Reads the wording KMB gives each of this route's trips.
  ///
  /// The words belong to KMB's own route data, so the toggle that turns that
  /// data on owns them too: with it off a row says nothing about its trip rather
  /// than reaching for a file the reader has switched away from.
  void _loadTripWording() {
    final bool enabled = _settings.isProprietaryEnabled(
      ProprietaryEndpoint.kmbRouteDatabase,
    );
    final String key = '${widget.route.key}|${_settings.language}|$enabled';
    if (_tripWordingKey == key) return;
    _tripWordingKey = key;
    if (!enabled || !widget.route.companies.contains(BusCompany.kmb)) {
      if (_tripWording.isNotEmpty) {
        setState(() => _tripWording = const <int, String>{});
      }
      return;
    }
    unawaited(_resolveTripWording(key));
  }

  Future<void> _resolveTripWording(String key) async {
    final Map<int, String>? wording = await KmbRouteDataService.instance
        .serviceDescriptions(widget.route, _settings.language);
    if (!mounted || _disposed || _tripWordingKey != key) return;
    setState(() => _tripWording = wording ?? const <int, String>{});
  }

  void _autoFocusNearestStation() {
    if (_autoFocusAttempted || _userSelectedStation || !mounted) return;
    _autoFocusAttempted = true;
    if (!context.read<AppSettings>().locationEnabled) return;
    // The camera's first move is the flight to that stop, so the map holds the
    // whole-route view back until it is known.
    _mapKey.currentState?.deferOpeningCamera();
    final LocationController location = context.read<LocationController>();
    unawaited(_focusNearestWhenPositionReady(location));
  }

  Future<void> _focusNearestWhenPositionReady(
    LocationController location,
  ) async {
    final Position? position = await location.waitForPosition();
    if (!mounted ||
        position == null ||
        _userSelectedStation ||
        !context.read<AppSettings>().locationEnabled) {
      _mapKey.currentState?.fitWholeRoute();
      return;
    }
    final ({int index, double distance})? nearest = _nearestStation(
      position,
      context.read<BusRepository>(),
    );
    if (nearest == null || nearest.distance > _autoFocusMaxDistanceMeters) {
      _mapKey.currentState?.fitWholeRoute();
      return;
    }
    _applyStationFocus(nearest.index);
  }

  ({int index, double distance})? _nearestStation(
    Position position,
    BusRepository repository,
  ) {
    final List<String> stopIds = widget.route.primaryStops;
    int? nearestIndex;
    double nearestDistance = double.infinity;
    for (int index = 0; index < stopIds.length; index++) {
      final StopEntry? stop = repository.stopById(stopIds[index]);
      if (stop == null) continue;
      final double distance = _distanceMetersToPosition(position, stop);
      if (distance < nearestDistance) {
        nearestDistance = distance;
        nearestIndex = index;
      }
    }
    if (nearestIndex == null) return null;
    return (index: nearestIndex, distance: nearestDistance);
  }

  void _applyStationFocus(int index) {
    if (!mounted) return;
    setState(() => _expandedIndex = index);
    _startRefresh(index);
    _mapKey.currentState?.focusStation(index);
    _scrollToStation(index);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppSettings settings = context.read<AppSettings>();
    _etaService.setLanguage(settings.language);
    _prefetchNlbPage(settings);
    _prefetchRouteNotices(settings);
  }

  void _prefetchNlbPage(AppSettings settings) {
    final RouteEntry route = widget.route;
    if (!route.companies.contains(BusCompany.nlb)) return;
    final bool pageDataEnabled =
        settings.isProprietaryEnabled(ProprietaryEndpoint.nlbProprietaryData) ||
        settings.isProprietaryEnabled(ProprietaryEndpoint.nlbRouteNotices);
    if (!pageDataEnabled) return;
    unawaited(
      NlbTimetableService.instance.prefetchPage(route, settings.language),
    );
  }

  /// Starts the operator reads the page shows above and below the arrivals.
  ///
  /// The service-change banner above the map, the section-fare line under the
  /// last arrival and the notices and fares tabs all wait on a feed that answers
  /// a second later. Reading them as the page opens puts the banner there with
  /// the map instead of letting it drop in underneath, and lets a tab opened
  /// afterwards show what these reads brought back rather than asking the
  /// operator again for lists the page is already holding.
  void _prefetchRouteNotices(AppSettings settings) {
    final RouteEntry route = widget.route;
    final bool kmb =
        route.companies.contains(BusCompany.kmb) &&
        settings.isProprietaryEnabled(ProprietaryEndpoint.kmbAnnouncements);
    final bool citybusRemarks =
        route.companies.contains(BusCompany.ctb) &&
        settings.isProprietaryEnabled(ProprietaryEndpoint.citybusRemarks);
    final bool citybusSpecial =
        route.companies.contains(BusCompany.ctb) &&
        settings.isProprietaryEnabled(
          ProprietaryEndpoint.citybusSpecialNotices,
        );
    final bool citybusRouteNotices =
        route.companies.contains(BusCompany.ctb) &&
        settings.isProprietaryEnabled(ProprietaryEndpoint.citybusRouteNotices);
    final bool nlbRouteNotices =
        route.companies.contains(BusCompany.nlb) &&
        settings.isProprietaryEnabled(ProprietaryEndpoint.nlbRouteNotices);
    final String key =
        '${route.key}|${settings.language}|$kmb|$citybusRemarks'
        '|$citybusSpecial|$citybusRouteNotices|$nlbRouteNotices';
    if (key == _routeNoticePrefetchKey) return;
    _routeNoticePrefetchKey = key;
    // The banner, the notes and the tabs all read these same futures and report
    // a failure in their own way; this call only sets them running, so their
    // errors are taken here rather than left to surface as unhandled ones.
    void start(Future<Object?> read) =>
        unawaited(read.then<void>((_) {}, onError: (Object _) {}));
    if (kmb) {
      start(
        RouteNoticeCache.instance.kmbAnnouncements(
          route,
          zh: settings.isChinese,
        ),
      );
    }
    if (citybusRemarks) {
      start(
        RouteNoticeCache.instance.citybusRemarks(route, zh: settings.isChinese),
      );
    }
    if (citybusSpecial) {
      start(
        RouteNoticeCache.instance.citybusSpecialNotices(
          route,
          zh: settings.isChinese,
        ),
      );
    }
    if (citybusRouteNotices) {
      start(
        RouteNoticeCache.instance.citybusRouteNotices(
          route,
          zh: settings.isChinese,
        ),
      );
    }
    if (nlbRouteNotices) {
      // NLB keeps its own memory, which the notices tab then reads back.
      start(
        NlbTimetableService.instance.fetchRouteNotices(
          route,
          settings.language,
        ),
      );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _settings.removeListener(_onSettingsChanged);
    _timer?.cancel();
    _refreshCountdown.dispose();
    _statusSubscription?.cancel();
    _etaService.dispose();
    super.dispose();
  }

  void _onSettingsChanged() {
    if (!mounted || _disposed) return;
    _prefetchRouteNotices(_settings);
    unawaited(_resolveMapBusTarget());
    if (_settings.isProprietaryEnabled(ProprietaryEndpoint.kmbRouteDatabase) !=
        _kmbStopCodesEnabled) {
      setState(() => _kmbStopCodes = const <int, String>{});
      _loadKmbStopCodes();
    }
    _loadTripWording();
    final bool enabled = _settings.upstreamEtaScan;
    if (enabled == _upstreamEtaEnabled) return;
    _upstreamEtaEnabled = enabled;
    if (!enabled) {
      ++_upstreamEtaRequestId;
      if (_upstreamEtaNotice != null) {
        setState(() => _upstreamEtaNotice = null);
      }
      return;
    }
    final int? index = _expandedIndex;
    if (index != null) {
      unawaited(_fetch(index, scanUpstream: true, useUpstreamCache: false));
    }
  }

  void _onStatusUpdate(EtaStatusUpdate update) {
    if (!mounted || update.routeKey != widget.route.key) return;
    final List<BusEta>? current = _etas[update.seq];
    if (current == null) return;
    final List<BusEta> updated = _etaService.applyCachedStatuses(
      widget.route,
      update.seq,
      current,
    );
    if (identical(updated, current)) return;
    setState(() => _etas[update.seq] = updated);
    unawaited(_resolveMapBusTarget());
  }

  void _startRefresh(
    int index, {
    bool useUpstreamCache = true,
    bool manualReload = false,
  }) {
    _timer?.cancel();
    _citybusShortRetries = 0;
    _fetch(
      index,
      scanUpstream: true,
      useUpstreamCache: useUpstreamCache,
      manualReload: manualReload,
    );
    _nextRefreshAt = DateTime.now().add(
      Duration(seconds: _settings.refreshSeconds),
    );
    _updateRefreshCountdown();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final DateTime now = DateTime.now();
      final DateTime? next = _nextRefreshAt;
      if (next == null) return;
      if (!next.isAfter(now)) {
        _nextRefreshAt = now.add(Duration(seconds: _settings.refreshSeconds));
        _fetch(index, scanUpstream: true, useUpstreamCache: false);
      }
      _updateRefreshCountdown();
    });
  }

  void _updateRefreshCountdown() {
    if (!mounted || _disposed) return;
    final DateTime? next = _nextRefreshAt;
    final int seconds = next == null
        ? 0
        : (next.difference(DateTime.now()).inMilliseconds / 1000).ceil().clamp(
            0,
            999,
          );
    if (_refreshCountdown.value != seconds) {
      _refreshCountdown.value = seconds;
    }
  }

  Widget _buildTextActionButton(
    BuildContext context, {
    required Widget icon,
    required String label,
    required VoidCallback? onPressed,
    String? tooltip,
  }) {
    final Color color = Theme.of(context).colorScheme.onSurfaceVariant;
    return SizedBox(
      height: 40,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: color,
          disabledForegroundColor: color,
          minimumSize: const Size(0, 40),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(width: 24, height: 24, child: Center(child: icon)),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(color: color),
              strutStyle: const StrutStyle(forceStrutHeight: true),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReloadAction(
    BuildContext context,
    AppSettings settings,
    int index,
  ) {
    return ValueListenableBuilder<int>(
      valueListenable: _refreshCountdown,
      builder: (BuildContext context, int seconds, Widget? child) {
        final bool loading = _loading.contains(index);
        return _buildTextActionButton(
          context,
          icon: loading
              ? M3ELoadingIndicator(
                  size: 24,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                )
              : Icon(
                  Icons.refresh,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          label: settings.text('$seconds 秒', '${seconds}s'),
          onPressed: loading
              ? null
              : () => _startRefresh(
                  index,
                  useUpstreamCache: false,
                  manualReload: true,
                ),
          tooltip: settings.text(
            '立即重新整理（$seconds 秒）',
            'Reload now (${seconds}s)',
          ),
        );
      },
    );
  }

  Future<void> _fetch(
    int index, {
    bool scanUpstream = false,
    bool useUpstreamCache = true,
    bool manualReload = false,
  }) async {
    if (_loading.contains(index)) return;
    if (!useUpstreamCache) {
      // A cycle reads nothing from before it, so the countdown running out
      // really does redraw the list: the KMB route answer and the Citybus popup
      // memory both go, and the banner and the marker are worked out from rows
      // fetched after this point.
      _etaService.invalidateKmbRouteCache(widget.route);
      _etaService.invalidateCitybusStatuses();
    }
    // A press also reads nothing from this page's own memory of a stop.
    if (manualReload) {
      _routeStopEtaCache.clear();
    }
    setState(() => _loading.add(index));
    try {
      final List<BusEta> etas = await _fetchRouteStopEtas(index);
      if (!mounted || _disposed) return;
      setState(() {
        _loading.remove(index);
        _etas[index] = etas;
        _etaFailed.remove(index);
      });
      _maybeScheduleCitybusShortRetry(index, etas);
      // The marker reads the same rows the banner does, so it takes the same
      // memory: a press that leaves it reading the page's cache would place the
      // dot from rows fetched before the press.
      unawaited(_resolveMapBusTarget(useCache: useUpstreamCache));
      if (scanUpstream && _expandedIndex == index) {
        unawaited(_scanUpstreamEta(index, useCache: useUpstreamCache));
      }
    } catch (error) {
      debugPrint('ETA refresh failed: $error');
      if (mounted && !_disposed) {
        setState(() {
          _loading.remove(index);
          _etaFailed.add(index);
        });
      }
    }
  }

  void _maybeScheduleCitybusShortRetry(int index, List<BusEta> etas) {
    if (_disposed || index != _expandedIndex) return;
    // The home tiles ask the same question of the same stop, so the rule is
    // shared and only the countdown is owned here.
    if (shouldRetryCitybusShortly(
      routeHasCitybus: routeServesCitybus(widget.route.companies),
      etas: etas,
      refreshSeconds: _settings.refreshSeconds,
      shortRetriesUsed: _citybusShortRetries,
    )) {
      _citybusShortRetries++;
      _nextRefreshAt = DateTime.now().add(citybusShortRetry);
      _updateRefreshCountdown();
      return;
    }
    // A row from Citybus means the feed is publishing again, so the next empty
    // answer is allowed its own retry.
    if (etas.any((BusEta eta) => eta.company == BusCompany.ctb)) {
      _citybusShortRetries = 0;
    }
  }

  Future<List<BusEta>> _fetchRouteStopEtas(
    int index, {
    bool useCache = false,
  }) async {
    final Future<List<BusEta>>? running = _routeStopEtaRequests[index];
    if (running != null) return running;
    if (useCache) {
      final List<BusEta>? cached = _cachedRouteStopEtas(index);
      if (cached != null) return cached;
    }

    final Future<List<BusEta>> future = _etaService.fetchRouteStop(
      widget.route,
      index,
    );
    _routeStopEtaRequests[index] = future;
    try {
      final List<BusEta> etas = await future;
      _routeStopEtaCache[index] = _CachedRouteStopEtas(
        etas: etas,
        fetchedAt: DateTime.now(),
      );
      return etas;
    } finally {
      if (identical(_routeStopEtaRequests[index], future)) {
        _routeStopEtaRequests.remove(index);
      }
    }
  }

  List<BusEta>? _cachedRouteStopEtas(int index) {
    final _CachedRouteStopEtas? cached = _routeStopEtaCache[index];
    if (cached == null) return null;
    // A stop this page read is kept for the cycle it read it in and no longer:
    // a row older than the countdown would describe a bus this cycle has not
    // asked about.
    if (DateTime.now().difference(cached.fetchedAt) >
        cycleCacheTtl(_settings.refreshSeconds)) {
      _routeStopEtaCache.remove(index);
      return null;
    }
    return cached.etas;
  }

  /// The row the app follows as the bus coming to this stop.
  ///
  /// The first row can be past: it can be the bus that has already left. When
  /// it is more than [_staleEta] old and that bus is at the stop, the second
  /// row is the bus still coming, so it takes over.
  BusEta _currentEta(List<BusEta> etas) {
    final BusEta first = etas.first;
    final DateTime? time = first.usableEta;
    if (time == null) return first;
    final bool stale =
        DateTime.now().toUtc().difference(time.toUtc()) >= _staleEta;
    if (!stale || !etaBusAtStop(first) || etas.length < 2) return first;
    return etas[1];
  }

  BusEta? _firstEta(List<BusEta>? etas) {
    for (final BusEta eta in etas ?? const <BusEta>[]) {
      // Service notices carry no departure, so the scan looks past them.
      if (!eta.isNoDeparture && eta.hasUsableEta) return eta;
    }
    return null;
  }

  /// The stop at [index] with any repeated `23:59:59` marked as a placeholder.
  ///
  /// A genuine 23:59:59 departure moves along the route, so it only repeats at
  /// the end of a route. When the same clock also shows two stops away, it is
  /// the feed's "no departure" value and the row must not be shown or scanned
  /// as an arrival. The check looks upstream, or downstream at the terminus
  /// where there is nothing before it.
  List<BusEta>? _etasWithoutPlaceholder(int index) {
    // `_etas` is sparse: it only holds the stops fetched so far, so the route's
    // own stop count is the bound, not the map length.
    final int stopCount = widget.route.primaryStops.length;
    if (index < 0 || index >= stopCount) return null;
    final List<BusEta>? rows = _etas[index];
    if (rows == null || rows.isEmpty) return rows;
    // Only the KMB proprietary feed sends 23:59:59 as a placeholder; open data
    // never does, so its times are left alone. The flag rides on the row.
    final BusEta? first = _firstEta(rows);
    if (first == null || !first.kmbProprietary) return rows;

    /// The first row of a nearby stop, reading the route list rather than the
    /// upstream cache so the check also works for stops never expanded.
    DateTime? clockAt(int stop) {
      if (stop < 0 || stop >= stopCount) return null;
      return _firstEta(_cachedRouteStopEtas(stop) ?? _etas[stop])?.eta;
    }

    if (!isPlaceholderAtStop(
      index: index,
      stopCount: stopCount,
      clockAt: clockAt,
    )) {
      return rows;
    }
    return <BusEta>[
      for (final BusEta row in rows)
        row.etaSeq == first.etaSeq ? row.copyWith(placeholderEta: true) : row,
    ];
  }

  ({BusEta eta, int stopIndex, bool atStop})? _nextBusForMap(
    AppSettings settings,
  ) {
    if (!settings.showBusPosition) return null;
    final ({BusEta eta, int stopIndex, bool atStop})? target = _mapBusTarget;
    if (target == null || _mapBusTargetExpanded != _expandedIndex) return null;
    return target;
  }

  Future<void> _resolveMapBusTarget({bool useCache = true}) async {
    final int requestId = ++_mapBusTargetRequestId;
    final int? index = _expandedIndex;
    final AppSettings settings = _settings;
    if (!mounted || _disposed || index == null || !settings.showBusPosition) {
      _applyMapTarget(requestId, index, null);
      return;
    }
    final List<BusEta>? etas = _etasWithoutPlaceholder(index);
    if (etas == null || etas.isEmpty) {
      _applyMapTarget(requestId, index, null);
      return;
    }

    final BusEta first = _currentEta(etas);
    final DateTime? firstEta = first.usableEta;
    final bool firstIsPast =
        firstEta != null &&
        DateTime.now().toUtc().difference(firstEta.toUtc()) >= _staleEta;
    if (firstIsPast) {
      _applyMapTarget(requestId, index, _mapTargetFor(first, index, settings));
      return;
    }

    // Without upstream scanning the expanded stop's own row and distance are
    // the only inputs. No upstream stop is read, so the previous-stop pin has
    // nothing to check either.
    if (!settings.upstreamEtaScan) {
      _applyMapTarget(requestId, index, _mapTargetFor(first, index, settings));
      return;
    }

    // The marker needs a proprietary distance, so do not walk when the feed
    // that could supply one is off: the answer could not be drawn, and a
    // Citybus walk would spend a request per stop finding that out.
    final bool hasDistanceFeed =
        (widget.route.companies.contains(BusCompany.kmb) &&
            settings.isProprietaryEnabled(ProprietaryEndpoint.kmbEtaStatus)) ||
        (widget.route.companies.contains(BusCompany.ctb) &&
            settings.isProprietaryEnabled(
              ProprietaryEndpoint.citybusEtaStatus,
            ));
    if (!hasDistanceFeed) {
      _applyMapTarget(requestId, index, null);
      return;
    }

    // The same walk the banner reads decides the stop; the row's own distance
    // decides where along the route the dot sits.
    final UpstreamWalk? walk = await _resolveUpstream(
      index,
      useCache: useCache,
    );
    if (!mounted ||
        _disposed ||
        requestId != _mapBusTargetRequestId ||
        _expandedIndex != index) {
      return;
    }
    _applyMapTarget(
      requestId,
      index,
      walk == null ? null : _mapTargetForWalk(walk, settings),
    );
  }

  void _applyMapTarget(
    int requestId,
    int? index,
    ({BusEta eta, int stopIndex, bool atStop})? target,
  ) {
    if (!mounted ||
        _disposed ||
        requestId != _mapBusTargetRequestId ||
        _expandedIndex != index) {
      return;
    }
    setState(() {
      _mapBusTarget = target;
      _mapBusTargetExpanded = index;
    });
  }

  ({BusEta eta, int stopIndex, bool atStop})? _mapTargetFor(
    BusEta eta,
    int stopIndex,
    AppSettings settings, {
    bool forceAtStop = false,
  }) {
    // The marker needs something to place it: a proprietary distance measured
    // on this route's own road, or a stop pin. A bus on another service type
    // reports a distance from its own trip's first stop, which lands anywhere on
    // this line, so it cannot place the dot.
    final bool hasDistance =
        !eta.otherServiceBus && _effectiveDistance(eta) != null;
    final bool supportsMarkers = switch (eta.company) {
      BusCompany.kmb => true,
      BusCompany.ctb => true,
      _ => false,
    };
    if (!supportsMarkers) return null;
    final bool atStop = forceAtStop || etaBusAtStop(eta);
    if (!atStop) {
      if (!hasDistance || eta.isScheduledLike) return null;
    }
    return (eta: eta, stopIndex: stopIndex, atStop: atStop);
  }

  /// The proprietary distance, used as reported.
  ///
  /// Citybus distances used to be shortened by 0.05 km; the live data showed
  /// that adjustment pushing the marker short of the stop, so it was removed.
  double? _effectiveDistance(BusEta? eta) => etaDistanceKm(eta);

  Future<RoutePath?> _mapPath() async {
    final String key = widget.route.key;
    if (_mapRoutePathKey == key && _mapRoutePath != null) {
      return _mapRoutePath;
    }
    final Map<String, dynamic>? waypoints = await RouteWaypoints.fetch(
      widget.route,
    );
    final RoutePath? path = waypoints == null
        ? null
        : RoutePath.fromGeoJson(waypoints);
    if (mounted && !_disposed) {
      _mapRoutePathKey = key;
      _mapRoutePath = path;
    }
    return path;
  }

  StopEtaRows? _rowsForStop(List<BusEta>? list) {
    if (list == null) return null;
    final List<DateTime> times = <DateTime>[
      for (final BusEta row in list)
        if (row.usableEta != null) row.usableEta!,
    ];
    if (times.isEmpty) return null;
    // The row the app follows comes first, so the pairing compares the same
    // bus the list shows.
    final DateTime currentTime = _currentEta(list).usableEta ?? times.first;
    final List<DateTime> rest = <DateTime>[
      for (final DateTime time in times)
        if (time != currentTime) time,
    ]..sort();
    return StopEtaRows(
      first: currentTime,
      second: rest.isEmpty ? null : rest.first,
    );
  }

  double? _routeGapMeters(RoutePath path, int expandedIndex) {
    final BusRepository repository = context.read<BusRepository>();
    final List<String> stopIds = widget.route.primaryStops;
    if (expandedIndex <= 0 || expandedIndex >= stopIds.length) return null;
    final StopEntry? previousStop = repository.stopById(
      stopIds[expandedIndex - 1],
    );
    final StopEntry? expandedStop = repository.stopById(stopIds[expandedIndex]);
    if (previousStop == null || expandedStop == null) return null;
    final RouteProjection? previousProjection = path.project(
      RoutePoint(lat: previousStop.lat, lng: previousStop.lng),
    );
    final RouteProjection? expandedProjection = path.project(
      RoutePoint(lat: expandedStop.lat, lng: expandedStop.lng),
    );
    if (previousProjection == null || expandedProjection == null) return null;
    return (expandedProjection.pathDistance - previousProjection.pathDistance)
        .abs();
  }

  /// Resolves the stop the bus is heading for, once for the expanded stop.
  ///
  /// The banner and the marker both read this answer, so they cannot disagree
  /// about the stop the bus is at. KMB answers every stop from one request and
  /// every other operator one stop at a time; what happens once the rows are in
  /// hand is the same for both.
  ///
  /// Returns null when there is no upstream to walk: MTR, the origin, a stop
  /// with no rows to read, or a stop whose own distances cannot be its
  /// departures'.
  Future<UpstreamWalk?> _resolveUpstream(
    int index, {
    bool useCache = true,
  }) async {
    // Every upstream function checks the toggle itself, so no caller can start
    // a walk while scanning is off.
    if (!_settings.upstreamEtaScan) return null;
    if (index <= 0) return null;
    if (widget.route.companies.contains(BusCompany.mtr)) return null;

    final List<BusEta>? expandedRows = _etasWithoutPlaceholder(index);
    if (expandedRows == null || expandedRows.isEmpty) return null;

    // A stop whose board reports a distance that cannot be the departure beside
    // it has no column to read: the board answered with the bus it last saw
    // there, so every row it printed was read off that same position. Nothing is
    // asked of the stops above — the times at this stop are all there is.
    if (stopDistancesAreStale(expandedRows)) return null;

    // The pin compares the distance left to the expanded stop with the road
    // between the two stops, so the walk needs the route's waypoints.
    final RoutePath? path = await _mapPath();
    final double? gapMeters = path == null
        ? null
        : _routeGapMeters(path, index);

    if (widget.route.companies.contains(BusCompany.kmb)) {
      // KMB answers the whole route from one request, so its times come from
      // that response rather than from one request per stop.
      final Map<int, List<BusEta>>? open = await _etaService
          .fetchKmbOpenRouteEtas(widget.route);
      if (open != null) {
        final bool proprietaryOn = _settings.isProprietaryEnabled(
          ProprietaryEndpoint.kmbEtaStatus,
        );
        final Map<int, List<BusEta>>? proprietary = proprietaryOn
            ? await _etaService.fetchKmbProprietaryRouteEtas(widget.route)
            : null;
        // On a jointly operated line open data answers the Citybus buses with a
        // null `eta`, so those stops carry no time for the walk to read. KMB's
        // answer holds their clock, and it arrives with the rows above.
        final Map<int, List<BusEta>>? relayed = proprietaryOn
            ? await _etaService.fetchKmbJointCitybusRouteEtas(widget.route)
            : null;
        return walkKmbRoute(
          expandedIndex: index,
          stopCount: widget.route.primaryStops.length,
          expandedRows: expandedRows,
          openRouteEtas: open,
          proprietaryRouteEtas: proprietary,
          relayedRouteEtas: relayed,
          upstreamScan: _settings.upstreamEtaScan,
          previousArrived: _rowReportsAtStop(
            proprietary?[index - 1] ?? open[index],
          ),
          previousGapMeters: gapMeters,
        );
      }
    }

    // Every other operator answers per stop. Citybus distances come from its
    // own proprietary popup, so they are only read when that feed is on.
    final bool readDistances =
        widget.route.companies.contains(BusCompany.ctb) &&
        _settings.isProprietaryEnabled(ProprietaryEndpoint.citybusEtaStatus);
    final List<BusEta>? previousRows = await _upstreamStopEtas(
      index - 1,
      useCache: useCache,
    );
    return walkStopByStop(
      expandedIndex: index,
      stopCount: widget.route.primaryStops.length,
      expandedRows: expandedRows,
      fetchStop: (int stop) => _upstreamStopEtas(stop, useCache: useCache),
      rowsOf: _rowsForStop,
      readDistances: readDistances,
      // With the Citybus proprietary feed on, the rows the walk compares are
      // its `HH:mm` popup, which cannot be held to the ten second rule.
      tolerance: readDistances ? minuteRowTolerance : etaRowTolerance,
      upstreamScan: _settings.upstreamEtaScan,
      previousArrived: _rowReportsAtStop(previousRows),
      previousGapMeters: gapMeters,
    );
  }

  /// The rows at a stop above the viewed one, or null when the read fails.
  ///
  /// A failed stop ends the walk rather than inventing a gap, so this never
  /// throws at its caller.
  Future<List<BusEta>?> _upstreamStopEtas(
    int stop, {
    required bool useCache,
  }) async {
    if (stop < 0) return null;
    try {
      return await _fetchRouteStopEtas(stop, useCache: useCache);
    } catch (error) {
      debugPrint('Upstream ETA scan failed at $stop: $error');
      return null;
    }
  }

  /// Whether the row the app follows at a stop reports the bus at that stop.
  bool _rowReportsAtStop(List<BusEta>? rows) {
    final BusEta? row = _firstEta(rows);
    return row != null && etaBusAtStop(row);
  }

  /// Walks upstream for the expanded stop and sets the banner and the marker
  /// from that one answer.
  Future<void> _scanUpstreamEta(int index, {bool useCache = true}) async {
    if (!mounted || !_settings.upstreamEtaScan || _expandedIndex != index) {
      return;
    }
    final int requestId = ++_upstreamEtaRequestId;
    final UpstreamWalk? walk = await _resolveUpstream(
      index,
      useCache: useCache,
    );
    if (!mounted ||
        requestId != _upstreamEtaRequestId ||
        _expandedIndex != index) {
      return;
    }
    if (walk == null) {
      if (_upstreamEtaNotice != null) _setUpstreamEtaNotice(null);
      unawaited(_resolveMapBusTarget());
      return;
    }
    _setMapTargetFromWalk(index, walk);
    final BusEta? current = _firstEta(_etasWithoutPlaceholder(index));
    // A bus standing at the stop above makes this stop the next one it calls
    // at, so the banner has the wording for this stop even when its own row
    // cannot say a bus is coming.
    final bool busAtPreviousStop =
        index > 0 && _rowReportsAtStop(walk.stopRows[index - 1]);
    _setUpstreamEtaNotice(
      upstreamEtaNoticeFrom(
        currentIndex: index,
        target: walk.target,
        etaAtStop: walk.rows[walk.target.stopIndex]?.first,
        scheduled: current?.isScheduledLike ?? false,
        // A row that still waits for its bus is one to wave at; a row the feed
        // has left behind is the bus that has gone.
        viewedStopWaits: etaWaitsForItsBus(current, DateTime.now().toUtc()),
        busAtPrevious: busAtPreviousStop,
        listStartsAtTheOrigin: _listStartsAtTheOrigin,
        originDistanceKm: walk.originDistanceKm,
      ),
    );
  }

  /// Points the marker at the stop the walk resolved.
  ///
  /// The row's own distance decides where along the route the dot sits, and a
  /// pinned stop is reported as at-stop because that is what the pin means.
  void _setMapTargetFromWalk(int index, UpstreamWalk walk) {
    if (!mounted || _disposed || _expandedIndex != index) return;
    _mapBusTarget = _mapTargetForWalk(walk, _settings);
    _mapBusTargetExpanded = index;
  }

  /// The marker for a resolved walk, or null when the row cannot place it.
  ///
  /// The pin holds the dot on the stop above the answer, because that is the
  /// stop the bus is standing on; the answer itself is where it calls next.
  ({BusEta eta, int stopIndex, bool atStop})? _mapTargetForWalk(
    UpstreamWalk walk,
    AppSettings settings,
  ) {
    final int stopIndex = walk.target.heldAt ?? walk.target.stopIndex;
    if (stopIndex < 0) return null;
    // The answer that lands on the list's first item is a bus that has not left
    // it, so it is drawn there at-stop. Where that item is not the line's own
    // first stop, or reports a distance of its own, there is no such bus and no
    // dot to draw; see [originAnswerIsUnconfirmed].
    if (originAnswerIsUnconfirmed(
      stopIndex: walk.target.stopIndex,
      listStartsAtTheOrigin: _listStartsAtTheOrigin,
      originDistanceKm: walk.originDistanceKm,
    )) {
      return null;
    }
    final BusEta? row = firstRowWithTime(walk.stopRows[stopIndex]);
    if (row == null) return null;
    return _mapTargetFor(
      row,
      stopIndex,
      settings,
      forceAtStop: stopIndex == 0 || walk.target.heldAt != null,
    );
  }

  void _setUpstreamEtaNotice(UpstreamEtaNotice? notice) {
    if (!mounted || _disposed) return;
    // The walk that produced this notice also placed the marker, so there is no
    // second resolution to trigger here.
    setState(() => _upstreamEtaNotice = notice);
  }

  void _onExpansionChanged(int index, bool expanded) {
    _userSelectedStation = true;
    if (_disposed) return;
    if (expanded) {
      ++_upstreamEtaRequestId;
      ++_mapBusTargetRequestId;
      setState(() {
        _expandedIndex = index;
        _upstreamEtaNotice = null;
        _mapBusTarget = null;
        _mapBusTargetExpanded = null;
      });
      _startRefresh(index);
      _mapKey.currentState?.focusStation(index);
    } else {
      ++_upstreamEtaRequestId;
      ++_mapBusTargetRequestId;
      setState(() {
        _expandedIndex = null;
        _upstreamEtaNotice = null;
        _loading.remove(index);
        _mapBusTarget = null;
        _mapBusTargetExpanded = null;
      });
      _timer?.cancel();
      _nextRefreshAt = null;
      _citybusShortRetries = 0;
      _refreshCountdown.value = 0;
    }
  }

  void _onMapStationTap(int index) {
    _userSelectedStation = true;
    if (_expandedIndex != index) {
      _onExpansionChanged(index, true);
    } else {
      _mapKey.currentState?.focusStation(index);
    }
    _scrollToStation(index);
  }

  /// Fits the map to the stop and the bus, and says so when there is no bus.
  ///
  /// A row whose distance the route cannot place draws no marker, so the press
  /// would only refit the stop that is already centred and look dead. The
  /// button is hidden in that case, and this stays as the answer for the one
  /// frame where the marker can still go missing under the finger.
  Future<void> _showBusOnMap(int index) async {
    final RouteMapState? map = _mapKey.currentState;
    if (map == null) return;
    final bool shown = await map.focusBusAndStation(index);
    if (!mounted) return;
    if (shown) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(_settings.text('沒有可顯示的巴士位置', 'No bus position to show')),
      ),
    );
  }

  void _onBusMarkerChanged(bool visible) {
    if (visible == _busMarkerVisible) return;
    // The map reports from its own async update, so the rebuild waits for the
    // frame to end instead of marking the tree dirty mid-build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _disposed || visible == _busMarkerVisible) return;
      setState(() => _busMarkerVisible = visible);
    });
  }

  void _scrollToStation(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(const Duration(milliseconds: 300), () {
        if (!mounted) return;
        final BuildContext? stationContext =
            _stationKeys[index]?.currentContext;
        if (stationContext == null) return;
        Scrollable.ensureVisible(
          stationContext,
          duration: const Duration(milliseconds: 300),
          alignment: 0,
        );
      });
    });
  }

  String? _correspondingStopId(
    RouteEntry current,
    RouteEntry reverse,
    int selectedIndex,
    BusRepository repository,
  ) {
    final List<String> currentStops = current.primaryStops;
    final List<String> reverseStops = reverse.primaryStops;
    if (selectedIndex < 0 || selectedIndex >= currentStops.length) {
      return null;
    }
    final String selectedId = currentStops[selectedIndex];
    if (reverseStops.contains(selectedId)) return selectedId;

    final StopEntry? selected = repository.stopById(selectedId);
    if (selected == null || reverseStops.isEmpty) return null;

    final List<StopRef>? physical = repository.database?.stopMap[selectedId];
    if (physical != null) {
      final Set<String> physicalIds = <String>{
        selectedId,
        for (final StopRef ref in physical) ref.stopId,
      };
      for (final String stopId in reverseStops) {
        if (physicalIds.contains(stopId)) return stopId;
      }
    }

    final List<String> named = [
      for (final String stopId in reverseStops)
        if (_sameStopName(selected, repository.stopById(stopId))) stopId,
    ];
    final String? namedStop = _nearestStop(selected, named, repository);
    if (namedStop != null) return namedStop;

    return _nearestStop(selected, reverseStops, repository, maxMeters: 400);
  }

  bool _sameStopName(StopEntry current, StopEntry? other) {
    if (other == null) return false;
    String normalize(String value) =>
        value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    return normalize(current.displayEn) == normalize(other.displayEn) ||
        normalize(current.displayZh) == normalize(other.displayZh);
  }

  String? _nearestStop(
    StopEntry selected,
    Iterable<String> stopIds,
    BusRepository repository, {
    double? maxMeters,
  }) {
    String? nearestId;
    double nearestDistance = double.infinity;
    for (final String stopId in stopIds) {
      final StopEntry? stop = repository.stopById(stopId);
      if (stop == null) continue;
      final double distance = _distanceMeters(selected, stop);
      if (maxMeters != null && distance > maxMeters) continue;
      if (distance < nearestDistance) {
        nearestDistance = distance;
        nearestId = stopId;
      }
    }
    return nearestId;
  }

  double _distanceMeters(StopEntry a, StopEntry b) {
    return _distanceMetersBetween(a.lat, a.lng, b.lat, b.lng);
  }

  double _distanceMetersToPosition(Position position, StopEntry stop) {
    return _distanceMetersBetween(
      position.latitude,
      position.longitude,
      stop.lat,
      stop.lng,
    );
  }

  double _distanceMetersBetween(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    const double metersPerDegree = 111320;
    final double midLat = (lat1 + lat2) / 2 * math.pi / 180;
    final double dy = (lat1 - lat2) * metersPerDegree;
    final double dx = (lng1 - lng2) * metersPerDegree * math.cos(midLat);
    return math.sqrt(dx * dx + dy * dy);
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final BusRepository repository = context.watch<BusRepository>();
    final PinnedStopsController pinned = context.watch<PinnedStopsController>();
    final RouteEntry route = widget.route;
    final List<String> stopIds = route.primaryStops;
    final bool holiday = isHoliday(
      repository.database?.holidays ?? const [],
      hkNow(),
    );
    final List<RouteMapStation> mapStations = [];
    for (int index = 0; index < stopIds.length; index++) {
      final StopEntry? stop = repository.stopById(stopIds[index]);
      if (stop != null) {
        mapStations.add(RouteMapStation(index: index, stop: stop));
      }
    }

    final RouteEntry? reverse = repository.findReverse(route);
    // The number's other departures in this direction: Citybus publishes a
    // special trip as an entry of its own, same number and same bound, so the
    // page offers them as a choice rather than as a separate route.
    final RouteDepartures departures = widget.departures;
    final ({BusEta eta, int stopIndex, bool atStop})? nextBus = _nextBusForMap(
      settings,
    );
    return Scaffold(
      appBar: buildPageBar(
        context,
        title: routeDisplayName(route, settings.language, fullEnglish: true),
        titleTrailing: _RouteTitleMeta(
          company: route.companiesLabel(settings.language),
          special: route.isSpecial
              ? _RouteSpecialTag(label: settings.text('特別班', 'Special'))
              : route.companies.contains(BusCompany.nlb)
              ? NlbRouteSpecialTag(
                  route: route,
                  language: settings.language,
                  enabled: routeNameEnabled(route, settings),
                )
              : null,
        ),
        subtitleWidget: RouteNameSubtitle(
          route: route,
          language: settings.language,
          enabled: routeNameEnabled(route, settings),
          compactAppBar: true,
          // The direction as the operator names it, not as its last stop does:
          // 14 west to 赤柱 is one direction, whatever stop each run ends at.
          text:
              '${settings.text('往', 'to')} '
              '${(departures.destination ?? route.dest).get(settings.language)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        actions: [
          if (reverse != null)
            M3EIconButton(
              tooltip: settings.text('對頭線', 'Reverse route'),
              variant: M3EIconButtonVariant.standard,
              onPressed: () {
                final String? stopId = _expandedIndex == null
                    ? null
                    : _correspondingStopId(
                        route,
                        reverse,
                        _expandedIndex!,
                        repository,
                      );
                final String stopQuery = stopId == null
                    ? ''
                    : '&stop=${Uri.encodeQueryComponent(stopId)}';
                fadeCurrentRouteOut(context);
                context.pushReplacement(
                  '/route/${reverse.slug}?fade=1$stopQuery',
                );
              },
              icon: const Icon(Icons.swap_horiz),
            ),
          M3EIconButton(
            tooltip: settings.text('路線屬性', 'Route Properties'),
            variant: M3EIconButtonVariant.standard,
            onPressed: () =>
                _showTimetable(context, route, _expandedIndex ?? 0),
            icon: const Icon(Icons.info_outline),
          ),
        ],
      ),
      body: Column(
        children: [
          // The number's departures in this direction, one row across the page:
          // the list it opens is as wide as this field, and a departure is a line
          // of description long.
          if (departures.hasVariants)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: _RouteDeparturePicker(
                departures: departures,
                current: route,
                settings: settings,
              ),
            ),
          CitybusSpecialNoticeBanner(route: route),
          KmbServiceChangeBanner(route: route),
          // The selection row above prints the departure's wording, so the same
          // line here would say it twice.
          if (!departures.hasVariants)
            RouteServiceDescription(
              route: route,
              language: settings.language,
              kmbEnabled: settings.isProprietaryEnabled(
                ProprietaryEndpoint.kmbRouteDatabase,
              ),
              citybusEnabled: settings.isProprietaryEnabled(
                ProprietaryEndpoint.citybusDatabase,
              ),
              fallback: '',
              builder: (BuildContext context, String label) {
                if (label.isEmpty) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                );
              },
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, _stationGap),
            child: RouteMap(
              key: _mapKey,
              route: route,
              // A merged line's trips take different roads, and the map draws
              // them all rather than only the one the page opened on.
              variants: departures.variants,
              stations: mapStations,
              onStationTap: _onMapStationTap,
              nextBus: nextBus?.eta,
              busStopIndex: nextBus?.stopIndex,
              busAtStop: nextBus?.atStop ?? false,
              expandedStopIndex: _expandedIndex,
              onBusMarkerChanged: _onBusMarkerChanged,
            ),
          ),
          _RouteUpdateNotice(route: route),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(_stationInnerRadius),
                ),
                child: ListView.builder(
                  scrollCacheExtent: ScrollCacheExtent.pixels(12000),
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: stopIds.length,
                  itemBuilder: (context, index) {
                    final bool isExpanded = _expandedIndex == index;
                    return KeyedSubtree(
                      key: _stationKeys.putIfAbsent(index, () => GlobalKey()),
                      child: _StationExpandable(
                        isExpanded: isExpanded,
                        isFirst: index == 0,
                        isLast: index == stopIds.length - 1,
                        gap: _stationGap,
                        innerRadius: _stationInnerRadius,
                        header: _buildStopHeader(
                          context,
                          repository,
                          route,
                          stopIds,
                          index,
                          holiday,
                          isExpanded,
                          departures.partialStopIds.contains(stopIds[index]),
                          () => _onExpansionChanged(index, !isExpanded),
                        ),
                        body: _buildStopBody(
                          context,
                          route,
                          stopIds,
                          index,
                          pinned,
                        ),
                        onToggle: () => _onExpansionChanged(index, !isExpanded),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The number stop [index] prints: the operator's own where it counts its
  /// stops, and the stop's place in this departure's list otherwise.
  int _stopNumber(int index) {
    final List<int>? numbers = widget.stopNumbers;
    if (numbers == null || index < 0 || index >= numbers.length) {
      return index + 1;
    }
    return numbers[index];
  }

  /// Whether the list opens on the line's own first stop, which only a stop
  /// numbered `1` is.
  ///
  /// Citybus numbers a line's two directions on from each other, so route 14's
  /// 赤柱炮台 departures open at `24` and the twenty-three stops above them are in
  /// no list the scan reads. The walk can then never confirm the origin, and the
  /// answer that lands on the first item says nothing. See
  /// [originAnswerIsUnconfirmed].
  bool get _listStartsAtTheOrigin => _stopNumber(0) == 1;

  Widget _buildStopHeader(
    BuildContext context,
    BusRepository repository,
    RouteEntry route,
    List<String> stopIds,
    int index,
    bool holiday,
    bool expanded,
    bool partial,
    VoidCallback onToggle,
  ) {
    final AppSettings settings = context.watch<AppSettings>();
    final String stopId = stopIds[index];
    final StopEntry? stop = repository.stopById(stopId);
    final String name = stop?.displayName(settings.language) ?? stopId;
    final String? weekdayFare = route.fareAt(index, holiday: false);
    final String? holidayFare = route.fareAt(index, holiday: true);
    final String? fare = holiday ? holidayFare : weekdayFare;
    final String? normalFare = weekdayFare;
    // KMB prints the code on the pole but not in the bundled data, so the
    // feed's answer wins over anything the name carried.
    final String? code = _kmbStopCodes[index] ?? stop?.stationCode;
    final String? platform = stop?.platformCode;
    final bool isTerminus = index == stopIds.length - 1;
    final bool kmbAlightingOnly =
        route.companies.contains(BusCompany.kmb) &&
        (stop?.isAlightingOnly ?? false);

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 40,
            height: 48,
            child: Center(
              child: Text(
                '${_stopNumber(index)}',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    // A stop the line's variants do not all call at: 1 towards
                    // 大澳 skips 梅窩熟食市場 on five of its six trips.
                    if (partial)
                      Text(
                        '[${settings.text('只限部分班次', 'Some trips only')}]',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    if (isTerminus)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          settings.text('總站', 'Terminus'),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onPrimaryContainer,
                              ),
                        ),
                      ),
                    if (route.companies.contains(BusCompany.nlb))
                      NlbFareLabel(
                        route: route,
                        stopIndex: index,
                        language: settings.language,
                        enabled: settings.isProprietaryEnabled(
                          ProprietaryEndpoint.nlbProprietaryData,
                        ),
                        holiday: holiday,
                        fallbackWeekdayFare: weekdayFare,
                        fallbackHolidayFare: holidayFare,
                        alightingOnly: kmbAlightingOnly,
                      )
                    else
                      CitybusFareLabel(
                        route: route,
                        stopIndex: index,
                        language: settings.language,
                        enabled: settings.isProprietaryEnabled(
                          ProprietaryEndpoint.citybusDatabase,
                        ),
                        fallbackFare: fare ?? normalFare,
                        alightingOnly: kmbAlightingOnly,
                      ),
                    if (code != null)
                      Text(
                        '${settings.text('站碼', 'Code')} $code',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.outline,
                        ),
                      ),
                    if (platform != null)
                      Text(
                        '${settings.text('月台', 'Platform')} $platform',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.outline,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          M3EIconButton(
            tooltip: settings.text(
              expanded ? '收起' : '展開',
              expanded ? 'Collapse' : 'Expand',
            ),
            variant: M3EIconButtonVariant.standard,
            size: M3EIconButtonSize.xs,
            inflateHitTarget: false,
            onPressed: onToggle,
            icon: AnimatedRotation(
              turns: expanded ? 0.5 : 0,
              duration: const Duration(milliseconds: 200),
              child: const Icon(Icons.expand_more),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStopBody(
    BuildContext context,
    RouteEntry route,
    List<String> stopIds,
    int index,
    PinnedStopsController pinned,
  ) {
    final AppSettings settings = context.watch<AppSettings>();
    final BusRepository repository = context.watch<BusRepository>();
    // A line that runs special trips says which one every arrival belongs to.
    final bool showTripType = repository.hasServiceVariant(route);
    final bool isPinned = pinned.contains(route.key, index);
    final Color secondaryColor = Theme.of(context).colorScheme.onSurfaceVariant;
    final Map<String, int> stopIndexByCode = {};
    for (int i = 0; i < stopIds.length; i++) {
      final String? code = repository.stopById(stopIds[i])?.stationCode;
      if (code != null) {
        stopIndexByCode.putIfAbsent(code, () => i);
      }
    }
    final UpstreamEtaNotice? notice = _upstreamEtaNotice;
    final List<BusEta>? etas = _etasWithoutPlaceholder(index);
    // A fare note sits under an arrival, at a stop a short hop can still be
    // taken from. A terminus ends the line, so nothing is boarded there, and a
    // stop the feed answers with nothing but notices has no last entry to sit
    // under either.
    final bool hasArrival =
        etas?.any((BusEta eta) => eta.announcesArrival) ?? false;
    final bool showSectionFare = hasArrival && index < stopIds.length - 1;
    // The banner follows the resolved stop, which already excludes a stop the
    // bus has left, so it does not depend on the expanded stop's own time.
    final bool showNotice =
        index > 0 &&
        settings.upstreamEtaScan &&
        notice != null &&
        notice.currentIndex == index;
    final String noticeStopName = showNotice
        ? repository
                  .stopById(stopIds[notice.stopIndex])
                  ?.displayName(settings.language) ??
              stopIds[notice.stopIndex]
        : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (route.companies.contains(BusCompany.nlb))
          NlbStopLandmark(
            route: route,
            stopIndex: index,
            language: settings.language,
            enabled: settings.isProprietaryEnabled(
              ProprietaryEndpoint.nlbProprietaryData,
            ),
          ),
        StopLandmark(
          route: route,
          stopIndex: index,
          language: settings.language,
          kmbEnabled: settings.isProprietaryEnabled(
            ProprietaryEndpoint.kmbRouteDatabase,
          ),
          citybusEnabled: settings.isProprietaryEnabled(
            ProprietaryEndpoint.citybusDatabase,
          ),
        ),
        if (showNotice) ...[
          _UpstreamEtaBanner(
            notice: notice,
            stopName: noticeStopName,
            companies: route.companies,
          ),
          const SizedBox(height: 8),
        ],
        _EtaList(
          route: route,
          loading: _loading.contains(index),
          failed: _etaFailed.contains(index),
          etas: etas,
          showCompany: route.companies.length > 1,
          showTripType: showTripType,
          atOrigin: index == 0,
          stopIndex: index,
          stopIndexByCode: stopIndexByCode,
          tripWording: _tripWording,
        ),
        if (showSectionFare) SectionFareNote(route: route),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (_etas[index] != null)
              _buildReloadAction(context, settings, index),
            const Spacer(),
            if (_busMarkerVisible) ...[
              M3EIconButton(
                tooltip: settings.text('顯示巴士位置', 'Show the bus on the map'),
                icon: const Icon(Icons.directions_bus_outlined),
                variant: M3EIconButtonVariant.standard,
                size: M3EIconButtonSize.xs,
                inflateHitTarget: false,
                onPressed: () => _showBusOnMap(index),
              ),
              const SizedBox(width: 4),
            ],
            M3EIconButton(
              tooltip: settings.text('收藏此站', 'Favourite this stop'),
              icon: const Icon(Icons.star_border),
              selectedIcon: const Icon(Icons.star),
              isSelected: repository.isEntryInAnyGroup(route.key, index),
              variant: M3EIconButtonVariant.standard,
              size: M3EIconButtonSize.xs,
              inflateHitTarget: false,
              onPressed: () =>
                  showRouteGroupSheet(context, route, stopSeq: index),
            ),
            const SizedBox(width: 4),
            M3EIconButton(
              tooltip: isPinned
                  ? settings.text('取消釘選', 'Unpin station')
                  : settings.text('釘選', 'Pin station'),
              icon: const Icon(Icons.push_pin_outlined),
              selectedIcon: const Icon(Icons.push_pin),
              isSelected: isPinned,
              variant: M3EIconButtonVariant.standard,
              size: M3EIconButtonSize.xs,
              inflateHitTarget: false,
              onPressed: () =>
                  pinned.toggle(PinnedStation(routeKey: route.key, seq: index)),
            ),
            const SizedBox(width: 4),
            _buildTextActionButton(
              context,
              icon: Icon(Icons.info_outline, color: secondaryColor),
              label: settings.text('車站資訊', 'Stop information'),
              onPressed: () =>
                  _showStopInfo(context, route, stopIds[index], index),
            ),
          ],
        ),
      ],
    );
  }

  void _showStopInfo(
    BuildContext context,
    RouteEntry route,
    String stopId,
    int stopIndex,
  ) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) {
        return _StopInfoSheet(
          route: route,
          stopId: stopId,
          stopIndex: stopIndex,
          stopCode: _kmbStopCodes[stopIndex],
        );
      },
    );
  }

  void _showTimetable(BuildContext context, RouteEntry route, int stopIndex) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      // Keep the sheet draggable only by its handle so vertical gestures reach
      // the NLB timetable WebView instead of being consumed by the sheet.
      enableDrag: false,
      builder: (context) {
        return TimetableSheet(route: route, initialStopIndex: stopIndex);
      },
    );
  }
}

class _RouteTitleMeta extends StatelessWidget {
  const _RouteTitleMeta({required this.company, this.special});

  final String company;
  final Widget? special;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (company.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 140),
            child: Text(
              company,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        if (company.isNotEmpty && special != null) const SizedBox(width: 8),
        ?special,
      ],
    );
  }
}

/// The number's departures in this direction, as a row across the page.
///
/// The same number can be served from more than one origin, and Citybus gives
/// each departure a description of its own. The page shows one of them, so this
/// row is where the reader swaps to another: `M3EDropdownMenu` sizes its panel to
/// its field, and the field is the page's width so each departure's description
/// is read whole.
class _RouteDeparturePicker extends StatefulWidget {
  const _RouteDeparturePicker({
    required this.departures,
    required this.current,
    required this.settings,
  });

  final RouteDepartures departures;
  final RouteEntry current;
  final AppSettings settings;

  @override
  State<_RouteDeparturePicker> createState() => _RouteDeparturePickerState();
}

class _RouteDeparturePickerState extends State<_RouteDeparturePicker> {
  /// The description of each departure's trip, by route key. Read once when the
  /// page opens rather than when the list does, so the rows are complete the
  /// first time they are shown.
  Map<String, String> _descriptions = const <String, String>{};

  final M3EDropdownController<String> _controller =
      M3EDropdownController<String>();

  /// Set while the departure is being put back after a tap that would have
  /// cleared it, so that write is not read as a selection of its own.
  bool _restoring = false;

  /// Whether the departure the page is showing carries a wording of its own.
  bool get _hasDescription =>
      (_descriptions[widget.current.key] ?? '').trim().isNotEmpty;

  /// What the closed row reads: the departure's own wording when it has one,
  /// and where it runs from and to when it does not. The spaces are kept in
  /// Chinese as well — `由 赤柱炮台, 黃麻角道 往 西灣河 (嘉亨灣)`.
  String get _chipLabel {
    final String description = (_descriptions[widget.current.key] ?? '').trim();
    if (description.isNotEmpty) return description;
    final String language = widget.settings.language;
    final String from = widget.settings.text('由', 'from');
    final String to = widget.settings.text('往', 'to');
    return '$from ${widget.current.orig.get(language)} '
        '$to ${widget.current.dest.get(language)}';
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadDescriptions());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _RouteDeparturePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The page opens with the list the bundled data gives it and replaces it
    // with Citybus' own rows when they arrive, so the departures the list names
    // are not the ones it started with: 14 towards 赤柱 begins with two entries
    // and becomes seven, and a wording read for the first two left the other
    // five unnamed.
    final bool sameDepartures = listEquals(
      <String>[
        for (final RouteEntry route in oldWidget.departures.routes) route.key,
      ],
      <String>[
        for (final RouteEntry route in widget.departures.routes) route.key,
      ],
    );
    if (!sameDepartures ||
        oldWidget.current.key != widget.current.key ||
        oldWidget.settings.language != widget.settings.language) {
      unawaited(_loadDescriptions());
    }
  }

  Future<void> _loadDescriptions() async {
    final AppSettings settings = widget.settings;
    final bool kmbEnabled = settings.isProprietaryEnabled(
      ProprietaryEndpoint.kmbRouteDatabase,
    );
    final bool citybusEnabled = settings.isProprietaryEnabled(
      ProprietaryEndpoint.citybusDatabase,
    );
    final Map<String, String> descriptions = <String, String>{};
    for (final RouteEntry route in widget.departures.routes) {
      descriptions[route.key] = await routeServiceDescription(
        route,
        language: settings.language,
        kmbEnabled: kmbEnabled,
        citybusEnabled: citybusEnabled,
      );
    }
    if (!mounted) return;
    setState(() => _descriptions = descriptions);
  }

  void _select(List<M3EDropdownItem<String>> selected) {
    if (_restoring) return;
    // A second tap on the departure the page is showing would clear it and leave
    // the row reading nothing, so it is put straight back: the row always names
    // the departure the page is on.
    if (selected.isEmpty) {
      _restoring = true;
      _controller.selectWhere(
        (M3EDropdownItem<String> item) => item.value == widget.current.slug,
      );
      _restoring = false;
      return;
    }
    final String slug = selected.last.value;
    if (slug == widget.current.slug) return;
    fadeCurrentRouteOut(context);
    context.pushReplacement('/route/$slug?fade=1');
  }

  /// The item's own styling, the one the settings dropdowns use: the widget's
  /// defaults with a lighter surface in light mode.
  M3EDropdownItemStyle _itemStyle(ThemeData theme) => M3EDropdownItemStyle(
    outerRadius: 20,
    backgroundColor: theme.brightness == Brightness.light
        ? theme.colorScheme.surfaceContainerLow
        : null,
  );

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String language = widget.settings.language;
    final M3EDropdownItemStyle itemStyle = _itemStyle(theme);
    return M3EDropdownMenu<String>(
      controller: _controller,
      // The closed field reads the selected item's label, so that one carries the
      // tag; the open list draws its own rows and never shows it.
      items: <M3EDropdownItem<String>>[
        for (final RouteEntry route in widget.departures.routes)
          M3EDropdownItem<String>(
            label: route.key == widget.current.key
                ? _chipLabel
                : '${widget.settings.text('往', 'to')} ${route.dest.get(language)}',
            value: route.slug,
            selected: route.key == widget.current.key,
          ),
      ],
      singleSelect: true,
      showChipAnimation: false,
      // One selected departure, drawn by [selectedItemBuilder]; wrapping keeps it
      // inside the field so the text can be scaled to fit.
      chipStyle: const M3EDropdownChipStyle(wrap: true),
      selectedItemBuilder: (M3EDropdownItem<String> item) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Text(
          item.label,
          maxLines: 1,
          // The departure's own wording keeps the colour the rows print it in;
          // the `由 X 往 Y` a departure without one falls back to stays in the
          // field's own colour.
          style: _hasDescription
              ? TextStyle(color: Theme.of(context).colorScheme.primary)
              : null,
        ),
      ),
      itemStyle: itemStyle,
      itemBuilder:
          (
            M3EDropdownItem<String> item, {
            required bool selected,
            required VoidCallback onTap,
          }) => _departureRow(
            item,
            onTap: onTap,
            selected: selected,
            style: itemStyle,
          ),
      onSelectionChanged: _select,
    );
  }

  /// One departure, drawn the way the widget draws its own items: the item card
  /// in the item colours, the label in the item foreground, the check on the
  /// departure the page is showing, and the origin and description beneath in the
  /// same foreground.
  Widget _departureRow(
    M3EDropdownItem<String> item, {
    required VoidCallback onTap,
    required bool selected,
    required M3EDropdownItemStyle style,
  }) {
    final M3EThemeData m3eTheme = M3ETheme.of(context);
    final M3EColorScheme scheme = m3eTheme.colorScheme;
    final M3EDropdownMenuTheme menuTheme = m3eTheme.dropdownMenuTheme;
    final Color background =
        (selected ? style.selectedBackgroundColor : style.backgroundColor) ??
        (selected
            ? menuTheme.itemSelectedBackgroundColor(scheme)
            : menuTheme.itemBackgroundColor(scheme));
    final Color foreground =
        (selected ? style.selectedTextColor : style.textColor) ??
        (selected
            ? menuTheme.itemSelectedForegroundColor(scheme)
            : menuTheme.itemForegroundColor(scheme));
    final TextStyle labelStyle = menuTheme
        .itemTextStyle(m3eTheme.typeScale, scheme)
        .copyWith(
          color: foreground,
          fontWeight: selected ? FontWeight.w600 : null,
        );
    final TextStyle supportingStyle = m3eTheme.typeScale.bodySmall.copyWith(
      color: M3EColorUtils.withOpacity(foreground, 0.75),
    );
    // The trip's own name keeps the colour the page prints it in further down,
    // so the row and the line under the title read as one fact.
    final TextStyle descriptionStyle = supportingStyle.copyWith(
      color: Theme.of(context).colorScheme.primary,
    );
    final String language = widget.settings.language;
    final RouteEntry route = widget.departures.routes.firstWhere(
      (RouteEntry candidate) => candidate.slug == item.value,
      orElse: () => widget.current,
    );
    final String description = (_descriptions[route.key] ?? '').trim();
    return M3ECard(
      variant: M3ECardVariant.filled,
      color: background,
      elevation: 0,
      width: double.infinity,
      borderRadius: BorderRadius.circular(20),
      padding: style.itemPadding,
      onPressed: onTap,
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      '${widget.settings.text('往', 'to')} '
                      '${route.dest.get(language)}',
                      style: labelStyle,
                    ),
                    // The trip the row is: the app bar says the same of the
                    // departure the page is showing.
                    if (route.isSpecial)
                      _RouteSpecialTag(
                        label: widget.settings.text('特別班', 'Special'),
                      ),
                  ],
                ),
                Text(route.orig.get(language), style: supportingStyle),
                if (description.isNotEmpty)
                  Text(description, style: descriptionStyle),
              ],
            ),
          ),
          if (selected)
            Icon(
              Icons.check_rounded,
              color: foreground,
              size: m3eTheme.resolvedIconTheme.size,
            ),
        ],
      ),
    );
  }
}

class _RouteSpecialTag extends StatelessWidget {
  const _RouteSpecialTag({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 180),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: scheme.onPrimaryContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _UpstreamEtaBanner extends StatelessWidget {
  const _UpstreamEtaBanner({
    required this.notice,
    required this.stopName,
    required this.companies,
  });

  final UpstreamEtaNotice notice;
  final String stopName;
  final List<BusCompany> companies;

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final DateTime eta = notice.eta;
    final DateTime hkTime = eta.toUtc().add(const Duration(hours: 8));
    final String clock = DateFormat('HH:mm').format(hkTime);
    final int minutes = eta.difference(DateTime.now().toUtc()).inMinutes;
    final bool departure = notice.stopIndex == 0;
    final bool nextStopIsViewedStop =
        notice.stopIndex == notice.currentIndex && !departure;
    final bool ferry = companies.any(
      (BusCompany company) =>
          company == BusCompany.sunferry ||
          company == BusCompany.fortuneferry ||
          company == BusCompany.hkkf,
    );
    // MTR here includes Light Rail. MTR Bus (lrtfeeder) still waves.
    final bool rail =
        !ferry &&
        companies.any(
          (BusCompany company) =>
              company == BusCompany.mtr || company == BusCompany.lightRail,
        );
    final String nextStopText = ferry
        ? settings.text('祝旅途愉快', 'Safe travels!')
        : rail
        ? settings.text('請小心月台空隙', 'Please mind the gap')
        : settings.text('準備揚手啦', 'Get ready to wave!');
    final bool willDepart =
        notice.scheduled || eta.isAfter(DateTime.now().toUtc());
    final String text = nextStopIsViewedStop
        ? nextStopText
        : departure
        ? willDepart
              ? _scheduledDepartureText(settings, clock, minutes)
              : settings.text(
                  '下班車已從「$stopName」開出（剩餘 ${notice.remainingStops} 個站）',
                  'Next bus has already departed from $stopName (${notice.remainingStops} stops left)',
                )
        : minutes < 1
        ? settings.text(
            '下班車即將到達「$stopName」（剩餘 ${notice.remainingStops} 個站）',
            'Next bus is arriving at $stopName (${notice.remainingStops} stops left)',
          )
        : _arrivalText(settings, clock, minutes);
    return FadeIn(
      key: ValueKey<String>(
        '${notice.currentIndex}|${notice.stopIndex}|${eta.millisecondsSinceEpoch}|${notice.scheduled}|${settings.etaFormat.name}',
      ),
      duration: const Duration(milliseconds: 300),
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: scheme.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  String _scheduledDepartureText(
    AppSettings settings,
    String clock,
    int minutes,
  ) {
    final int shownMinutes = math.max(0, minutes);
    return switch (settings.etaFormat) {
      EtaFormat.diff => settings.text(
        '下班車將在「$shownMinutes 分鐘後」於「$stopName」開出',
        'Next bus will depart from $stopName in $shownMinutes min',
      ),
      EtaFormat.exact => settings.text(
        '下班車將在「$clock」於「$stopName」開出',
        'Next bus will depart from $stopName at $clock',
      ),
      EtaFormat.mixed => settings.text(
        '下班車將在「$clock - $shownMinutes 分鐘後」於「$stopName」開出',
        'Next bus will depart from $stopName at $clock (in $shownMinutes min)',
      ),
    };
  }

  String _arrivalText(AppSettings settings, String clock, int minutes) {
    return switch (settings.etaFormat) {
      EtaFormat.diff => settings.text(
        '下班車將於「$minutes 分鐘後」到達「$stopName」（剩餘 ${notice.remainingStops} 個站）',
        'Next bus will arrive at $stopName in $minutes min (${notice.remainingStops} stops left)',
      ),
      EtaFormat.exact => settings.text(
        '下班車將於「$clock」到達「$stopName」（剩餘 ${notice.remainingStops} 個站）',
        'Next bus will arrive at $stopName at $clock (${notice.remainingStops} stops left)',
      ),
      EtaFormat.mixed => settings.text(
        '下班車將於「$clock - $minutes 分鐘後」到達「$stopName」（剩餘 ${notice.remainingStops} 個站）',
        'Next bus will arrive at $stopName at $clock (in $minutes min, ${notice.remainingStops} stops left)',
      ),
    };
  }
}

class _EtaList extends StatelessWidget {
  const _EtaList({
    required this.route,
    required this.loading,
    required this.failed,
    required this.etas,
    required this.showCompany,
    required this.showTripType,
    required this.atOrigin,
    required this.stopIndex,
    required this.stopIndexByCode,
    required this.tripWording,
  });

  final RouteEntry route;
  final bool loading;
  final bool failed;
  final List<BusEta>? etas;
  final bool showCompany;

  /// Whether the line runs special trips, so each row names its own.
  final bool showTripType;
  final bool atOrigin;
  final int stopIndex;
  final Map<String, int> stopIndexByCode;

  /// Service type -> the wording KMB gives that trip, for a row whose bus runs
  /// another trip than the page's.
  final Map<int, String> tripWording;

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final List<BusEta> visible = (etas ?? const [])
        .where(
          (eta) =>
              eta.announcesArrival ||
              eta.remark(settings.language).isNotEmpty ||
              eta.status(settings.language) != null,
        )
        .toList();

    if (loading && visible.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Center(child: M3ELoadingIndicator(size: 24)),
      );
    }
    if (failed) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(
          settings.text('請求失敗', 'Request failed'),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      );
    }
    if (visible.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(
          settings.text('暫無到站資料', 'No arrival data'),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (int index = 0; index < visible.length; index++)
          FadeIn(
            key: ValueKey<String>(etaDisplayKey(visible[index])),
            child: _EtaLine(
              route: route,
              rows: etas ?? const <BusEta>[],
              eta: visible[index],
              first: index == 0,
              showCompany: showCompany,
              showTripType: showTripType,
              atOrigin: atOrigin,
              stopIndex: stopIndex,
              stopIndexByCode: stopIndexByCode,
              tripWording: tripWording,
            ),
          ),
      ],
    );
  }
}

class _EtaLine extends StatelessWidget {
  const _EtaLine({
    required this.route,
    required this.rows,
    required this.eta,
    required this.first,
    required this.showCompany,
    required this.showTripType,
    required this.atOrigin,
    required this.stopIndex,
    required this.stopIndexByCode,
    required this.tripWording,
  });

  final RouteEntry route;

  /// Every row the stop answered with, this one included: a distance cannot be
  /// printed without them, because one stale reading takes the stop's with it.
  final List<BusEta> rows;
  final BusEta eta;
  final bool first;
  final bool showCompany;
  final bool showTripType;
  final bool atOrigin;
  final int stopIndex;
  final Map<String, int> stopIndexByCode;
  final Map<int, String> tripWording;

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final Color color = first
        ? Theme.of(context).colorScheme.primary
        : Theme.of(context).colorScheme.onSurfaceVariant;
    final DateTime? time = eta.eta;
    final String remark = eta.remark(settings.language);
    final String company = route.companyLabel(eta.company, settings.language);
    // Only a line with special trips needs to say which one a row belongs to.
    final String? tripType = showTripType
        ? eta.tripTypeLabel(settings.language)
        : null;

    // Words the page cannot place are shown after everything it can, so a feed's
    // new state never pushes the row's own order apart. A row that carries no
    // wording of its own still says the trip its bus runs, when that is another
    // trip than the page's: B10 towards 皇崗口岸 reads `不經青衣` under the
    // departures numbered `04`.
    final String? rowWording = trailingEtaRemark(eta, settings.language);
    final String? note =
        rowWording ??
        rowTripDescription(
          eta,
          int.tryParse(route.serviceType.trim()),
          tripWording,
        );
    // Only the row's own wording leaves the row for the line underneath. A trip
    // named under the row says nothing about the state the row is in, so its
    // `預定班次` stays where it is: B10's first departures towards 皇崗口岸 read
    // `預定班次` and are numbered `04`, and that would have blanked the row.
    final String placedRemark = rowWording == null ? remark : '';

    // The note is the row's own second line rather than a row of its own, so
    // the row keeps the gap above it and gives up the one it would keep from the
    // line under it.
    final EdgeInsets rowPadding = EdgeInsets.only(
      top: 4,
      bottom: note == null ? 4 : 0,
    );

    // A feed writes a trip's own wording after the departure it belongs to —
    // Citybus' `【快速】不停錦田、壆圍及新田`, KMB's `不經青衣` — and the row shows
    // it as a line of its own underneath instead of running it on inside the
    // row, whichever operator sent it. A state of the bus itself, `行程緩慢` or
    // `尾班車`, is not that wording and stays in the row.
    Widget withNote(Widget row) {
      if (note == null) return row;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          row,
          Padding(
            // The note belongs to the row above it, so it takes no room from
            // above and keeps a gap of its own from the row that follows.
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              note,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      );
    }

    if (time == null) {
      final String? proprietary = _proprietaryOnlyLabel(eta, settings);
      final String message = <String>[
        ?tripType,
        if (showCompany && eta.isDelayedJourney) company,
        if (proprietary != null) proprietary,
        if (placedRemark.isNotEmpty) placedRemark,
        if (etaStatusLabel(eta, settings.language) != null)
          etaStatusLabel(eta, settings.language)!,
        if (etaDistanceLabel(rows, eta, settings.language) != null)
          etaDistanceLabel(rows, eta, settings.language)!,
      ].join(' · ');
      return withNote(
        Padding(
          padding: rowPadding,
          child: Text(
            message,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: color),
          ),
        ),
      );
    }

    final DateTime hkTime = time.toUtc().add(const Duration(hours: 8));
    final String clock =
        proprietaryClockLabel(eta) ?? DateFormat('HH:mm').format(hkTime);
    final int minutes = time.difference(DateTime.now().toUtc()).inMinutes;
    final String? wait = etaWaitLabel(
      eta,
      settings,
      minutes,
      atOrigin: atOrigin,
    );

    final String parts = switch (settings.etaFormat) {
      EtaFormat.diff => wait ?? '',
      EtaFormat.exact => clock,
      EtaFormat.mixed => wait == null ? clock : '$clock  $wait',
    };
    final bool showDelayedEta = eta.canShowDelayedEta(
      stopIndex: stopIndex,
      stopIndexByCode: stopIndexByCode,
      minutes: minutes,
    );
    if (!showDelayedEta) {
      final String rawMessage = remark.isEmpty
          ? settings.text('延誤', 'Delayed')
          : remark;
      final String message = <String>[
        ?tripType,
        if (showCompany) company,
        rawMessage,
      ].join(' · ');
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Tooltip(
              message: settings.text(
                '預計時間不準確',
                'Estimated time may be inaccurate',
              ),
              child: M3EButton.text(
                onPressed: () =>
                    _showDelayedEtaDialog(context, settings, parts, message),
                size: M3EButtonSize.xs,
                decoration: M3EButtonDecoration.styleFrom(
                  foregroundColor: color,
                  minimumSize: const Size(28, 20),
                  padding: EdgeInsets.zero,
                ),
                child: const Icon(Icons.info_outline, size: 16),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                message,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: color),
              ),
            ),
          ],
        ),
      );
    }
    final String via = eta.company == BusCompany.nlb
        ? eta.dest(settings.language).trim()
        : '';
    final String? status = etaStatusLabel(eta, settings.language);
    final String? distance = etaDistanceLabel(rows, eta, settings.language);
    final String? platform = eta.platform;
    final List<String> segments = [
      parts,
      ?tripType,
      if (showCompany) company,
      if (placedRemark.isNotEmpty) placedRemark,
      if (platform != null && platform.isNotEmpty)
        '${settings.text('月台', 'Platform')} $platform',
      if (eta.scheduled && remark.isEmpty) settings.text('預定班次', 'Scheduled'),
      if (via.isNotEmpty) via,
    ];
    final String details = segments.skip(1).join(' · ');
    final List<String> appended = <String>[?status, ?distance];

    final TextStyle? style = first
        ? Theme.of(context).textTheme.titleMedium?.copyWith(color: color)
        : Theme.of(context).textTheme.bodyMedium?.copyWith(color: color);

    return withNote(
      Padding(
        padding: rowPadding,
        child: EtaText(
          base: parts,
          details: details,
          appended: appended.isEmpty ? null : appended.join(' · '),
          appendedKey: etaLiveStatusKey(eta),
          style: style,
          color: color,
          wheelchair: eta.wheelchair,
          solarPowered: eta.solarPowered,
          solarLabel: settings.text('太陽能巴士', 'Solar bus'),
          occupancyPercent: eta.occupancyPercent,
          occupancyLabel: eta.occupancyLabel(settings.language),
          doubleWheelchair: eta.doubleWheelchair,
          doubleWheelchairLabel: settings.text(
            '雙輪椅巴士',
            'Double wheelchair bus',
          ),
        ),
      ),
    );
  }

  void _showDelayedEtaDialog(
    BuildContext context,
    AppSettings settings,
    String etaText,
    String message,
  ) {
    showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        final ThemeData theme = Theme.of(dialogContext);
        return AlertDialog(
          title: Text(settings.text('預計到站時間', 'Estimated arrival')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(etaText, style: theme.textTheme.headlineSmall),
              const SizedBox(height: 12),
              Text(
                settings.text(
                  '此預計時間未必準確。',
                  'This estimated time may not be accurate.',
                ),
              ),
              if (message.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            M3EButton.text(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(settings.text('關閉', 'Close')),
            ),
          ],
        );
      },
    );
  }
}

String? _proprietaryOnlyLabel(BusEta eta, AppSettings settings) {
  final String? time = proprietaryClockLabel(eta);
  final String? minutes = etaWaitLabel(eta, settings, null);
  final String base = switch (settings.etaFormat) {
    EtaFormat.diff => minutes ?? time ?? '',
    EtaFormat.exact => time ?? minutes ?? '',
    EtaFormat.mixed => <String?>[
      time,
      minutes,
    ].whereType<String>().where((String value) => value.isNotEmpty).join('  '),
  };
  return base.isEmpty ? null : base;
}

String? _citybusStopId(RouteEntry route, String stopId, int stopIndex) {
  if (!route.companies.contains(BusCompany.ctb)) return null;
  final String? citybusId = route.stopIdAt(BusCompany.ctb, stopIndex);
  if (citybusId != null && citybusId.isNotEmpty) return citybusId;
  final List<String>? citybusStops = route.stops[BusCompany.ctb];
  if (citybusStops != null && citybusStops.contains(stopId)) {
    return stopId;
  }
  return null;
}

class _StopInfoSheet extends StatelessWidget {
  const _StopInfoSheet({
    required this.route,
    required this.stopId,
    required this.stopIndex,
    this.stopCode,
  });

  final RouteEntry route;
  final String stopId;
  final int stopIndex;

  /// The code the operator prints for this stop, when the app has it.
  final String? stopCode;

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final BusRepository repository = context.watch<BusRepository>();
    final StopEntry? stop = repository.stopById(stopId);
    final BusCompany? company = route.primaryCompany;
    final List<String> physicalIds = company == null
        ? const []
        : repository.physicalStopIds(company, stopId);
    final String? citybusStopId = _citybusStopId(route, stopId, stopIndex);
    final String? code = stopCode ?? stop?.stationCode;
    final List<RouteStopRef> routes = [];
    final Set<String> seenRoutes = {};
    for (final String physicalId in physicalIds) {
      for (final RouteStopRef ref in repository.routesAtStop(physicalId)) {
        if (seenRoutes.add(ref.route.key)) routes.add(ref);
      }
    }

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.75,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          ListTile(
            title: Text(stop?.displayName(settings.language) ?? stopId),
            subtitle: Text(
              [
                if (code != null) '${settings.text('站碼', 'Code')} $code',
                if (stop?.platformCode != null)
                  '${settings.text('月台', 'Platform')} ${stop!.platformCode}',
              ].join('  '),
            ),
          ),
          if (stop != null)
            Wrap(
              spacing: 8,
              children: [
                M3EButton.icon(
                  onPressed: () => launchUrl(
                    Uri.parse(
                      'https://www.google.com/maps/?q=${stop.lat},${stop.lng}',
                    ),
                    mode: LaunchMode.externalApplication,
                  ),
                  style: M3EButtonStyle.text,
                  icon: const Icon(Icons.map_outlined),
                  label: Text(settings.text('地圖', 'Map')),
                ),
                M3EButton.icon(
                  onPressed: () => launchUrl(
                    Uri.parse(
                      'https://www.google.com/maps/dir/?api=1'
                      '&destination=${stop.lat},${stop.lng}&travelmode=walking',
                    ),
                    mode: LaunchMode.externalApplication,
                  ),
                  style: M3EButtonStyle.text,
                  icon: const Icon(Icons.directions_walk),
                  label: Text(settings.text('步行路線', 'Walking directions')),
                ),
              ],
            ),
          if (citybusStopId != null) CitybusStopNotices(stopId: citybusStopId),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              settings.text('本站路線', 'Routes at this stop'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          if (routes.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(settings.text('沒有其他路線', 'No other routes')),
            )
          else
            for (final RouteStopRef ref in routes)
              ListTile(
                title: Text(
                  '${routeDisplayName(ref.route, settings.language)} ${settings.text('往', 'to')} ${ref.route.dest.get(settings.language)}',
                ),
                subtitle: Text(
                  '${ref.route.orig.get(settings.language)} · ${ref.route.companiesLabel(settings.language)}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/route/${ref.route.slug}');
                },
              ),
        ],
      ),
    );
  }
}

class _StationExpandable extends StatelessWidget {
  const _StationExpandable({
    required this.isExpanded,
    required this.isFirst,
    required this.isLast,
    required this.gap,
    required this.innerRadius,
    required this.header,
    required this.body,
    required this.onToggle,
  });

  final bool isExpanded;
  final bool isFirst;
  final bool isLast;
  final double gap;
  final double innerRadius;
  final Widget header;
  final Widget body;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final BorderRadius radius;
    if (isFirst && isLast) {
      radius = BorderRadius.circular(innerRadius);
    } else if (isFirst) {
      radius = BorderRadius.vertical(
        top: Radius.circular(innerRadius),
        bottom: Radius.circular(innerRadius),
      );
    } else if (isLast) {
      radius = BorderRadius.vertical(
        top: Radius.circular(innerRadius),
        bottom: Radius.circular(24),
      );
    } else {
      radius = BorderRadius.circular(innerRadius);
    }

    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : gap),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(onTap: onToggle, child: header),
            ClipRect(
              child: AnimatedSize(
                alignment: Alignment.topCenter,
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
                child: isExpanded
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: body,
                      )
                    : const SizedBox(width: double.infinity, height: 0),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CachedRouteStopEtas {
  const _CachedRouteStopEtas({required this.etas, required this.fetchedAt});

  final List<BusEta> etas;
  final DateTime fetchedAt;
}

class _RouteUpdateNotice extends StatefulWidget {
  const _RouteUpdateNotice({required this.route});

  final RouteEntry route;

  @override
  State<_RouteUpdateNotice> createState() => _RouteUpdateNoticeState();
}

class _RouteUpdateNoticeState extends State<_RouteUpdateNotice> {
  DateTime? _updatedAt;
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final BusRepository repository = context.read<BusRepository>();
    final DateTime? updated = await repository.updater.fetchRouteUpdatedAt(
      widget.route,
    );
    if (!mounted) return;
    setState(() {
      _updatedAt = updated;
      _checked = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_checked || _updatedAt == null) return const SizedBox.shrink();
    final BusRepository repository = context.watch<BusRepository>();
    final AppSettings settings = context.watch<AppSettings>();
    final DateTime? local = repository.lastUpdate;
    if (local != null && !_updatedAt!.isAfter(local)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Card.filled(
        child: ListTile(
          leading: const Icon(Icons.sync),
          title: Text(settings.text('有較新的路線資料', 'Newer route data available')),
          subtitle: Text(settings.text('點按更新', 'Tap to update')),
          onTap: () async {
            final bool updated = await repository.update(force: true);
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  updated
                      ? settings.text('資料已更新', 'Data updated')
                      : settings.text('更新失敗', 'Update failed'),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
