import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_vector_tiles/flutter_map_vector_tiles.dart'
    as tiles;
import 'package:geolocator/geolocator.dart' as geo;
import 'package:hktransports/app/app_theme.dart';
import 'package:hktransports/bus/data/route_path.dart';
import 'package:hktransports/bus/data/route_waypoints.dart';
import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:hktransports/bus/ui/bus_brand_colors.dart';
import 'package:hktransports/bus/state/app_settings.dart';
import 'package:hktransports/bus/ui/map_attribution.dart';
import 'package:hktransports/location/location_controller.dart';
import 'package:hktransports/location/location_service.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:provider/provider.dart';

class RouteMapStation {
  const RouteMapStation({required this.index, required this.stop});

  final int index;
  final StopEntry stop;
}

class RouteMap extends StatefulWidget {
  const RouteMap({
    super.key,
    required this.route,
    required this.stations,
    required this.onStationTap,
    this.nextBus,
    this.busStopIndex,
    this.busAtStop = false,
    this.expandedStopIndex,
    this.onBusMarkerChanged,
  });

  final RouteEntry route;
  final List<RouteMapStation> stations;
  final ValueChanged<int> onStationTap;

  /// The bus being announced, when one is known.
  final BusEta? nextBus;

  /// The stop of [route] the bus is heading for.
  final int? busStopIndex;

  final bool busAtStop;

  /// The stop whose details the reader has open.
  final int? expandedStopIndex;

  final ValueChanged<bool>? onBusMarkerChanged;

  @override
  RouteMapState createState() => RouteMapState();
}

