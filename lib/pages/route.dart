import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hktransports/app/app_transition_page.dart';
import 'package:hktransports/app/page_bar.dart';
import 'package:hktransports/app/app_config.dart';
import 'package:go_router/go_router.dart';
import 'package:hktransports/bus/data/bus_data_updater.dart';
import 'package:hktransports/bus/data/route_path.dart';
import 'package:hktransports/bus/data/route_waypoints.dart';
import 'package:hktransports/bus/data/bus_repository.dart';
import 'package:hktransports/bus/eta/eta_display.dart';
import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/eta/eta_service.dart';
import 'package:hktransports/bus/eta/upstream_eta_scan.dart';
import 'package:hktransports/bus/eta/bus_position_resolver.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:hktransports/bus/model/route_display_name.dart';
import 'package:hktransports/bus/nlb/nlb_timetable_service.dart';
import 'package:hktransports/bus/state/app_settings.dart';
import 'package:hktransports/bus/state/pinned_stops.dart';
import 'package:hktransports/bus/ui/citybus_fare_label.dart';
import 'package:hktransports/bus/ui/citybus_route_description.dart';
import 'package:hktransports/bus/ui/route_name_subtitle.dart';
import 'package:hktransports/bus/ui/citybus_stop_landmark.dart';
import 'package:hktransports/bus/ui/eta_text.dart';
import 'package:hktransports/bus/ui/kmb_route_description.dart';
import 'package:hktransports/bus/ui/kmb_stop_landmark.dart';
import 'package:hktransports/bus/ui/fade_in.dart';
import 'package:hktransports/bus/ui/nlb_fare_label.dart';
import 'package:hktransports/bus/ui/nlb_route_special_tag.dart';
import 'package:hktransports/bus/ui/nlb_stop_landmark.dart';
import 'package:hktransports/bus/ui/proprietary_notices.dart';
import 'package:hktransports/bus/ui/route_map.dart';
import 'package:hktransports/bus/ui/route_group_sheet.dart';
import 'package:hktransports/bus/ui/timetable_sheet.dart';
import 'package:hktransports/location/location_controller.dart';
import 'package:intl/intl.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

class RoutePageRoute extends StatelessWidget {
  const RoutePageRoute({super.key, required this.slug, this.initialStopId});

  final String slug;
  final String? initialStopId;

  @override
  Widget build(BuildContext context) {
    final BusRepository repository = context.watch<BusRepository>();
    final RouteEntry? route = repository.routeBySlug(slug);
    if (route == null) {
      final AppSettings settings = context.watch<AppSettings>();
      return Scaffold(
        appBar: buildPageBar(context, title: settings.text('路線', 'Route')),
        body: Center(child: Text(settings.text('找不到路線', 'Route not found'))),
      );
    }
    return _RoutePage(
      key: ValueKey(route.key),
      route: route,
      initialStopId: initialStopId,
    );
  }
}

class _RoutePage extends StatefulWidget {
  const _RoutePage({super.key, required this.route, this.initialStopId});

  final RouteEntry route;
  final String? initialStopId;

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
  static const Duration _upstreamEtaCacheTtl = Duration(seconds: 60);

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
  RoutePath? _mapRoutePath;
  String? _mapRoutePathKey;
  bool _upstreamEtaEnabled = false;
  bool _autoFocusAttempted = false;
  bool _userSelectedStation = false;
  bool _citybusShortRetryUsed = false;
  bool _disposed = false;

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

  void _autoFocusNearestStation() {
    if (_autoFocusAttempted || _userSelectedStation || !mounted) return;
    _autoFocusAttempted = true;
    if (!context.read<AppSettings>().locationEnabled) return;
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
      return;
    }
    final ({int index, double distance})? nearest = _nearestStation(
      position,
      context.read<BusRepository>(),
    );
    if (nearest == null || nearest.distance > _autoFocusMaxDistanceMeters) {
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
    unawaited(_resolveMapBusTarget());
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

  void _startRefresh(int index, {bool useUpstreamCache = true}) {
    _timer?.cancel();
    _citybusShortRetryUsed = false;
    _fetch(index, scanUpstream: true, useUpstreamCache: useUpstreamCache);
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
              : () => _startRefresh(index, useUpstreamCache: false),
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
  }) async {
    if (_loading.contains(index)) return;
    if (!useUpstreamCache) {
      _etaService.invalidateKmbRouteCache(widget.route);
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
      unawaited(_resolveMapBusTarget());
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
    if (!widget.route.companies.contains(BusCompany.ctb)) return;

    final bool hasCitybus = etas.any(
      (BusEta eta) => eta.company == BusCompany.ctb,
    );
    if (hasCitybus) {
      _citybusShortRetryUsed = false;
      return;
    }
    if (_citybusShortRetryUsed || _settings.refreshSeconds <= 5) return;

    _citybusShortRetryUsed = true;
    _nextRefreshAt = DateTime.now().add(const Duration(seconds: 5));
    _updateRefreshCountdown();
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
    if (DateTime.now().difference(cached.fetchedAt) > _upstreamEtaCacheTtl) {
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
    if (!stale || !_isAtStop(first) || etas.length < 2) return first;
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

  Future<void> _resolveMapBusTarget() async {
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

    // With upstream scanning off the proprietary distance still moves the
    // marker to an earlier stop; only the ETA walk is skipped.
    final bool citybusEnabled = settings.isProprietaryEnabled(
      ProprietaryEndpoint.citybusEtaStatus,
    );
    final bool kmbEnabled = settings.isProprietaryEnabled(
      ProprietaryEndpoint.kmbEtaStatus,
    );
    if (!settings.upstreamEtaScan) {
      ({BusEta eta, int stopIndex, bool atStop})? target;
      if (first.company == BusCompany.ctb && citybusEnabled) {
        target = await _resolveCitybusMapTarget(
          index,
          etas,
          settings,
          requestId,
        );
      } else if (first.company == BusCompany.kmb && kmbEnabled) {
        target = await _resolveKmbMapTarget(index, etas, settings, requestId);
      } else {
        target = _mapTargetFor(first, index, settings);
      }
      if (!mounted ||
          _disposed ||
          requestId != _mapBusTargetRequestId ||
          _expandedIndex != index) {
        return;
      }
      _applyMapTarget(requestId, index, target);
      return;
    }

    final UpstreamEtaNotice? upstream = _upstreamEtaNotice;
    if (upstream != null &&
        upstream.currentIndex == index &&
        upstream.stopIndex == 0) {
      final List<BusEta>? terminusEtas = _cachedRouteStopEtas(0) ?? _etas[0];
      final BusEta? terminusEta =
          terminusEtas != null && terminusEtas.isNotEmpty
          ? terminusEtas.first
          : null;
      if (terminusEta != null) {
        _applyMapTarget(
          requestId,
          index,
          _mapTargetFor(terminusEta, 0, settings, forceAtStop: true),
        );
        return;
      }
    }

    // Upstream scanning decides the stop; the proprietary distance decides
    // where on the route the marker sits. Without the proprietary feed the
    // marker is pinned to the resolved stop instead.
    ({BusEta eta, int stopIndex, bool atStop})? target;
    if (first.company == BusCompany.ctb && citybusEnabled) {
      target = await _resolveCitybusMapTarget(index, etas, settings, requestId);
    } else if (first.company == BusCompany.kmb && kmbEnabled) {
      target = await _resolveKmbMapTarget(index, etas, settings, requestId);
    } else {
      target =
          _mapTargetFor(first, index, settings) ??
          _mapTargetForUpstreamStop(index, settings);
    }
    if (!mounted ||
        _disposed ||
        requestId != _mapBusTargetRequestId ||
        _expandedIndex != index) {
      return;
    }
    _applyMapTarget(requestId, index, target);
  }

  /// The resolved upstream stop, used when no proprietary distance is on.
  ///
  /// The row has no distance to place the bus along the route, so the marker
  /// sits on the stop itself. Returns null when the walk has not resolved a
  /// different stop yet.
  ({BusEta eta, int stopIndex, bool atStop})? _mapTargetForUpstreamStop(
    int index,
    AppSettings settings,
  ) {
    final UpstreamEtaNotice? notice = _upstreamEtaNotice;
    if (notice == null || notice.currentIndex != index) return null;
    final int stopIndex = notice.stopIndex;
    if (stopIndex >= index) return null;
    final BusEta? row =
        _firstEta(_cachedRouteStopEtas(stopIndex) ?? _etas[stopIndex]) ??
        _firstEta(_etasWithoutPlaceholder(stopIndex));
    if (row == null) return null;
    return _mapTargetFor(row, stopIndex, settings, forceAtStop: true);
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
    // The marker needs something to place it: a proprietary distance, or a
    // stop pin. Open-data-only bus types have neither and draw no marker.
    final bool hasDistance = _effectiveDistance(eta) != null;
    final bool supportsMarkers = switch (eta.company) {
      BusCompany.kmb => true,
      BusCompany.ctb => true,
      _ => false,
    };
    if (!supportsMarkers) return null;
    final bool atStop = forceAtStop || _isAtStop(eta);
    if (!atStop) {
      if (!hasDistance || eta.isScheduledLike) return null;
    }
    return (eta: eta, stopIndex: stopIndex, atStop: atStop);
  }

  bool _isAtStop(BusEta eta) {
    if (etaArrivedAtStop(eta)) return true;
    final String status = '${eta.statusZh ?? ''} ${eta.statusEn ?? ''}'
        .toLowerCase();
    if (status.contains('已到達') ||
        status.contains('已到站') ||
        status.contains('arrived') ||
        status.contains('正在離') ||
        status.contains('leaving') ||
        status.contains('departing')) {
      return true;
    }
    final double? distance = _effectiveDistance(eta);
    return distance != null && distance <= 0;
  }

  /// The proprietary distance, used as reported.
  ///
  /// Citybus distances used to be shortened by 0.05 km; the live data showed
  /// that adjustment pushing the marker short of the stop, so it was removed.
  double? _effectiveDistance(BusEta? eta) => eta?.distanceKm;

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

  Future<({BusEta eta, int stopIndex, bool atStop})?> _resolveCitybusMapTarget(
    int index,
    List<BusEta> etas,
    AppSettings settings,
    int requestId,
  ) async {
    final BusEta first = etas.first;
    final double? expandedDistance = _effectiveDistance(first);
    if (expandedDistance == null) {
      return _mapTargetFor(first, index, settings);
    }

    final RoutePath? path = await _mapPath();
    if (!mounted ||
        _disposed ||
        requestId != _mapBusTargetRequestId ||
        _expandedIndex != index) {
      return null;
    }

    // Citybus open data carries the times and the proprietary feed the
    // distances. Read the neighbouring stops once so both rules see the same
    // rows, then let the times pick the next stop.
    final Map<int, List<BusEta>> nearby = <int, List<BusEta>>{index: etas};
    for (int i = index - 1; i >= 0; i--) {
      List<BusEta> list;
      try {
        list = _cachedRouteStopEtas(i) ?? await _fetchRouteStopEtas(i);
      } catch (_) {
        break;
      }
      if (!mounted ||
          _disposed ||
          requestId != _mapBusTargetRequestId ||
          _expandedIndex != index) {
        return null;
      }
      if (list.isEmpty) break;
      nearby[i] = list;
    }
    final BusEta? previousFirst = nearby[index - 1]?.firstOrNull;

    final UpstreamTarget timeTarget = resolveUpstreamTarget(
      expandedIndex: index,
      stopCount: widget.route.primaryStops.length,
      rowsAt: (int stop) => _rowsForStop(nearby[stop]),
      arrivedAt: (int stop) {
        final List<BusEta>? list = nearby[stop];
        if (list == null || list.isEmpty) return false;
        return _isAtStop(list.first);
      },
    );
    final int bestIndex = timeTarget.stopIndex;
    final BusEta best = nearby[bestIndex]?.firstOrNull ?? first;

    final ({BusEta eta, int stopIndex, bool atStop})? pinned =
        _pinnedAtPrevious(
          previousFirst: previousFirst,
          expandedEta: first,
          expandedIndex: index,
          path: path,
          settings: settings,
        );
    if (pinned != null) return pinned;
    // Resolving to the stop above already puts the bus there; the pin only
    // matters when it also reports an arrival.
    return _mapTargetFor(
      best,
      bestIndex,
      settings,
      forceAtStop:
          bestIndex == 0 || (bestIndex == index - 1 && _isAtStop(best)),
    );
  }

  Future<({BusEta eta, int stopIndex, bool atStop})?> _resolveKmbMapTarget(
    int index,
    List<BusEta> etas,
    AppSettings settings,
    int requestId,
  ) async {
    final BusEta first = etas.first;
    final DateTime? firstEta = first.usableEta;
    if (firstEta == null) return _mapTargetFor(first, index, settings);

    final RoutePath? path = await _mapPath();
    final Map<int, List<BusEta>>? open = await _etaService
        .fetchKmbOpenRouteEtas(widget.route);
    if (!mounted ||
        _disposed ||
        requestId != _mapBusTargetRequestId ||
        _expandedIndex != index) {
      return null;
    }
    if (open == null) return _mapTargetFor(first, index, settings);

    final Map<int, List<BusEta>>? proprietary = await _etaService
        .fetchKmbProprietaryRouteEtas(widget.route);
    if (!mounted ||
        _disposed ||
        requestId != _mapBusTargetRequestId ||
        _expandedIndex != index) {
      return null;
    }
    if (proprietary == null) return _mapTargetFor(first, index, settings);

    final BusEta? expandedProprietary = _firstEtaAt(proprietary, index);

    // Times decide which stop comes next; distances only confirm a stop the
    // bus has reached, so they can move the answer forward but never back.
    // The proprietary distance says how far each stop still is, so walking
    // N-1, N-2 and up confirms the stops the bus has certainly reached.
    final int reached = furthestReachedStop(
      expandedIndex: index,
      distanceAt: (int stop) =>
          _effectiveDistance(_firstEtaAt(proprietary, stop)),
    );
    final UpstreamTarget timeTarget = resolveUpstreamTarget(
      expandedIndex: index,
      stopCount: open.length,
      rowsAt: (int stop) => _rowsForOpenStop(open, stop),
      arrivedAt: (int stop) => reached >= 0 && stop <= reached,
    );
    final int candidateIndex = timeTarget.stopIndex;
    final BusEta? candidateEta =
        _firstEtaAt(proprietary, candidateIndex) ??
        (candidateIndex == index ? first : null);

    final ({BusEta eta, int stopIndex, bool atStop})? pinned =
        _pinnedAtPrevious(
          previousFirst: _firstEtaAt(proprietary, index - 1),
          expandedEta: expandedProprietary ?? first,
          expandedIndex: index,
          path: path,
          settings: settings,
        );
    if (pinned != null) return pinned;
    return _mapTargetFor(
      candidateEta ?? first,
      candidateIndex,
      settings,
      forceAtStop: candidateIndex == 0,
    );
  }

  /// The two time rows at an open-data stop, keyed one-based.
  StopEtaRows? _rowsForOpenStop(Map<int, List<BusEta>> open, int index) {
    final List<BusEta>? list = open[index + 1];
    if (list == null) return null;
    DateTime? first;
    DateTime? second;
    for (final BusEta row in list) {
      final DateTime? time = row.usableEta;
      if (time == null) continue;
      if (first == null) {
        first = time;
      } else {
        second = time;
        break;
      }
    }
    return StopEtaRows(first: first, second: second);
  }

  /// The two time rows at a stop, ignoring rows that carry no departure.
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

  BusEta? _firstEtaAt(Map<int, List<BusEta>>? etas, int index) {
    if (etas == null || index < 0) return null;
    final List<BusEta>? list = etas[index];
    if (list == null || list.isEmpty) return null;
    for (final BusEta eta in list) {
      if (eta.hasUsableEta) return eta;
    }
    return list.first;
  }

  /// Whether the bus belongs at the stop above [expandedIndex].
  ///
  /// Two independent cases hold the bus there: the stop above reports the bus
  /// arrived, or the distance left to the expanded stop is shorter than the
  /// road between the two stops. The expanded stop's own distance is ignored
  /// when neither holds, because a positive distance proves nothing.
  ({BusEta eta, int stopIndex, bool atStop})? _pinnedAtPrevious({
    required BusEta? previousFirst,
    required BusEta expandedEta,
    required int expandedIndex,
    required RoutePath? path,
    required AppSettings settings,
  }) {
    if (previousFirst == null || expandedIndex <= 0) return null;
    final bool pinned = pinnedAtPreviousStop(
      previousArrived: _isAtStop(previousFirst),
      gapMeters: path == null ? null : _routeGapMeters(path, expandedIndex),
      expandedDistanceKm: _effectiveDistance(expandedEta),
    );
    if (!pinned) return null;
    return _mapTargetFor(
      previousFirst,
      expandedIndex - 1,
      settings,
      forceAtStop: true,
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

  Future<void> _scanUpstreamEta(int index, {bool useCache = true}) async {
    if (!mounted || !_settings.upstreamEtaScan || _expandedIndex != index) {
      return;
    }
    final int requestId = ++_upstreamEtaRequestId;
    // One answer for the banner and the marker: both come from the same walk.
    final ({UpstreamTarget target, Map<int, StopEtaRows>? rows})? resolved =
        await _resolveUpstream(index, useCache: useCache);
    if (!mounted ||
        requestId != _upstreamEtaRequestId ||
        _expandedIndex != index) {
      return;
    }
    final Map<int, StopEtaRows>? rows = resolved?.rows;
    if (resolved == null || rows == null) {
      if (_upstreamEtaNotice != null) _setUpstreamEtaNotice(null);
      return;
    }
    final BusEta? current = _firstEta(_etasWithoutPlaceholder(index));
    _setMapTargetFromUpstream(index, resolved.target, rows);
    _setUpstreamEtaNotice(
      upstreamEtaNoticeFrom(
        currentIndex: index,
        target: resolved.target,
        etaAtStop: rows[resolved.target.stopIndex]?.first,
        scheduled: current?.isScheduledLike ?? false,
      ),
    );
  }

  /// Walks upstream from [index] with the rules the marker uses.
  ///
  /// Returns null when the route has no upstream to walk: MTR, the origin, or
  /// a route with no open-data rows. Otherwise returns the resolved stop and
  /// the rows that were read, which both the notice and the marker use.
  Future<({UpstreamTarget target, Map<int, StopEtaRows>? rows})?>
  _resolveUpstream(int index, {bool useCache = true}) async {
    if (index == 0) return null;
    if (widget.route.companies.contains(BusCompany.mtr)) return null;

    // Read every stop above the viewed one, so the walk sees the same rows the
    // marker does. A failed stop ends the walk rather than inventing a gap.
    final Map<int, List<BusEta>> stops = <int, List<BusEta>>{
      index: _etasWithoutPlaceholder(index) ?? const <BusEta>[],
    };
    for (int i = index - 1; i >= 0; i--) {
      try {
        stops[i] = await _fetchRouteStopEtas(i, useCache: useCache);
      } catch (error) {
        debugPrint('Upstream ETA scan failed at $i: $error');
        break;
      }
      if (!mounted || _expandedIndex != index) return null;
    }
    final Map<int, StopEtaRows> rows = <int, StopEtaRows>{
      for (final MapEntry<int, List<BusEta>> entry in stops.entries)
        entry.key: _rowsForStop(entry.value) ?? const StopEtaRows(),
    };
    final UpstreamTarget target = resolveUpstreamTarget(
      expandedIndex: index,
      stopCount: widget.route.primaryStops.length,
      rowsAt: (int stop) => rows[stop],
      arrivedAt: (int stop) => _isArrivedAt(stop),
    );
    return (target: target, rows: rows);
  }

  /// Whether the stop's rows report the bus having reached it, so it bounds
  /// the search.
  bool _isArrivedAt(int stop) {
    final BusEta? row = _firstEta(_cachedRouteStopEtas(stop) ?? _etas[stop]);
    return row != null && _isAtStop(row);
  }

  /// Points the marker at the stop the upstream walk resolved.
  ///
  /// When upstream scanning is on, the marker follows the resolved stop and
  /// uses that stop's own distance, so the banner and the marker cannot
  /// disagree. With scanning off the page keeps using the expanded stop.
  void _setMapTargetFromUpstream(
    int index,
    UpstreamTarget target,
    Map<int, StopEtaRows> rows,
  ) {
    if (!mounted || _disposed || _expandedIndex != index) return;
    final AppSettings settings = _settings;
    final int stopIndex = target.stopIndex;
    final BusEta? row =
        _firstEta(_cachedRouteStopEtas(stopIndex) ?? _etas[stopIndex]) ??
        (stopIndex == index ? _firstEta(_etasWithoutPlaceholder(index)) : null);
    // The notice update that follows rebuilds the page, so no separate
    // setState is needed here.
    _mapBusTarget = row == null
        ? null
        : _mapTargetFor(row, stopIndex, settings);
    _mapBusTargetExpanded = index;
  }

  void _setUpstreamEtaNotice(UpstreamEtaNotice? notice) {
    if (!mounted || _disposed) return;
    setState(() => _upstreamEtaNotice = notice);
    unawaited(_resolveMapBusTarget());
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
      _citybusShortRetryUsed = false;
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
          text:
              '${settings.text('往', 'to')} ${route.dest.get(settings.language)}',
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
          CitybusSpecialNoticeBanner(route: route),
          KmbRouteDescription(
            route: route,
            language: settings.language,
            enabled: settings.isProprietaryEnabled(
              ProprietaryEndpoint.kmbRouteDatabase,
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
          if (route.isSpecial)
            CitybusRouteDescription(
              route: route,
              language: settings.language,
              enabled: settings.isProprietaryEnabled(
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
              stations: mapStations,
              onStationTap: _onMapStationTap,
              nextBus: nextBus?.eta,
              busStopIndex: nextBus?.stopIndex,
              busAtStop: nextBus?.atStop ?? false,
              expandedStopIndex: _expandedIndex,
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

  Widget _buildStopHeader(
    BuildContext context,
    BusRepository repository,
    RouteEntry route,
    List<String> stopIds,
    int index,
    bool holiday,
    bool expanded,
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
    final String? code = stop?.stationCode;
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
                '${index + 1}',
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
        KmbStopLandmark(
          route: route,
          stopIndex: index,
          language: settings.language,
          enabled: settings.isProprietaryEnabled(
            ProprietaryEndpoint.kmbRouteDatabase,
          ),
        ),
        CitybusStopLandmark(
          route: route,
          stopIndex: index,
          language: settings.language,
          enabled: settings.isProprietaryEnabled(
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
          etas: _etasWithoutPlaceholder(index),
          showCompany: route.companies.length > 1,
          atOrigin: index == 0,
          stopIndex: index,
          stopIndexByCode: stopIndexByCode,
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (_etas[index] != null)
              _buildReloadAction(context, settings, index),
            const Spacer(),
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
    required this.atOrigin,
    required this.stopIndex,
    required this.stopIndexByCode,
  });

  final RouteEntry route;
  final bool loading;
  final bool failed;
  final List<BusEta>? etas;
  final bool showCompany;
  final bool atOrigin;
  final int stopIndex;
  final Map<String, int> stopIndexByCode;

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final List<BusEta> visible = (etas ?? const [])
        .where(
          (eta) =>
              (!eta.placeholderEta &&
                  (eta.hasUsableEta ||
                      eta.proprietaryTime != null ||
                      eta.proprietaryMinutes != null)) ||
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
              eta: visible[index],
              first: index == 0,
              showCompany: showCompany,
              atOrigin: atOrigin,
              stopIndex: stopIndex,
              stopIndexByCode: stopIndexByCode,
            ),
          ),
      ],
    );
  }
}

class _EtaLine extends StatelessWidget {
  const _EtaLine({
    required this.route,
    required this.eta,
    required this.first,
    required this.showCompany,
    required this.atOrigin,
    required this.stopIndex,
    required this.stopIndexByCode,
  });

  final RouteEntry route;
  final BusEta eta;
  final bool first;
  final bool showCompany;
  final bool atOrigin;
  final int stopIndex;
  final Map<String, int> stopIndexByCode;

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final Color color = first
        ? Theme.of(context).colorScheme.primary
        : Theme.of(context).colorScheme.onSurfaceVariant;
    final DateTime? time = eta.eta;
    final String remark = eta.remark(settings.language);
    final String company = route.companyLabel(eta.company, settings.language);

    if (time == null) {
      final String? proprietary = _proprietaryOnlyLabel(eta, settings);
      final String message = <String>[
        if (showCompany && eta.isDelayedJourney) company,
        if (proprietary != null) proprietary,
        if (remark.isNotEmpty) remark,
        if (eta.status(settings.language) != null)
          eta.status(settings.language)!,
        if (eta.distanceLabel(settings.language) != null)
          eta.distanceLabel(settings.language)!,
      ].join(' · ');
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(
          message,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color),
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
      final String message = remark.isEmpty
          ? settings.text('延誤', 'Delayed')
          : remark;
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
                showCompany ? '$company · $message' : message,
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
    final String? status = eta.status(settings.language);
    final String? distance = eta.distanceLabel(settings.language);
    final String? platform = eta.platform;
    final List<String> segments = [
      parts,
      if (showCompany) company,
      if (remark.isNotEmpty) remark,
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

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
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
        doubleWheelchairLabel: settings.text('雙輪椅巴士', 'Double wheelchair bus'),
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
  });

  final RouteEntry route;
  final String stopId;
  final int stopIndex;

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
                if (stop?.stationCode != null)
                  '${settings.text('站碼', 'Code')} ${stop!.stationCode}',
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