class RouteMapState extends State<RouteMap>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  // Three controllers (the pulse, the bus trail and the camera) share this
  // state, so the single-ticker mixin is not usable here.
  static const String _baseStyleUrl =
      'https://mapapi.hkmapservice.gov.hk/gs/api/v1.0.0/vt/basemap/WGS84/resources/styles/root.json';
  static const String _styleHost = 'mapapi.hkmapservice.gov.hk';
  static const String _labelStyleBase =
      'https://mapapi.geodata.gov.hk/gs/api/v1.0.0/vt/label/hk';

  static final Map<String, String> _styleCache = {};
  static const String _arrowAsset = 'assets/images/route_arrow.png';
  static const double _stationHitRadius = 26;
  static const double _stationFocusSpan = 0.0012;
  static const double _busTrailScreenPixelsPerSecond = 110;
  static const double _busTrailFraction = 0.42;
  static const double _busTrailCameraMoveThresholdKm = 0.2;
  static const Duration _cameraQuietDelay = Duration(milliseconds: 400);
  static const Duration _fitDuration = Duration(milliseconds: 500);
  static const Duration _focusDuration = Duration(milliseconds: 900);
  static const Duration _locateDuration = Duration(milliseconds: 600);
  static const Color _mapBackground = Color(0xFFF5F2EA);
  static const String _mapBackgroundColor = '#F5F2EA';
  static const Color _userColor = Color(0xFF1E88E5);
  static const double _initialZoom = 11;
  static const double _minZoom = 8;
  static const double _maxZoom = 17;

  /// How far apart the direction arrows sit on screen, and how many the line
  /// keeps: the arrows mark the direction of travel, so they are spaced in
  /// pixels the way the map style spaced them, and a long route at a close
  /// zoom would otherwise draw thousands of them.
  static const double _arrowSpacingPixels = 52;
  static const int _arrowLimit = 220;
  static const double _arrowSize = 12;

  final MapController _mapController = MapController();
  Future<Map<String, dynamic>?>? _waypointsFuture;
  Map<String, dynamic>? _waypointsSnapshot;
  bool _waypointsResolved = false;
  tiles.Style? _style;
  http.Client? _styleClient;
  Future<tiles.Style>? _styleFuture;
  List<String> _attributions = const [];
  bool _layersReady = false;
  RoutePath? _routePath;
  List<LatLng> _routePoints = const [];
  List<({LatLng point, double bearing})> _arrows =
      const <({LatLng point, double bearing})>[];
  RoutePoint? _busPoint;
  ({int index, bool withBus})? _pendingFocus;
  int? _selectedIndex;
  List<Marker>? _stationMarkers;
  List<RouteMapStation>? _stationMarkersStations;
  int? _stationMarkersSelection;
  Color? _stationMarkersColor;
  List<Marker>? _arrowMarkerCache;
  late final AnimationController _pulseController;
  late final AnimationController _busTrailController;
  late final AnimationController _cameraController;
  LatLng _cameraFrom = const LatLng(22.3193, 114.1694);
  LatLng _cameraTo = const LatLng(22.3193, 114.1694);
  double _cameraFromZoom = _initialZoom;
  double _cameraToZoom = _initialZoom;
  double _cameraZoomDip = 0;
  Timer? _busTrailRestartTimer;
  Timer? _cameraQuietTimer;
  late final Future<void> _minimumLoadingTime;
  LocationController? _locationController;
  geo.Position? _userPosition;
  bool _showUserLocation = false;
  bool _locating = false;
  bool _pendingLocate = false;
  bool _userMovedMap = false;
  bool _cameraMoveInProgress = false;
  bool _cameraMoving = false;
  bool? _isChinese;
  StreamSubscription<CompassEvent>? _compassSubscription;
  double? _compassHeading;
  double? _compassAccuracy;
  DateTime _lastCompassUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Keep the map placeholder visible for at least 300ms after page launch,
    // even when the style and route data are already cached.
    _minimumLoadingTime = Future<void>.delayed(
      const Duration(milliseconds: 300),
    );
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    _busTrailController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    )..addStatusListener(_onBusTrailStatus);
    _cameraController = AnimationController(vsync: this, duration: _fitDuration)
      ..addListener(_onCameraTick);
    _waypointsFuture = RouteWaypoints.fetch(widget.route);
  }

  @override
  void didUpdateWidget(covariant RouteMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.nextBus != widget.nextBus ||
        oldWidget.busStopIndex != widget.busStopIndex ||
        oldWidget.busAtStop != widget.busAtStop ||
        oldWidget.expandedStopIndex != widget.expandedStopIndex) {
      if (!_layersReady) return;
      final bool busBecameAvailable =
          oldWidget.nextBus == null && widget.nextBus != null;
      final bool busDisappeared =
          oldWidget.nextBus != null && widget.nextBus == null;
      final bool busTargetChanged =
          oldWidget.busStopIndex != widget.busStopIndex ||
          oldWidget.busAtStop != widget.busAtStop;
      final double? oldDistance = oldWidget.nextBus?.distanceKm;
      final double? newDistance = widget.nextBus?.distanceKm;
      final bool busMovedSignificantly =
          oldDistance != null &&
          newDistance != null &&
          (oldDistance - newDistance).abs() >= _busTrailCameraMoveThresholdKm;
      if (busBecameAvailable ||
          busDisappeared ||
          busTargetChanged ||
          busMovedSignificantly ||
          oldWidget.expandedStopIndex != widget.expandedStopIndex) {
        _busTrailRestartTimer?.cancel();
        _busTrailRestartTimer = null;
        _busTrailController
          ..stop()
          ..value = 0;
      }
      _refreshBusPoint();
      if ((busBecameAvailable ||
              busDisappeared ||
              busTargetChanged ||
              busMovedSignificantly) &&
          widget.expandedStopIndex != null &&
          !_userMovedMap) {
        unawaited(
          _focusStationCamera(widget.expandedStopIndex!, withBus: false),
        );
      } else {
        _syncBusTrailAnimation();
      }
    }
  }

  void _onBusTrailStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _scheduleBusTrailRestart();
    }
  }

  void _scheduleBusTrailRestart() {
    _busTrailRestartTimer?.cancel();
    _busTrailRestartTimer = Timer(const Duration(seconds: 2), () {
      _busTrailRestartTimer = null;
      if (!mounted || !_layersReady || _busTrailRange() == null) return;
      _syncBusTrailAnimation();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppSettings settings = context.read<AppSettings>();
    final LocationController location = context.read<LocationController>();
    if (!identical(_locationController, location)) {
      _locationController?.removeListener(_handleLocationChanged);
      _locationController = location..addListener(_handleLocationChanged);
    }
    if (!settings.locationEnabled && _showUserLocation) {
      _showUserLocation = false;
      _userPosition = null;
      _compassHeading = null;
      _compassAccuracy = null;
      _stopCompass();
    }
    final bool zh = settings.isChinese;
    if (_isChinese == zh) return;
    _isChinese = zh;
    _layersReady = false;
    _attributions = const [];
    _style?.dispose();
    _style = null;
    _styleClient?.close();
    _styleClient = null;
    _styleFuture = _readStyle(zh);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _locationController?.removeListener(_handleLocationChanged);
    _locationController = null;
    _stopCompass();
    _pulseController.dispose();
    _busTrailRestartTimer?.cancel();
    _cameraQuietTimer?.cancel();
    _busTrailController.dispose();
    _cameraController.dispose();
    _style?.dispose();
    _style = null;
    _styleClient?.close();
    _styleClient = null;
    _mapController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_showUserLocation) _startCompass();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _stopCompass();
    }
  }

  void _handleLocationChanged() {
    if (!_showUserLocation) return;
    final geo.Position? position = _locationController?.position;
    if (position == null) return;
    setState(() => _userPosition = position);
  }

  void _startCompass() {
    if (_compassSubscription != null) return;
    try {
      final Stream<CompassEvent>? events = FlutterCompass.events;
      if (events == null) return;
      _compassSubscription = events.listen(
        (CompassEvent event) {
          final double? heading = event.heading;
          if (heading == null) return;
          final DateTime now = DateTime.now();
          final bool due =
              now.difference(_lastCompassUpdate) >=
              const Duration(milliseconds: 100);
          _compassHeading = (heading % 360 + 360) % 360;
          _compassAccuracy = event.accuracy;
          if (!due || !mounted) return;
          _lastCompassUpdate = now;
          if (_showUserLocation) setState(() {});
        },
        onError: (Object error) {
          _stopCompass();
        },
      );
    } catch (_) {
      _stopCompass();
    }
  }

  void _stopCompass() {
    _compassSubscription?.cancel();
    _compassSubscription = null;
  }

  /// Moves the camera to [center] and [zoom] over [duration].
  ///
  /// A long jump dips the zoom on the way, so travelling from one end of the
  /// route to the other reads as a flight over the map rather than a slide
  /// across it at a zoom where neither end is in view.
  void _flyTo(
    LatLng center,
    double zoom, {
    required Duration duration,
    bool flight = false,
  }) {
    _cameraFrom = _mapController.camera.center;
    _cameraFromZoom = _mapController.camera.zoom;
    _cameraTo = center;
    _cameraToZoom = zoom.clamp(_minZoom, _maxZoom);
    final double distanceKm = const Distance().as(
      LengthUnit.Kilometer,
      _cameraFrom,
      _cameraTo,
    );
    _cameraZoomDip = flight ? _flightDip(distanceKm) : 0;
    _cameraController.duration = duration;
    _cameraMoveInProgress = true;
    _cameraController.forward(from: 0).whenComplete(() {
      _cameraMoveInProgress = false;
      // The quiet timer starts when the flight ends, so the trail comes back
      // once the camera has settled instead of being rescheduled every tick.
      _cameraMoved();
    });
  }

  /// How far the flight pulls the camera back on its way.
  ///
  /// MapLibre fitted bounds with its native fly animation, which withdrew the
  /// camera before it travelled and zoomed back in on arrival, so a fit to a
  /// stop two streets away still read as one movement. A dip that only starts
  /// at long jumps loses that, and the fit becomes a flat slide at a zoom where
  /// the stop it left and the stop it heads for are both off screen.
  double _flightDip(double distanceKm) {
    if (distanceKm < 0.15) return 0;
    return math.min(2.4, 0.6 + distanceKm * 0.45);
  }

  void _onCameraTick() {
    // Linear, so the map crosses the ground at one speed: an eased curve reads
    // as a slow start and a rush at the end, which makes a fit look like two
    // moves rather than one. Only the dip is curved, and it is what pulls the
    // camera back on the way.
    final double t = _cameraController.value;
    final double lat =
        _cameraFrom.latitude + (_cameraTo.latitude - _cameraFrom.latitude) * t;
    final double lng =
        _cameraFrom.longitude +
        (_cameraTo.longitude - _cameraFrom.longitude) * t;
    final double dip = _cameraZoomDip * math.sin(math.pi * t);
    final double zoom =
        _cameraFromZoom + (_cameraToZoom - _cameraFromZoom) * t - dip;
    _mapController.move(LatLng(lat, lng), zoom.clamp(_minZoom, _maxZoom));
  }

  /// Fits [bounds] into the map, keeping the padding clear of the edges.
  void _flyToBounds(
    LatLngBounds bounds, {
    required EdgeInsets padding,
    required Duration duration,
  }) {
    final MapCamera target;
    try {
      target = CameraFit.bounds(
        bounds: bounds,
        padding: padding,
        maxZoom: _maxZoom,
      ).fit(_mapController.camera);
    } catch (error) {
      debugPrint('Unable to fit the map: $error');
      return;
    }
    _flyTo(target.center, target.zoom, duration: duration, flight: true);
  }

  /// Centres the camera on one stop.
  ///
  /// This is what expanding a stop does, so the map shows the stop that was
  /// opened rather than zooming out to wherever the bus is. The bus only comes
  /// into view when the reader asks for it with [focusBusAndStation].
  void focusStation(int index) {
    _userMovedMap = false;
    _selectedIndex = index;
    _startPulse();
    if (!_layersReady) {
      _pendingFocus = (index: index, withBus: false);
      return;
    }
    unawaited(_focusStationCamera(index, withBus: false));
  }

  /// Fits the camera to the stop and the bus together.
  ///
  /// The route between the two is included, so the reader sees how far the bus
  /// still has to come rather than two dots in a rectangle.
  Future<bool> focusBusAndStation(int index) async {
    _userMovedMap = false;
    _selectedIndex = index;
    _startPulse();
    if (!_layersReady) {
      _pendingFocus = (index: index, withBus: true);
      return true;
    }
    return _focusStationCamera(index, withBus: true);
  }

  void _startPulse() {
    if (!_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    }
  }

  Future<bool> _focusStationCamera(int index, {required bool withBus}) async {
    final RouteMapStation? station = _stationAt(index);
    if (station == null) return false;
    final RoutePoint? bus = _busPoint;
    final LatLngBounds bounds = withBus && bus != null
        ? _focusBounds(station, bus)
        : _boundsAround(station.stop.lat, station.stop.lng, _stationFocusSpan);
    _flyToBounds(
      bounds,
      padding: const EdgeInsets.all(32),
      duration: _focusDuration,
    );
    _restartBusTrailForCamera();
    return withBus && bus != null;
  }

  void _restartBusTrailForCamera() {
    _busTrailRestartTimer?.cancel();
    _busTrailRestartTimer = null;
    _busTrailController
      ..stop()
      ..value = 0;
    _syncBusTrailAnimation();
  }

  LatLngBounds _focusBounds(RouteMapStation station, RoutePoint? bus) {
    if (bus == null) {
      return _boundsAround(
        station.stop.lat,
        station.stop.lng,
        _stationFocusSpan,
      );
    }
    final List<LatLng> focusPoints = <LatLng>[
      LatLng(station.stop.lat, station.stop.lng),
      LatLng(bus.lat, bus.lng),
    ];
    final RoutePath? path = _routePath;
    final ({double distance, RoutePoint point})? busPosition =
        _busPathPosition();
    if (path != null && busPosition != null) {
      final RouteProjection? stationProjection = path.project(
        RoutePoint(lat: station.stop.lat, lng: station.stop.lng),
      );
      if (stationProjection != null) {
        final double start = math.min(
          busPosition.distance,
          stationProjection.pathDistance,
        );
        final double end = math.max(
          busPosition.distance,
          stationProjection.pathDistance,
        );
        for (final RoutePoint point in path.slice(start, end)) {
          focusPoints.add(LatLng(point.lat, point.lng));
        }
      }
    }
    return _boundsForPoints(focusPoints);
  }

  RouteMapStation? _stationAt(int index) {
    for (final RouteMapStation station in widget.stations) {
      if (station.index == index) return station;
    }
    return null;
  }

  void _onPositionChanged(MapCamera camera, bool hasGesture) {
    // A gesture is the reader moving the map; anything else is the page fitting
    // it, which must not stop a later fit.
    if (hasGesture && !_cameraMoveInProgress) {
      _userMovedMap = true;
    }
    if (_cameraMoveInProgress) {
      // Our own flight moves the camera every frame, and a quiet timer per
      // frame is work the animation does not need: the flight schedules the
      // timer itself when it ends.
      _setCameraMoving(true);
      return;
    }
    _cameraMoved();
  }

  /// Keeps the trail off while camera events keep arriving.
  ///
  /// A camera does stop without reporting itself idle: a gesture can end on the
  /// same frame as the page fits the map, and the idle that arrives then belongs
  /// to neither move. Waiting for quiet instead of for the event is what puts
  /// the trail back in that case.
  void _cameraMoved() {
    _setCameraMoving(true);
    _cameraQuietTimer?.cancel();
    _cameraQuietTimer = Timer(_cameraQuietDelay, _cameraSettled);
  }

  void _cameraSettled() {
    _cameraQuietTimer?.cancel();
    _cameraQuietTimer = null;
    _setCameraMoving(false);
    if (!_layersReady || !mounted) return;
    // The arrows are spaced in pixels, so a settled camera is what decides
    // where they sit.
    setState(() {
      _arrows = _buildArrows();
      _arrowMarkerCache = null;
    });
  }

  void _setCameraMoving(bool moving) {
    if (_cameraMoving == moving) return;
    _cameraMoving = moving;
    if (!_layersReady) return;
    if (moving) {
      // Stop the animation as well: its ticks would only rewrite an empty
      // trail forty times a second while the camera moves.
      _busTrailController.stop();
    }
    _syncBusTrailAnimation();
    if (mounted) setState(() {});
  }

  void _onMapTap(TapPosition tapPosition, LatLng point) {
    final Offset? tap = tapPosition.relative;
    if (tap == null || !_layersReady) return;
    final List<RouteMapStation> stations = _validStations();
    if (stations.isEmpty) return;

    final MapCamera camera = _mapController.camera;
    final List<Offset> screenPoints = <Offset>[
      for (final RouteMapStation station in stations)
        camera.latLngToScreenOffset(LatLng(station.stop.lat, station.stop.lng)),
    ];

    int nearestIndex = -1;
    double nearestDistance = double.infinity;
    final List<double> distances = List<double>.filled(stations.length, 0);
    for (int index = 0; index < stations.length; index++) {
      final double distance = (screenPoints[index] - tap).distance;
      distances[index] = distance;
      if (distance < nearestDistance) {
        nearestDistance = distance;
        nearestIndex = index;
      }
    }
    if (nearestIndex < 0) return;

    double nearestNeighbour = double.infinity;
    final Offset nearestPoint = screenPoints[nearestIndex];
    for (int index = 0; index < screenPoints.length; index++) {
      if (index == nearestIndex) continue;
      final double distance = (screenPoints[index] - nearestPoint).distance;
      if (distance < nearestNeighbour) nearestNeighbour = distance;
    }
    final double hitRadius = math.min(_stationHitRadius, nearestNeighbour / 2);
    if (distances[nearestIndex] > hitRadius) return;

    setState(() => _selectedIndex = stations[nearestIndex].index);
    widget.onStationTap(stations[nearestIndex].index);
  }

  void _locateUser() {
    unawaited(_runLocateUser());
  }

  Future<void> _runLocateUser() async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      final LocationController location = context.read<LocationController>();
      final LocationAccessStatus access = await location.requestAccess();
      if (!mounted || access != LocationAccessStatus.granted) return;
      final geo.Position? position =
          location.position ?? await location.waitForPosition();
      if (!mounted || position == null) return;
      _userPosition = position;
      _showUserLocation = true;
      _startCompass();
      setState(() {});
      if (_layersReady) {
        _fitUserLocation(position);
      } else {
        _pendingLocate = true;
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _fitUserLocation(geo.Position position) {
    final List<LatLng> points = _userFitPoints(position);
    final LatLngBounds bounds = points.length == 1
        ? _boundsAround(position.latitude, position.longitude, 0.001)
        : _boundsForPoints(points);
    _flyToBounds(
      bounds,
      padding: const EdgeInsets.all(32),
      duration: _locateDuration,
    );
  }

  List<LatLng> _userFitPoints(geo.Position position) {
    return <LatLng>[
      LatLng(position.latitude, position.longitude),
      ..._accuracyPoints(position),
      ..._directionPoints(position),
    ];
  }

  List<LatLng> _accuracyPoints(geo.Position position) {
    if (!position.hasAccuracy || position.accuracy <= 0) return const [];
    return <LatLng>[
      for (int index = 0; index < 8; index++)
        _destinationPoint(
          position.latitude,
          position.longitude,
          position.accuracy,
          index * 45.0,
        ),
    ];
  }

  List<LatLng> _directionPoints(geo.Position position) {
    final double? heading = _effectiveHeading(position);
    if (heading == null) return const [];
    final double length =
        (position.hasAccuracy && position.accuracy > 0
            ? position.accuracy
            : 30.0) +
        20.0;
    final double spread = _effectiveHeadingSpread(position);
    return <LatLng>[
      _destinationPoint(
        position.latitude,
        position.longitude,
        length,
        heading - spread,
      ),
      _destinationPoint(
        position.latitude,
        position.longitude,
        length,
        heading + spread,
      ),
    ];
  }

  double? _effectiveHeading(geo.Position position) {
    if (_compassHeading != null) return _compassHeading;
    return position.hasHeading ? position.heading : null;
  }

  double _effectiveHeadingSpread(geo.Position position) {
    final double? compassAccuracy = _compassAccuracy;
    final double value =
        compassAccuracy ??
        (position.hasHeadingAccuracy ? position.headingAccuracy : 20.0);
    return value.clamp(12.0, 60.0).toDouble();
  }

  LatLng _destinationPoint(
    double latitude,
    double longitude,
    double distanceMeters,
    double bearingDegrees,
  ) {
    const double earthRadius = 6371000;
    final double bearing = bearingDegrees * math.pi / 180;
    final double lat1 = latitude * math.pi / 180;
    final double lon1 = longitude * math.pi / 180;
    final double angularDistance = distanceMeters / earthRadius;
    final double lat2 = math.asin(
      math.sin(lat1) * math.cos(angularDistance) +
          math.cos(lat1) * math.sin(angularDistance) * math.cos(bearing),
    );
    final double lon2 =
        lon1 +
        math.atan2(
          math.sin(bearing) * math.sin(angularDistance) * math.cos(lat1),
          math.cos(angularDistance) - math.sin(lat1) * math.sin(lat2),
        );
    return LatLng(lat2 * 180 / math.pi, lon2 * 180 / math.pi);
  }

  bool get _stationsReady {
    final int expected = widget.route.primaryStops.length;
    return expected > 0 &&
        widget.stations.length == expected &&
        widget.stations.every(
          (RouteMapStation station) =>
              _validCoordinate(station.stop.lat, station.stop.lng),
        );
  }

  Future<tiles.Style> _readStyle(bool zh) async {
    final String style = await _loadStyle(zh);
    final _MergedStyleClient client = _MergedStyleClient(style);
    _styleClient = client;
    return tiles.StyleReader(
      uri: '$_baseStyleUrl?lang=${zh ? 'tc' : 'en'}',
      httpClient: client,
    ).read();
  }

  Future<void> _prepareMap() async {
    await _resolveWaypoints();
    await _minimumLoadingTime;
  }

  Future<void> _onStyleReady(tiles.Style style) async {
    if (!mounted || _layersReady) return;
    _style = style;
    _attributions = <String>[
      for (final tiles.StyleAttribution attribution in style.attributions)
        attribution.text,
    ];
    await _prepareMap();
    if (!mounted) return;
    _buildRouteGeometry();
    _layersReady = true;
    _refreshBusPoint();
    setState(() {});

    final ({int index, bool withBus})? pending = _pendingFocus;
    if (pending != null) {
      _pendingFocus = null;
      await _focusStationCamera(pending.index, withBus: pending.withBus);
      return;
    }
    if (_pendingLocate && _showUserLocation && _userPosition != null) {
      _pendingLocate = false;
      _fitUserLocation(_userPosition!);
      return;
    }
    final List<LatLng> points = <LatLng>[
      for (final RouteMapStation station in _validStations())
        LatLng(station.stop.lat, station.stop.lng),
    ];
    if (points.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_layersReady) return;
      _flyToBounds(
        _boundsForPoints(points),
        padding: const EdgeInsets.all(44),
        duration: _fitDuration,
      );
    });
  }

  /// Reads the route's own line, and the arrows that mark its direction.
  ///
  /// The route comes from the waypoints service; the stops are the fallback
  /// when it cannot be read, so the map still shows where the line goes.
  void _buildRouteGeometry() {
    final Map<String, dynamic>? waypoints = _waypointsSnapshot;
    _routePath = waypoints == null ? null : RoutePath.fromGeoJson(waypoints);
    final List<RouteMapStation> stations = _validStations();
    final List<LatLng> points = <LatLng>[
      for (final RouteMapStation station in stations)
        LatLng(station.stop.lat, station.stop.lng),
    ];
    final RoutePath? path = _routePath;
    // The line is the waypoints' own geometry: resampling it would cut the
    // corners a bus actually turns at the zoom the page opens a stop in.
    _routePoints = path != null && path.length > 0
        ? <LatLng>[
            for (final RoutePoint point in path.points)
              LatLng(point.lat, point.lng),
          ]
        : points;
    _arrows = _buildArrows();
    _arrowMarkerCache = null;
  }

  Future<void> _resolveWaypoints() async {
    if (_waypointsResolved) return;
    _waypointsResolved = true;
    try {
      _waypointsSnapshot = await _waypointsFuture;
    } catch (error) {
      debugPrint('Unable to read route waypoints: $error');
      _waypointsSnapshot = null;
    }
  }

  /// Places the direction arrows a fixed number of pixels apart.
  ///
  /// The spacing is read off the camera, so the arrows stay the same distance
  /// apart on screen at every zoom instead of crowding together when the map
  /// is zoomed out, and they are rebuilt when the camera settles.
  List<({LatLng point, double bearing})> _buildArrows() {
    final RoutePath? path = _routePath;
    if (path == null || path.length <= 0) return const [];
    final MapCamera camera = _mapController.camera;
    final double probeMeters = math.min(200, path.length);
    final RoutePoint from = path.pointAtDistance(0);
    final RoutePoint to = path.pointAtDistance(probeMeters);
    final double probePixels =
        (camera.latLngToScreenOffset(LatLng(to.lat, to.lng)) -
                camera.latLngToScreenOffset(LatLng(from.lat, from.lng)))
            .distance;
    final double metresPerPixel = probePixels > 1
        ? probeMeters / probePixels
        : 2.0;
    final double spacingMetres = (_arrowSpacingPixels * metresPerPixel).clamp(
      120.0,
      4000.0,
    );
    final int count = math.min(
      _arrowLimit,
      (path.length / spacingMetres).floor(),
    );
    if (count <= 0) return const [];
    final double step = path.length / count;
    final List<({LatLng point, double bearing})> arrows =
        <({LatLng point, double bearing})>[];
    for (int index = 0; index < count; index++) {
      final double distance = step * (index + 0.5);
      final RoutePoint point = path.pointAtDistance(distance);
      final RoutePoint ahead = path.pointAtDistance(
        math.min(path.length, distance + 12),
      );
      final double bearing =
          math.atan2(ahead.lng - point.lng, ahead.lat - point.lat) *
          180 /
          math.pi;
      arrows.add((point: LatLng(point.lat, point.lng), bearing: bearing));
    }
    return arrows;
  }

  void _refreshBusPoint() {
    final bool hadMarker = _busPoint != null;
    _busPoint = _busPathPosition()?.point;
    if ((_busPoint != null) != hadMarker) {
      widget.onBusMarkerChanged?.call(_busPoint != null);
    }
    _syncBusTrailAnimation();
    if (mounted) setState(() {});
  }

  ({double distance, RoutePoint point})? _busPathPosition() {
    final BusEta? bus = widget.nextBus;
    final int? stopIndex = widget.busStopIndex;
    final RoutePath? path = _routePath;
    if (bus == null || stopIndex == null || path == null) return null;
    final RouteMapStation? station = _stationAt(stopIndex);
    if (station == null) return null;
    final RouteProjection? projection = path.project(
      RoutePoint(lat: station.stop.lat, lng: station.stop.lng),
    );
    final RoutePoint stopPoint = RoutePoint(
      lat: station.stop.lat,
      lng: station.stop.lng,
    );
    if (widget.busAtStop) {
      return (distance: projection?.pathDistance ?? 0, point: stopPoint);
    }

    // Raw distance for every operator; Citybus used to be shortened by 0.05 km.
    final double? effectiveDistanceKm = bus.distanceKm;
    if (effectiveDistanceKm == null) return null;
    if (effectiveDistanceKm <= 0) {
      return (distance: projection?.pathDistance ?? 0, point: stopPoint);
    }
    if (projection == null) return null;
    // A distance that runs past the start of the line does not place the bus:
    // the road it was measured on is not this route's, so no dot is drawn.
    final double busDistance =
        projection.pathDistance - effectiveDistanceKm * 1000;
    if (busDistance < 0 || busDistance > path.length) return null;
    return (distance: busDistance, point: path.pointAtDistance(busDistance));
  }

  ({RoutePath path, double start, double end, BusEta bus})? _busTrailRange() {
    if (widget.busAtStop && widget.busStopIndex == 0) return null;
    final BusEta? bus = widget.nextBus;
    final int? expandedIndex = widget.expandedStopIndex;
    final RoutePath? path = _routePath;
    final ({double distance, RoutePoint point})? position = _busPathPosition();
    if (bus == null ||
        expandedIndex == null ||
        path == null ||
        position == null) {
      return null;
    }
    final RouteMapStation? expandedStop = _stationAt(expandedIndex);
    if (expandedStop == null) return null;
    final RouteProjection? end = path.project(
      RoutePoint(lat: expandedStop.stop.lat, lng: expandedStop.stop.lng),
    );
    if (end == null || end.pathDistance - position.distance < 5) return null;
    return (
      path: path,
      start: position.distance,
      end: end.pathDistance,
      bus: bus,
    );
  }

  void _syncBusTrailAnimation() {
    // The camera starting to move stops the animation and drops the trail; it
    // is put back when the camera reports itself idle.
    if (_cameraMoving) return;
    final ({RoutePath path, double start, double end, BusEta bus})? range =
        _busTrailRange();
    if (range != null) {
      _busTrailController.duration = Duration(
        milliseconds: _busTrailScreenDuration(range) ?? 3200,
      );
      if (!_busTrailController.isAnimating && _busTrailRestartTimer == null) {
        _busTrailController.forward(from: 0);
      }
    } else {
      _busTrailRestartTimer?.cancel();
      _busTrailRestartTimer = null;
      if (_busTrailController.isAnimating) {
        _busTrailController.stop();
      }
      _busTrailController.value = 0;
    }
  }

  int? _busTrailScreenDuration(
    ({RoutePath path, double start, double end, BusEta bus}) range,
  ) {
    if (!_layersReady) return null;
    const int sampleCount = 48;
    final double span = range.end - range.start;
    final List<LatLng> points = <LatLng>[
      for (int index = 0; index <= sampleCount; index++)
        _latLngAt(range.path, range.start + span * index / sampleCount),
    ];
    final MapCamera camera = _mapController.camera;
    double pixels = 0;
    Offset? previous;
    for (final LatLng point in points) {
      final Offset screen = camera.latLngToScreenOffset(point);
      if (previous != null) pixels += (screen - previous).distance;
      previous = screen;
    }
    if (pixels <= 0) return null;
    return (pixels / _busTrailScreenPixelsPerSecond * 1000).round().clamp(
      500,
      60000,
    );
  }

  LatLng _latLngAt(RoutePath path, double distance) {
    final RoutePoint point = path.pointAtDistance(distance);
    return LatLng(point.lat, point.lng);
  }

  /// The trail's points and the gradient that fades it towards its head.
  ///
  /// The trail used to be hundreds of one-segment features in a GeoJSON source,
  /// each carrying its own opacity. A polyline gradient says the same in one
  /// line, so the moving band costs one shape per frame instead of hundreds.
  ({List<LatLng> points, List<Color> colors, List<double> stops})? _trailShape(
    ({RoutePath path, double start, double end, BusEta bus}) range,
    Color colour,
  ) {
    const int sampleCount = 64;
    const int stopCount = 26;
    final double span = range.end - range.start;
    final double trailLength = span * _busTrailFraction;
    final double headDistance =
        range.start +
        span * (1 + _busTrailFraction) * _busTrailController.value;
    final List<LatLng> points = <LatLng>[
      for (int index = 0; index <= sampleCount; index++)
        _latLngAt(range.path, range.start + span * index / sampleCount),
    ];
    final List<Color> colors = <Color>[];
    final List<double> stops = <double>[];
    for (int index = 0; index < stopCount; index++) {
      final double t = index / (stopCount - 1);
      final double distance = range.start + span * t;
      final double age = headDistance - distance;
      double opacity = 0;
      if (age >= 0 && age <= trailLength && trailLength > 0) {
        opacity = 0.96 * math.pow(1 - age / trailLength, 1.35).toDouble();
      }
      colors.add(colour.withValues(alpha: opacity.clamp(0.0, 0.96)));
      stops.add(t);
    }
    return (points: points, colors: colors, stops: stops);
  }

  List<RouteMapStation> _validStations() {
    return <RouteMapStation>[
      for (final RouteMapStation station in widget.stations)
        if (_validCoordinate(station.stop.lat, station.stop.lng)) station,
    ];
  }

  LatLngBounds _boundsForPoints(List<LatLng> points) {
    if (points.length == 1) {
      return _boundsAround(
        points.first.latitude,
        points.first.longitude,
        0.004,
      );
    }
    double west = points.first.longitude;
    double east = points.first.longitude;
    double south = points.first.latitude;
    double north = points.first.latitude;
    for (final LatLng point in points) {
      west = math.min(west, point.longitude);
      east = math.max(east, point.longitude);
      south = math.min(south, point.latitude);
      north = math.max(north, point.latitude);
    }
    if (west == east || south == north) {
      return _boundsAround((south + north) / 2, (west + east) / 2, 0.004);
    }
    return LatLngBounds(LatLng(south, west), LatLng(north, east));
  }

  LatLngBounds _boundsAround(double lat, double lng, double delta) {
    return LatLngBounds(
      LatLng(lat - delta, lng - delta),
      LatLng(lat + delta, lng + delta),
    );
  }

  Future<String> _loadStyle(bool zh) async {
    final String lang = zh ? 'tc' : 'en';
    final String? cached = _styleCache[lang];
    if (cached != null) return cached;

    final Uri baseUri = Uri.parse(_baseStyleUrl);
    final Uri labelUri = Uri.parse(
      '$_labelStyleBase/$lang/WGS84/resources/styles/root.json',
    );
    final List<http.Response> responses =
        await Future.wait(<Future<http.Response>>[
          http.get(baseUri).timeout(const Duration(seconds: 30)),
          http.get(labelUri).timeout(const Duration(seconds: 30)),
        ]);
    if (responses.any((http.Response response) => response.statusCode != 200)) {
      throw Exception('Unable to load map style');
    }
    final dynamic baseJson = jsonDecode(utf8.decode(responses[0].bodyBytes));
    final dynamic labelJson = jsonDecode(utf8.decode(responses[1].bodyBytes));
    if (baseJson is! Map || labelJson is! Map) {
      throw const FormatException('Invalid map style');
    }

    final Map<String, dynamic> base = _map(baseJson);
    final Map<String, dynamic> label = _map(labelJson);
    final Map<String, dynamic> baseSources = _map(base['sources']);
    final Map<String, dynamic> labelSources = _map(label['sources']);
    final Map<String, dynamic> baseSource = _map(baseSources['esri']);
    final Map<String, dynamic> labelSource = _map(labelSources['esri']);

    baseSource['maxzoom'] = 15;
    baseSource['attribution'] = zh
        ? "<a href='https://api.portal.hkmapservice.gov.hk/disclaimer'>&copy; 地圖由地政總署提供</a>"
        : "<a href='https://api.portal.hkmapservice.gov.hk/disclaimer'>&copy; Map provided by Lands Department</a>";
    // The label service is a second host, and its TileJSON reference is
    // relative to its own style: the merged document keeps an absolute one so
    // the reader resolves its tiles from the label host rather than this one.
    labelSource['url'] = '$_labelStyleBase/$lang/WGS84/';
    labelSource['maxzoom'] = 15;
    labelSource['attribution'] = zh
        ? '&copy; 地圖標籤由 GeoData Hong Kong 提供'
        : '&copy; Map labels by GeoData Hong Kong';

    final List<dynamic> baseLayers = base['layers'] is List
        ? base['layers'] as List<dynamic>
        : const [];
    final List<dynamic> labelLayers = label['layers'] is List
        ? label['layers'] as List<dynamic>
        : const [];
    final List<Map<String, dynamic>> layers = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'background',
        'type': 'background',
        'paint': <String, dynamic>{'background-color': _mapBackgroundColor},
      },
    ];
    for (final dynamic value in baseLayers) {
      if (value is! Map) continue;
      final Map<String, dynamic> layer = _map(value);
      if (layer['id'] == 'mainland_mask/0/1') {
        final Map<String, dynamic> paint = _map(layer['paint']);
        paint['fill-color'] = _mapBackgroundColor;
        layer['paint'] = paint;
      }
      layers.add(layer);
    }
    for (int index = 0; index < labelLayers.length; index++) {
      final dynamic value = labelLayers[index];
      if (value is! Map) continue;
      final Map<String, dynamic> layer = _map(value);
      layer['id'] = 'labels/${layer['id'] ?? 'layer-$index'}';
      if (layer.containsKey('source')) layer['source'] = 'labels';
      layers.add(layer);
    }

    base['sources'] = <String, dynamic>{
      'esri': baseSource,
      'labels': labelSource,
    };
    base['layers'] = layers;
    base['glyphs'] = labelUri
        .resolve(label['glyphs']?.toString() ?? '')
        .toString()
        .replaceAll('%7B', '{')
        .replaceAll('%7D', '}');
    if (base['sprite'] != null) {
      base['sprite'] = baseUri.resolve(base['sprite'].toString()).toString();
    }
    base['name'] = 'HKTransports';
    final String style = jsonEncode(base);
    _styleCache[lang] = style;
    return style;
  }

  void _retryStyle() {
    final bool zh = _isChinese ?? true;
    _styleCache.remove(zh ? 'tc' : 'en');
    _style?.dispose();
    _style = null;
    _styleClient?.close();
    _styleClient = null;
    _layersReady = false;
    _waypointsResolved = false;
    _waypointsSnapshot = null;
    setState(() {
      _styleFuture = _readStyle(zh);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppSettings settings = context.watch<AppSettings>();
    final bool dimMap =
        theme.brightness == Brightness.dark && settings.dimMapInDarkMode;
    final Future<tiles.Style>? styleFuture = _styleFuture;
    return SizedBox(
      height: 256,
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(24),
          bottom: Radius.circular(8),
        ),
        child: FutureBuilder<tiles.Style>(
          future: styleFuture,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return _errorState(theme, settings);
            }
            final tiles.Style? style = snapshot.data;
            if (style == null || !_stationsReady) {
              return ColoredBox(
                color: theme.colorScheme.surfaceContainerHigh,
                child: const Center(child: M3ELoadingIndicator()),
              );
            }
            if (!_layersReady) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) unawaited(_onStyleReady(style));
              });
            }
            return Stack(
              children: <Widget>[
                FlutterMap(
                  key: ValueKey<String>('route-map-${_isChinese == true}'),
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: _initialCenter(),
                    initialZoom: _initialZoom,
                    minZoom: _minZoom,
                    maxZoom: _maxZoom,
                    backgroundColor: _mapBackground,
                    // The map is never turned: every marker, the trail and the
                    // arrows are read north-up, and a rotated basemap would
                    // leave the compass as the only way back.
                    interactionOptions: const InteractionOptions(
                      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                    ),
                    onTap: _onMapTap,
                    onPositionChanged: _onPositionChanged,
                  ),
                  children: _mapLayers(theme),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      color: dimMap
                          ? Colors.black.withValues(alpha: 0.16)
                          : Colors.transparent,
                    ),
                  ),
                ),
                Positioned.fill(
                  child: MapAttribution(
                    attributions: _attributions,
                    padding: const EdgeInsets.fromLTRB(42, 0, 10, 10),
                  ),
                ),
                if (settings.locationEnabled)
                  Positioned(
                    right: 10,
                    bottom: 48,
                    child: Material(
                      color: theme.scaffoldBackgroundColor,
                      shape: const CircleBorder(),
                      child: SizedBox.square(
                        dimension: 30,
                        child: IconButton(
                          tooltip: settings.text('定位', 'My location'),
                          onPressed: _locating ? null : _locateUser,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          icon: _locating
                              ? const SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.my_location, size: 18),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: 10,
                  bottom: 10,
                  child: IgnorePointer(
                    child: Image.asset(
                      'assets/images/landsd.png',
                      width: 22,
                      height: 21,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.high,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _errorState(ThemeData theme, AppSettings settings) {
    return ColoredBox(
      color: theme.colorScheme.surfaceContainerHigh,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.map_outlined, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 8),
            Text(settings.text('無法載入地圖', 'Unable to load map')),
            M3EButton.text(
              onPressed: _retryStyle,
              child: Text(settings.text('重試', 'Retry')),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _mapLayers(ThemeData theme) {
    final tiles.Style? style = _style;
    final ColorScheme scheme =
        AppColorSchemes.lightOf(context) ?? theme.colorScheme;
    final List<Widget> layers = <Widget>[
      if (style != null)
        tiles.VectorTileLayer(
          theme: style.theme,
          tileProviders: style.providers,
          rasterSources: style.rasterSources,
          sprites: style.sprites,
          glyphs: style.glyphs,
        ),
    ];
    if (!_layersReady) return layers;

    final geo.Position? position = _showUserLocation ? _userPosition : null;
    if (position != null) {
      layers.addAll(_userLayers(position));
    }

    if (_routePoints.length > 1) {
      layers.add(
        PolylineLayer(
          polylines: <Polyline<Object>>[
            Polyline<Object>(
              points: _routePoints,
              strokeWidth: 4,
              color: scheme.primary.withValues(alpha: 0.9),
              strokeCap: StrokeCap.round,
              strokeJoin: StrokeJoin.round,
            ),
          ],
        ),
      );
    }

    final ({RoutePath path, double start, double end, BusEta bus})? range =
        _cameraMoving ? null : _busTrailRange();
    if (range != null) {
      layers.add(
        AnimatedBuilder(
          animation: _busTrailController,
          builder: (BuildContext context, Widget? child) {
            final ({
              List<LatLng> points,
              List<Color> colors,
              List<double> stops,
            })?
            trail = _trailShape(range, scheme.surface);
            final ({
              List<LatLng> points,
              List<Color> colors,
              List<double> stops,
            })?
            band = _trailShape(
              range,
              busColorFor(
                widget.route.brandOf(range.bus.company),
                scheme.primary,
              ),
            );
            if (trail == null || band == null) return const SizedBox.shrink();
            return Stack(
              children: <Widget>[
                if (trail.points.length > 1)
                  // The trail runs along the route line, so a halo underneath
                  // separates it from both the route line and the map. Without
                  // it the animated tail is only visible where its colour
                  // happens to differ from the line.
                  PolylineLayer(
                    polylines: <Polyline<Object>>[
                      Polyline<Object>(
                        points: trail.points,
                        strokeWidth: 10,
                        gradientColors: trail.colors,
                        colorsStop: trail.stops,
                        strokeCap: StrokeCap.butt,
                      ),
                    ],
                  ),
                if (band.points.length > 1)
                  PolylineLayer(
                    polylines: <Polyline<Object>>[
                      Polyline<Object>(
                        points: band.points,
                        strokeWidth: 6,
                        gradientColors: band.colors,
                        colorsStop: band.stops,
                        strokeCap: StrokeCap.butt,
                      ),
                    ],
                  ),
              ],
            );
          },
        ),
      );
    }

    layers.add(MarkerLayer(markers: _arrowMarkers()));

    layers.add(_stationLayer(scheme));
    layers.add(_selectedStationLayer(scheme));

    if (position != null) {
      layers.add(
        MarkerLayer(
          markers: <Marker>[
            Marker(
              point: LatLng(position.latitude, position.longitude),
              width: 18,
              height: 18,
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  color: _userColor,
                  shape: BoxShape.circle,
                  border: Border.fromBorderSide(
                    BorderSide(color: Colors.white, width: 2.5),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final RoutePoint? bus = _busPoint;
    final BusEta? nextBus = widget.nextBus;
    if (bus != null && nextBus != null) {
      final Color brand = busColorFor(
        widget.route.brandOf(nextBus.company),
        scheme.primary,
      );
      layers.add(
        MarkerLayer(
          markers: <Marker>[
            Marker(
              point: LatLng(bus.lat, bus.lng),
              width: 18,
              height: 18,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: brand,
                  shape: BoxShape.circle,
                  // The outline keeps the dot apart from the route line and
                  // the map.
                  border: Border.all(color: busDotOutline(brand), width: 3),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return layers;
  }

  List<Widget> _userLayers(geo.Position position) {
    final List<Widget> layers = <Widget>[];
    if (position.hasAccuracy && position.accuracy > 0) {
      layers.add(
        CircleLayer(
          circles: <CircleMarker>[
            CircleMarker(
              point: LatLng(position.latitude, position.longitude),
              radius: position.accuracy,
              useRadiusInMeter: true,
              color: _userColor.withValues(alpha: 0.16),
              borderStrokeWidth: 1,
              borderColor: _userColor,
            ),
          ],
        ),
      );
    }
    final double? heading = _effectiveHeading(position);
    if (heading != null) {
      final double length =
          (position.hasAccuracy && position.accuracy > 0
              ? position.accuracy
              : 30.0) +
          20.0;
      final double spread = _effectiveHeadingSpread(position);
      layers.add(
        PolygonLayer(
          polygons: <Polygon>[
            Polygon(
              points: <LatLng>[
                LatLng(position.latitude, position.longitude),
                _destinationPoint(
                  position.latitude,
                  position.longitude,
                  length,
                  heading - spread,
                ),
                _destinationPoint(
                  position.latitude,
                  position.longitude,
                  length,
                  heading + spread,
                ),
              ],
              color: _userColor.withValues(alpha: 0.22),
            ),
          ],
        ),
      );
    }
    return layers;
  }

  /// The stop dots, built once per route and selection.
  ///
  /// The map redraws on every tick of a camera flight, and a list of markers
  /// rebuilt on each one is what makes the flight stutter: the dots carry the
  /// same widgets until the route or the open stop changes, so the frames
  /// between only move them.
  Widget _stationLayer(ColorScheme scheme) {
    final List<Marker>? cached = _stationMarkers;
    if (cached != null &&
        _stationMarkersStations == widget.stations &&
        _stationMarkersSelection == _selectedIndex &&
        _stationMarkersColor == scheme.primary) {
      return MarkerLayer(markers: cached);
    }
    final List<Marker> markers = <Marker>[
      for (final RouteMapStation station in _validStations())
        if (station.index != _selectedIndex)
          _stationMarker(station, scheme.primary),
    ];
    _stationMarkers = markers;
    _stationMarkersStations = widget.stations;
    _stationMarkersSelection = _selectedIndex;
    _stationMarkersColor = scheme.primary;
    return MarkerLayer(markers: markers);
  }

  /// The open stop's dot, pulsing so it is found again after a flight.
  Widget _selectedStationLayer(ColorScheme scheme) {
    final int? selected = _selectedIndex;
    final RouteMapStation? station = selected == null
        ? null
        : _stationAt(selected);
    if (station == null) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: _pulseController,
      builder: (BuildContext context, Widget? child) {
        final double alpha = 0.2 + _pulseController.value * 0.8;
        return MarkerLayer(
          markers: <Marker>[
            _stationMarker(station, scheme.primary.withValues(alpha: alpha)),
          ],
        );
      },
    );
  }

  Marker _stationMarker(RouteMapStation station, Color color) {
    return Marker(
      point: LatLng(station.stop.lat, station.stop.lng),
      // A circle of radius 6 with a 1.5 stroke sat outside it, which is the dot
      // the MapLibre style drew.
      width: 13.5,
      height: 13.5,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 1.5),
        ),
      ),
    );
  }

  /// The direction arrows, built once per arrow set.
  ///
  /// They are spaced in pixels, so they are rebuilt when the camera settles and
  /// not before: a flight that rebuilt two hundred rotated assets per tick is
  /// what the arrows cost before this.
  List<Marker> _arrowMarkers() {
    return _arrowMarkerCache ??= <Marker>[
      for (final ({LatLng point, double bearing}) arrow in _arrows)
        Marker(
          point: arrow.point,
          width: _arrowSize,
          height: _arrowSize,
          child: Transform.rotate(
            angle: (arrow.bearing + 90) * math.pi / 180,
            child: Image.asset(
              _arrowAsset,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.high,
            ),
          ),
        ),
    ];
  }

  LatLng _initialCenter() {
    final List<RouteMapStation> valid = _validStations();
    if (valid.isEmpty) {
      return const LatLng(22.3193, 114.1694);
    }
    double lat = 0;
    double lng = 0;
    for (final RouteMapStation station in valid) {
      lat += station.stop.lat;
      lng += station.stop.lng;
    }
    return LatLng(lat / valid.length, lng / valid.length);
  }

  bool _validCoordinate(double lat, double lng) {
    return lat.abs() <= 90 && lng.abs() <= 180 && !(lat == 0 && lng == 0);
  }

  Map<String, dynamic> _map(dynamic value) {
    if (value is! Map) return <String, dynamic>{};
    return value.map(
      (dynamic key, dynamic value) => MapEntry(key.toString(), value),
    );
  }
}

/// Serves the merged Hong Kong style to [tiles.StyleReader].
///
/// The basemap and the label service are two documents on two hosts, and the
/// style the map draws is one document made of both. The reader fetches the
/// style through this client, which answers with the merged one; everything it
/// then asks for (the TileJSON of each source, sprites, glyphs) goes to the
/// network untouched.
class _MergedStyleClient extends http.BaseClient {
  _MergedStyleClient(this._styleJson);

  final String _styleJson;
  final http.Client _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.url.host == RouteMapState._styleHost &&
        request.url.path.endsWith('/resources/styles/root.json')) {
      final List<int> bytes = utf8.encode(_styleJson);
      return Future<http.StreamedResponse>.value(
        http.StreamedResponse(
          Stream<List<int>>.value(bytes),
          200,
          contentLength: bytes.length,
          request: request,
          headers: const <String, String>{'content-type': 'application/json'},
        ),
      );
    }
    return _inner.send(request);
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }
}
