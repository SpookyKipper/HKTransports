import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_compass/flutter_compass.dart';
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
import 'package:maplibre/maplibre.dart';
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
    this.variants = const <RouteEntry>[],
  });

  final RouteEntry route;

  /// The departures a merged line was folded from, whose alignments are drawn
  /// over its own: an NLB number's trips do not all take the same roads.
  final List<RouteEntry> variants;
  final List<RouteMapStation> stations;
  final ValueChanged<int> onStationTap;

  /// The first live ETA for the expanded stop, when its proprietary distance
  /// is available.
  final BusEta? nextBus;

  /// The route stop whose first ETA should be drawn. This may be an upstream
  /// stop when upstream resolution is active.
  final int? busStopIndex;

  /// Whether the bus is currently at [busStopIndex] rather than before it.
  final bool busAtStop;

  /// The stop currently expanded in the route list. Camera focus keeps this
  /// stop in view on its own; the bus is only fitted on request.
  final int? expandedStopIndex;

  /// Called when this map gains or loses the bus marker.
  ///
  /// Whether a row can be drawn is decided here, where the route geometry and
  /// the stop's distance along it are known: a distance that runs past the
  /// start of the line draws no dot. The route page hides its bus button while
  /// this is false instead of offering a press that has nothing to show.
  final ValueChanged<bool>? onBusMarkerChanged;

  @override
  RouteMapState createState() => RouteMapState();
}

class RouteMapState extends State<RouteMap>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  // Two controllers (the pulse and the bus trail) share this state, so the
  // single-ticker mixin is not usable here.
  static const String _baseStyleUrl =
      'https://mapapi.hkmapservice.gov.hk/gs/api/v1.0.0/vt/basemap/WGS84/resources/styles/root.json';
  static const String _basemapTiles =
      'https://mapapi.hkmapservice.gov.hk/gs/api/v1.0.0/vt/basemap/WGS84/tile/{z}/{y}/{x}.pbf';

  /// The route map's permanent base: the Lands Department's ground at zooms
  /// 8 to 11, drawn under everything the basemap draws. It asks for the same
  /// tiles as the basemap itself, only never above zoom 11.
  ///
  /// A flight crosses zoom levels, and at each one the basemap drops the tiles
  /// it held and asks for the next level's: for a frame or two of that flight
  /// the basemap draws nothing at all, so the route line and its stops sat on
  /// a flat panel, which reads as a broken map. The engine cannot be talked out
  /// of it — measured at 4 to 5 such frames per far flight with the flight
  /// slowed to 2.8 s, its apex capped to one zoom level, tolerant of tiles 5
  /// zoom levels off, and with the labels source removed. So the flight is
  /// covered instead, by the basemap's own cartography at a zoom the map holds
  /// on to: this source stops at [_baseMaxZoom], and the map overzooms it
  /// rather than asking for the zooms the flight passes through.
  ///
  /// Vector rather than a picture for the same reason the smear of one had to
  /// go: geometry scales with the camera, so a frame held at zoom 15 shows
  /// blocks and roads rather than a blurred ground colour, and a road line
  /// stays a line instead of widening into a yellow band.
  static const String _baseSourceId = 'base-vector';
  static const double _baseMinZoom = 8;
  static const double _baseMaxZoom = 13;

  /// The base layers a flight's zoom band needs, as the style's own names.
  ///
  /// The Lands Department numbers its layers by the zoom they belong to, and
  /// the number shifts with the zoom — `11_BLDGPOLY_50K` at 12, `12_BLDGPOLY_50K`
  /// at 13 — so the names are read from the style rather than written here, and
  /// a name whose tiles are not loaded for the current zoom simply draws
  /// nothing.
  static bool _isBaseLayer(String name) => _baseRank(name) >= 0;

  /// Where a source layer sits in the base, in the order the basemap paints it,
  /// or -1 for a layer that is not part of the ground.
  static int _baseRank(String name) {
    if (name.contains('Seafill')) return 0;
    if (name.contains('ELEVPOLY') || name.contains('LANDPOLY')) return 1;
    if (name.contains('Elevation')) return 2;
    if (name.contains('HYDRPOLY')) return 3;
    if (name.contains('BLDGPOLY')) return 4;
    if (name.contains('TSPTLINE')) return 5;
    return -1;
  }

  /// Whether a road source layer is one the base draws.
  ///
  /// The department splits roads into classes up to 46, the minor streets last.
  /// The base draws the first twelve: they are the ones that say where a
  /// neighbourhood is on a frame the basemap left empty, and the rest would be
  /// another fifty layers for streets no one reads at that size.
  static bool _isBaseRoad(String name) {
    final int separator = name.lastIndexOf(':');
    if (separator < 0) return true;
    final int? roadClass = int.tryParse(name.substring(separator + 1));
    return roadClass == null || roadClass <= 12;
  }

  /// The colours of the basemap's own ground, so the base reads as the map's
  /// own shadow and not as a second map underneath it.
  static const String _baseLandColor = '#EFEADF';
  static const String _baseHillColor = '#CBD8B6';
  static const String _baseWaterColor = '#C4D6E0';
  static const String _baseBlockColor = '#CECDE2';
  static const String _baseRoadColor = '#E8DCC2';

  static const String _labelStyleBase =
      'https://mapapi.geodata.gov.hk/gs/api/v1.0.0/vt/label/hk';
  static const String _labelTilesBase =
      'https://mapapi.geodata.gov.hk/gs/api/v1.0.0/vt/label/hk';

  /// The Liberty style from OpenStreetMap data, served by OpenFreeMap.
  ///
  /// It carries its own glyphs, sprite and vector source, so it is used as it
  /// arrives instead of being merged with the Lands Department layers. The
  /// credit comes from the source's TileJSON, which the map reports once it
  /// loads.
  static const String _libertyStyleUrl =
      'https://tiles.openfreemap.org/styles/liberty';

  /// [style] with Liberty's extruded buildings dropped, which is the 2D map.
  ///
  /// Liberty draws its buildings twice: a flat footprint layer at street zooms
  /// and a `building-3d` fill-extrusion from zoom 14 that stands each one up.
  /// The extrusion is the only part carrying height, so leaving it out is what
  /// makes the 2D entry flat instead of 3D seen from a different camera. A
  /// style that cannot be read is returned as it arrived rather than losing the
  /// whole map over the difference.
  static String _withoutExtrudedBuildings(String style) {
    final dynamic document = jsonDecode(style);
    if (document is! Map) return style;
    final dynamic layers = document['layers'];
    if (layers is! List) return style;
    layers.removeWhere(
      (dynamic layer) => layer is Map && layer['type'] == 'fill-extrusion',
    );
    return jsonEncode(document);
  }

  /// Esri's World Imagery, which is the satellite map.
  ///
  /// Imagery arrives as photographs rather than a vector style, so the style is
  /// written here: one raster source, a background for the frames still loading
  /// and nothing else. The page's own route, stations and bus are drawn over it
  /// as they are over every other basemap. The credit is the service's own
  /// copyright text, verbatim and in English: the operator publishes that
  /// wording, and the Lands Department's Chinese credit exists because they
  /// asked for one.
  static String _esriSatelliteStyle() {
    return jsonEncode(<String, dynamic>{
      'version': 8,
      'name': 'ESRI Satellite',
      'sources': <String, dynamic>{
        'esri-imagery': <String, dynamic>{
          'type': 'raster',
          'tiles': <String>[
            'https://server.arcgisonline.com/ArcGIS/rest/services/'
                'World_Imagery/MapServer/tile/{z}/{y}/{x}',
          ],
          'tileSize': 256,
          'maxzoom': 19,
          'attribution':
              'Source: Esri, Vantor, Earthstar Geographics, and the GIS User '
              'Community',
        },
      },
      'layers': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'background',
          'type': 'background',
          'paint': <String, dynamic>{'background-color': _mapBackgroundColor},
        },
        <String, dynamic>{
          'id': 'esri-imagery',
          'type': 'raster',
          'source': 'esri-imagery',
        },
      ],
    });
  }

  static final Map<String, String> _styleCache = {};
  static const String _routeSourceId = 'route-path';
  static const String _routeLayerId = 'route-path-line';
  static const String _routeArrowLayerId = 'route-path-arrows';
  static const String _stationSourceId = 'route-stations';
  static const String _stationLayerId = 'route-stations-layer';
  static const String _busSourceId = 'next-bus';
  static const String _busLayerId = 'next-bus-layer';
  static const String _busTrailSourceId = 'next-bus-trail';
  static const String _busTrailLayerId = 'next-bus-trail-layer';
  static const String _busTrailHaloLayerId = 'next-bus-trail-halo-layer';
  static const String _arrowImageName = 'route-direction-arrow';
  static const double _stationHitRadius = 26;
  static const double _stationFocusSpan = 0.0012;
  static const double _busTrailScreenPixelsPerSecond = 110;
  static const double _busTrailFraction = 0.42;
  static const double _busTrailCameraMoveThresholdKm = 0.2;
  static const Duration _cameraQuietDelay = Duration(milliseconds: 400);

  /// How fast a station flight travels, and the range its duration may take.
  ///
  /// One duration for every flight made them all the same length: two stops
  /// either side of a junction crawled for 2.8 s while a jump across the
  /// territory was right. The flight now takes the time the ground it covers
  /// calls for, held between a floor and a ceiling — the floor because a stop
  /// one street away should read as a move and not a cut, the ceiling because
  /// a long flight is the one whose tiles need the time to arrive. MapLibre
  /// asks for a flight's target tiles as it lands, and at 900 ms a stop two
  /// streets away used to arrive on a blank basemap for a frame or two.
  static const double _stationFlightKmPerSecond = 3;

  /// One zoom level counts as this much ground: halving the scale moves the
  /// view about as far as a couple of kilometres does.
  static const double _stationFlightZoomKm = 1.5;
  static const Duration _stationFlightMin = Duration(milliseconds: 900);
  static const Duration _stationFlightMax = Duration(milliseconds: 2800);

  /// One zoom level of pull-back per this much ground crossed, and the most a
  /// flight pulls back whatever it crosses.
  ///
  /// The pull-back is what tells the eye how far the camera went: a hop to the
  /// next stop barely leaves the zoom it was at, and a jump across the
  /// territory has to pull out to read as one move at all. A fixed one level
  /// for every flight got it backwards — a street-to-street move pulled out as
  /// far as a cross-district jump did, and the jump, capped, barely pulled out.
  ///
  /// A short hop comes out where the engine's own apex lands it — both stops
  /// are in view already, so there is nothing to pull out for. The cap is what
  /// the engine has no answer for: left alone it keeps the start and the stop
  /// in one frame, which for a jump across the territory is the whole route at
  /// once, a frame that belongs to no stop. A far jump pulls back
  /// [_stationFlightMaxDip] levels and travels, rather than shrinking the
  /// route to a thumbnail first.
  static const double _stationFlightKmPerDip = 2.5;
  static const double _stationFlightMaxDip = 2.5;

  /// How long the camera takes to fit the route and the user's location.
  static const Duration _routeFitFlight = Duration(milliseconds: 1200);

  /// The zoom a station flight never pulls back past.
  ///
  /// Left to itself the engine picks an apex that keeps both the start and the
  /// stop in view, which for a jump across the territory is zoom 12 or lower.
  /// The basemap draws no buildings there — its fine layers start higher up —
  /// so a far jump dropped into a sparse road web, then climbed back to the
  /// dense map at the stop: the flicker that made far flights look broken.
  /// Above [_stationFlightFloor] every tile the flight crosses is drawn from
  /// the same detailed set, so the map only ever gets closer.
  static const double _stationFlightFloor = 14;

  /// The zoom a flight over [ground] kilometres pulls back to from
  /// [currentZoom].
  ///
  /// A camera already at or below [_stationFlightFloor] pulls back no further:
  /// it is showing the whole route, and dipping from there would cross the
  /// zooms that have no buildings for nothing.
  static double _flightApex(double currentZoom, double ground) {
    final double dip = math.min(
      _stationFlightMaxDip,
      ground / _stationFlightKmPerDip,
    );
    final double apex = math.max(_stationFlightFloor, currentZoom - dip);
    return math.min(currentZoom, apex);
  }

  /// The zoom that fits [box] in a map [_mapHeight] tall.
  ///
  /// A world is 512 * 2^zoom pixels wide, so its height spans
  /// 360 * _mapHeight / (512 * 2^zoom) degrees of longitude. This is the zoom a
  /// station flight lands on, which decides both how long it takes and whether
  /// it dips on the way.
  static double _fitZoom(GeoBox box) {
    final Geographic centre = _boxCentre(box);
    final double span = math.max(
      box.east - box.west,
      (box.north - box.south) / math.cos(centre.lat * math.pi / 180),
    );
    return math.log(360 * _mapHeight / (512 * span)) / math.ln2;
  }

  /// How far the zoom a flight lands on may sit from the one it leaves and
  /// still be the same view of the map.
  static const double _stationFlightSameZoom = 0.1;

  /// The zoom a station flight pulls out to, or null when it should not.
  ///
  /// Only a flight that lands on the zoom it left pulls out and comes back: that
  /// move would otherwise read as a pan, and the dip is what makes it read as a
  /// jump. A flight that changes zoom already reads as one, and pulling the
  /// camera further out first only puts more tiles between the two views, so the
  /// engine's own apex is left to it there.
  @visibleForTesting
  static double? stationFlightPeakZoom(
    double currentZoom,
    double fitZoom,
    double ground,
  ) {
    if ((currentZoom - fitZoom).abs() > _stationFlightSameZoom) return null;
    return _flightApex(currentZoom, ground);
  }

  /// The flight a camera move makes: [paced] for the page's own speed, the
  /// reader's one duration for every move when they set one.
  ///
  /// One place decides it, so the setting holds for every flight the map makes:
  /// opening on the nearest stop, expanding a stop, fitting the bus, fitting
  /// the whole route, and centring on the reader's own position.
  @visibleForTesting
  static CameraAnimation teleportFlight(
    MapTeleportSpeed speed,
    Duration custom,
    CameraAnimation paced,
  ) {
    return speed == MapTeleportSpeed.custom
        ? CameraAnimation.fly(duration: custom)
        : paced;
  }

  /// The speed the reader chose for the map's camera moves.
  MapTeleportSpeed get _teleportSpeed =>
      context.read<AppSettings>().mapTeleportSpeed;

  /// The one duration the reader asked every flight to take.
  Duration get _teleportCustomFlight =>
      Duration(milliseconds: context.read<AppSettings>().mapTeleportCustomMs);

  /// The middle of [box].
  static Geographic _boxCentre(GeoBox box) {
    return Geographic(
      lon: (box.east + box.west) / 2,
      lat: (box.north + box.south) / 2,
    );
  }

  /// How far apart two points are, in kilometres.
  static double _distanceKm(Geographic first, Geographic second) {
    const double earthRadiusKm = 6371;
    final double firstLat = first.lat * math.pi / 180;
    final double secondLat = second.lat * math.pi / 180;
    final double deltaLat = secondLat - firstLat;
    final double deltaLon = (second.lon - first.lon) * math.pi / 180;
    final double a =
        math.pow(math.sin(deltaLat / 2), 2) +
        math.cos(firstLat) *
            math.cos(secondLat) *
            math.pow(math.sin(deltaLon / 2), 2);
    return 2 * earthRadiusKm * math.asin(math.min(1, math.sqrt(a)));
  }

  /// How long a flight from [camera] to [target] should take, from the ground
  /// it covers, [ground] kilometres, and the zoom it changes by.
  Duration _stationFlightDuration(
    CameraPosition camera,
    GeoBox target,
    double ground,
  ) {
    final double targetZoom = _fitZoom(target);
    final double travel =
        ground + (camera.zoom - targetZoom).abs() * _stationFlightZoomKm;
    final int milliseconds = (travel / _stationFlightKmPerSecond * 1000)
        .round();
    return Duration(
      milliseconds: milliseconds.clamp(
        _stationFlightMin.inMilliseconds,
        _stationFlightMax.inMilliseconds,
      ),
    );
  }

  static const Duration _userFitFlight = Duration(milliseconds: 1000);
  static const String _mapBackgroundColor = '#F5F2EA';
  static const String _userLocationSourceId = 'user-location';
  static const String _userLocationLayerId = 'user-location-layer';
  static const String _userAccuracySourceId = 'user-accuracy';
  static const String _userAccuracyLayerId = 'user-accuracy-layer';
  static const String _userDirectionSourceId = 'user-direction';
  static const String _userDirectionLayerId = 'user-direction-layer';
  static const String _userColor = '#1E88E5';

  MapController? _mapController;
  StyleController? _styleController;
  List<String> _attributions = const [];
  Future<String>? _styleFuture;
  Future<String>? _mapFuture;
  Future<Map<String, dynamic>?>? _waypointsFuture;

  /// The alignment of each of [RouteMap.variants], drawn over the route's own.
  Future<List<Map<String, dynamic>>>? _variantWaypointsFuture;
  bool? _isChinese;
  String? _styleKey;
  bool _layersReady = false;

  /// Whether the page's own focus is expected to be the camera's first move.
  ///
  /// The page opens on the stop nearest the reader. Fitting the whole route
  /// first put a second flight in front of that one, so the opening camera is
  /// left where the map started and the flight to the stop becomes the first
  /// thing the reader sees.
  bool _openingFitDeferred = false;
  RoutePath? _routePath;
  RoutePoint? _busPoint;
  ({int index, bool withBus})? _pendingFocus;
  int? _selectedIndex;
  late final AnimationController _pulseController;
  late final AnimationController _busTrailController;
  double _selectedOpacity = 1;
  DateTime _lastPulseUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  bool _stationSourceWriting = false;
  bool _stationSourceDirty = false;
  bool _busTrailSourceWriting = false;
  bool _busTrailSourceDirty = false;
  DateTime _lastBusTrailUpdate = DateTime.fromMillisecondsSinceEpoch(0);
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

  /// Whether the camera is framed on the bus and the stop together, which is
  /// what the bus button asks for. A bus update reframes that view; a stop on
  /// its own stays where it is.
  bool _followsTheBus = false;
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
    )..addListener(_onPulseTick);
    _busTrailController =
        AnimationController(
            vsync: this,
            duration: const Duration(milliseconds: 3200),
          )
          ..addListener(_onBusTrailTick)
          ..addStatusListener(_onBusTrailStatus);
    _waypointsFuture = RouteWaypoints.fetch(widget.route);
    _variantWaypointsFuture = RouteWaypoints.fetchEach(widget.variants);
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
      // The camera follows the bus only while the reader is looking at the bus
      // and the stop together, and only when it is not already flying.
      //
      // Refitting unconditionally made two jumps out of one: expanding a stop
      // flies there, the arrivals land a moment later, and that rebuild flew
      // there again — a second glide over ground the camera had just crossed.
      // The bus-and-stop view is the one whose framing depends on where the bus
      // is, so that is the view a bus update reframes; a stop on its own does
      // not move because the bus did.
      final bool busChanged =
          busBecameAvailable ||
          busDisappeared ||
          busTargetChanged ||
          busMovedSignificantly;
      final bool reframe =
          busChanged &&
          _followsTheBus &&
          !_cameraMoveInProgress &&
          !_cameraMoving &&
          !_userMovedMap &&
          widget.expandedStopIndex != null;
      if (reframe) {
        unawaited(
          _focusStationCamera(widget.expandedStopIndex!, withBus: true),
        );
      } else {
        unawaited(_updateBusSource());
      }
    }
  }

  void _onPulseTick() {
    _selectedOpacity = 0.2 + _pulseController.value * 0.8;
    final DateTime now = DateTime.now();
    if (now.difference(_lastPulseUpdate) < const Duration(milliseconds: 50)) {
      return;
    }
    _lastPulseUpdate = now;
    unawaited(_updateStationSource());
  }

  void _startPulse() {
    if (!_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    }
  }

  void _onBusTrailTick() {
    if (!_layersReady) return;
    final DateTime now = DateTime.now();
    if (now.difference(_lastBusTrailUpdate) <
        const Duration(milliseconds: 40)) {
      return;
    }
    _lastBusTrailUpdate = now;
    unawaited(_updateBusTrailSource());
  }

  void _onBusTrailStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _scheduleBusTrailRestart();
    }
  }

  void _scheduleBusTrailRestart() {
    _busTrailRestartTimer?.cancel();
    unawaited(_updateBusTrailSource());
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
      if (_layersReady) unawaited(_updateUserOverlaySources());
    }
    final bool zh = settings.isChinese;
    final MapStyleChoice style = settings.mapStyle;
    final String styleKey = '${style.name}:${zh ? 'tc' : 'en'}';
    if (_styleKey == styleKey) return;
    _isChinese = zh;
    _styleKey = styleKey;
    _layersReady = false;
    _styleController?.removeListener(_refreshAttributions);
    _styleController = null;
    _mapController = null;
    _attributions = const [];
    _styleFuture = _loadStyle(zh, style);
    _mapFuture = _prepareMap(_styleFuture!);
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
    _styleController?.removeListener(_refreshAttributions);
    _styleController = null;
    _mapController = null;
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
    _userPosition = position;
    if (_layersReady) unawaited(_updateUserOverlaySources());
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
          _compassHeading = (heading % 360 + 360) % 360;
          _compassAccuracy = event.accuracy;
          final DateTime now = DateTime.now();
          if (now.difference(_lastCompassUpdate) <
              const Duration(milliseconds: 100)) {
            return;
          }
          _lastCompassUpdate = now;
          if (_showUserLocation && _layersReady) {
            unawaited(_updateUserDirectionSource());
          }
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

  /// Fits [bounds] into the map with [animation].
  ///
  /// The animation is a flight rather than an ease on purpose: maplibre 0.3
  /// fitted bounds through the native bounds update, which zooms out, travels
  /// and zooms back in, so a jump to a faraway stop read as one movement. A
  /// plain ease pans at the current zoom, which loses that when the two stops
  /// are streets apart.
  Future<void> _fitCameraTo(
    GeoBox bounds, {
    required EdgeInsets padding,
    required CameraAnimation animation,
  }) async {
    final MapController? controller = _mapController;
    if (controller == null) return;
    _cameraMoveInProgress = true;
    try {
      await controller.animateCamera(
        CameraUpdate.bounds(
          bounds,
          margin: padding,
          bearing: controller.getCamera().bearing,
        ),
        animation: animation,
      );
    } finally {
      _cameraMoveInProgress = false;
    }
  }

  /// The box that holds every one of [points].
  GeoBox _boxForPoints(List<Geographic> points) {
    double west = points.first.lon;
    double east = points.first.lon;
    double south = points.first.lat;
    double north = points.first.lat;
    for (final Geographic point in points) {
      west = math.min(west, point.lon);
      east = math.max(east, point.lon);
      south = math.min(south, point.lat);
      north = math.max(north, point.lat);
    }
    return GeoBox(west: west, south: south, east: east, north: north);
  }

  Future<void> _updateUserDirectionSource() async {
    final StyleController? style = _styleController;
    if (!_layersReady || style == null) return;
    try {
      await style.sources.updateGeoJsonData(
        _userDirectionSourceId,
        GeoJsonData.text(jsonEncode(_userDirectionGeoJson())),
      );
    } catch (error) {
      debugPrint('Unable to update user direction overlay: $error');
    }
  }

  Future<void> _locateUser() async {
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
      if (_layersReady) {
        await _updateUserOverlaySources();
        if (!mounted) return;
        await _fitUserLocation(position);
      } else {
        _pendingLocate = true;
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// Centres the camera on one stop.
  ///
  /// This is what expanding a stop does, so the map shows the stop that was
  /// opened rather than zooming out to wherever the bus is. The bus only comes
  /// into view when the reader asks for it with [focusBusAndStation].
  /// Holds the opening camera where the map started, so the flight the page
  /// makes next is the first move the reader sees.
  void deferOpeningCamera() {
    _openingFitDeferred = true;
  }

  /// Fits the whole route, for a page whose own focus never arrived.
  void fitWholeRoute() {
    if (!_openingFitDeferred) return;
    _openingFitDeferred = false;
    if (!_layersReady) return;
    final List<Geographic> points = <Geographic>[
      for (final RouteMapStation station in _validStations())
        Geographic(lon: station.stop.lng, lat: station.stop.lat),
    ];
    unawaited(_fitCamera(points));
  }

  /// The flight is the one `mapTeleportSpeed` names: either the engine's own or
  /// this page's, which keeps its speed between a minimum and a maximum.
  void focusStation(int index) {
    _openingFitDeferred = false;
    _userMovedMap = false;
    _followsTheBus = false;
    _selectedIndex = index;
    _startPulse();
    if (!_layersReady || _mapController == null) {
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
    _followsTheBus = true;
    _selectedIndex = index;
    _startPulse();
    if (!_layersReady || _mapController == null) {
      _pendingFocus = (index: index, withBus: true);
      return true;
    }
    return _focusStationCamera(index, withBus: true);
  }

  Future<void> _updateUserOverlaySources() async {
    final StyleController? style = _styleController;
    if (!_layersReady || style == null) return;
    try {
      await Future.wait(<Future<void>>[
        style.sources.updateGeoJsonData(
          _userLocationSourceId,
          GeoJsonData.text(jsonEncode(_userLocationGeoJson())),
        ),
        style.sources.updateGeoJsonData(
          _userAccuracySourceId,
          GeoJsonData.text(jsonEncode(_userAccuracyGeoJson())),
        ),
        style.sources.updateGeoJsonData(
          _userDirectionSourceId,
          GeoJsonData.text(jsonEncode(_userDirectionGeoJson())),
        ),
      ]);
    } catch (error) {
      debugPrint('Unable to update user location overlay: $error');
    }
  }

  Future<void> _fitUserLocation(geo.Position position) async {
    final List<Geographic> points = _userFitPoints(position);
    final GeoBox bounds = points.length == 1
        ? _boundsAround(position.latitude, position.longitude, 0.001)
        : _boxForPoints(points);
    await _fitCameraTo(
      bounds,
      padding: const EdgeInsets.all(32),
      // The reader's own position can be the next district or the next street,
      // so a flight the reader timed covers it like every other move; the paced
      // flight takes the page's one second for it.
      animation: teleportFlight(
        _teleportSpeed,
        _teleportCustomFlight,
        CameraAnimation.fly(duration: _userFitFlight),
      ),
    );
  }

  List<Geographic> _userFitPoints(geo.Position position) {
    final List<Geographic> points = <Geographic>[
      Geographic(lon: position.longitude, lat: position.latitude),
      ..._accuracyPoints(position),
      ..._directionPoints(position),
    ];
    return points;
  }

  List<Geographic> _accuracyPoints(geo.Position position) {
    if (!position.hasAccuracy || position.accuracy <= 0) return const [];
    return <Geographic>[
      for (int index = 0; index < 8; index++)
        _destinationPoint(
          position.latitude,
          position.longitude,
          position.accuracy,
          index * 45.0,
        ),
    ];
  }

  List<Geographic> _directionPoints(geo.Position position) {
    final double? heading = _effectiveHeading(position);
    if (heading == null) return const [];
    final double length =
        (position.hasAccuracy && position.accuracy > 0
            ? position.accuracy
            : 30.0) +
        20.0;
    final double spread = _effectiveHeadingSpread(position);
    return <Geographic>[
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

  Map<String, dynamic> _userLocationGeoJson() {
    final geo.Position? position = _userPosition;
    if (!_showUserLocation || position == null) return _emptyGeoJson();
    return <String, dynamic>{
      'type': 'FeatureCollection',
      'features': <dynamic>[
        <String, dynamic>{
          'type': 'Feature',
          'properties': <String, dynamic>{},
          'geometry': <String, dynamic>{
            'type': 'Point',
            'coordinates': <double>[position.longitude, position.latitude],
          },
        },
      ],
    };
  }

  Map<String, dynamic> _userAccuracyGeoJson() {
    final geo.Position? position = _userPosition;
    if (!_showUserLocation ||
        position == null ||
        !position.hasAccuracy ||
        position.accuracy <= 0) {
      return _emptyGeoJson();
    }
    final List<List<double>> ring = <List<double>>[];
    const int segments = 72;
    for (int index = 0; index <= segments; index++) {
      final Geographic point = _destinationPoint(
        position.latitude,
        position.longitude,
        position.accuracy,
        index * 360.0 / segments,
      );
      ring.add(<double>[point.lon, point.lat]);
    }
    return _polygonFeatureCollection(ring);
  }

  Map<String, dynamic> _userDirectionGeoJson() {
    final geo.Position? position = _userPosition;
    final double? heading = position == null
        ? null
        : _effectiveHeading(position);
    if (!_showUserLocation || position == null || heading == null) {
      return _emptyGeoJson();
    }
    final double length =
        (position.hasAccuracy && position.accuracy > 0
            ? position.accuracy
            : 30.0) +
        20.0;
    final double spread = _effectiveHeadingSpread(position);
    final Geographic left = _destinationPoint(
      position.latitude,
      position.longitude,
      length,
      heading - spread,
    );
    final Geographic right = _destinationPoint(
      position.latitude,
      position.longitude,
      length,
      heading + spread,
    );
    return _polygonFeatureCollection(<List<double>>[
      <double>[position.longitude, position.latitude],
      <double>[left.lon, left.lat],
      <double>[right.lon, right.lat],
      <double>[position.longitude, position.latitude],
    ]);
  }

  Map<String, dynamic> _polygonFeatureCollection(List<List<double>> ring) {
    return <String, dynamic>{
      'type': 'FeatureCollection',
      'features': <dynamic>[
        <String, dynamic>{
          'type': 'Feature',
          'properties': <String, dynamic>{},
          'geometry': <String, dynamic>{
            'type': 'Polygon',
            'coordinates': <dynamic>[ring],
          },
        },
      ],
    };
  }

  Map<String, dynamic> _emptyGeoJson() {
    return <String, dynamic>{
      'type': 'FeatureCollection',
      'features': <dynamic>[],
    };
  }

  Geographic _destinationPoint(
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
    return Geographic(lon: lon2 * 180 / math.pi, lat: lat2 * 180 / math.pi);
  }

  /// The map's height, and the screenful a station flight is measured in.
  static const double _mapHeight = 256;

  /// Moves the camera to [index], and to the bus as well when [withBus] is set.
  ///
  /// Returns whether the camera was fitted to the bus too. A bus the route
  /// cannot place has no point to fit, and the caller then has nothing to show.
  Future<bool> _focusStationCamera(int index, {required bool withBus}) async {
    final MapController? controller = _mapController;
    final RouteMapStation? station = _stationAt(index);
    if (controller == null || station == null) return false;
    await _updateStationSource();
    await _updateBusSource();
    if (!mounted || !identical(_mapController, controller)) return false;
    final RoutePoint? bus = _busPoint;
    final CameraPosition camera = controller.getCamera();
    final GeoBox target = withBus && bus != null
        ? _focusBounds(station, bus)
        : _boundsAround(station.stop.lat, station.stop.lng, _stationFocusSpan);
    final double ground = _distanceKm(camera.center, _boxCentre(target));
    await _fitCameraTo(
      target,
      padding: const EdgeInsets.all(32),
      // A flight the reader timed is left bare save for its duration: the
      // engine works the arc out from the move and lands at once, which is why
      // it is also the flight that never crawls across the territory the way
      // the engine's own distance-based pace did.
      //
      // Ours is the same journey with a floor and a ceiling on its speed, and an
      // apex named even when the zoom does not change, which is what keeps two
      // neighbouring stops from crawling and gives a flat hop something to read.
      // Flying out to a held wide view and in from it was tried and reverted: the
      // wide view asks for the tiles of the whole route at once and paints them
      // in patches while the camera waits there, which flickers far worse than
      // crossing the same zooms in one move.
      animation: teleportFlight(
        _teleportSpeed,
        _teleportCustomFlight,
        CameraAnimation.fly(
          duration: _stationFlightDuration(camera, target, ground),
          peakZoom: stationFlightPeakZoom(
            camera.zoom,
            _fitZoom(target),
            ground,
          ),
        ),
      ),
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
    unawaited(_updateBusTrailSource());
  }

  GeoBox _focusBounds(RouteMapStation station, RoutePoint? bus) {
    if (bus == null) {
      return _boundsAround(
        station.stop.lat,
        station.stop.lng,
        _stationFocusSpan,
      );
    }

    final List<Geographic> focusPoints = <Geographic>[
      Geographic(lon: station.stop.lng, lat: station.stop.lat),
      Geographic(lon: bus.lng, lat: bus.lat),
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
          focusPoints.add(Geographic(lon: point.lng, lat: point.lat));
        }
      }
    }

    final GeoBox bounds = _boxForPoints(focusPoints);
    final double minimumSpan = _stationFocusSpan * 2;
    double west = bounds.west;
    double east = bounds.east;
    double south = bounds.south;
    double north = bounds.north;

    if (east - west < minimumSpan) {
      final double center = (east + west) / 2;
      west = center - minimumSpan / 2;
      east = center + minimumSpan / 2;
    }
    if (north - south < minimumSpan) {
      final double center = (north + south) / 2;
      south = center - minimumSpan / 2;
      north = center + minimumSpan / 2;
    }
    return GeoBox(west: west, south: south, east: east, north: north);
  }

  RouteMapStation? _stationAt(int index) {
    for (final RouteMapStation station in widget.stations) {
      if (station.index == index) return station;
    }
    return null;
  }

  void _onCameraMove(MapEventCameraMove event) {
    // A gesture is the reader moving the map; anything else is the page fitting
    // it, which must not stop a later fit.
    if (event.reason == CameraChangeReason.gesture && !_cameraMoveInProgress) {
      _userMovedMap = true;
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
  }

  void _setCameraMoving(bool moving) {
    if (_cameraMoving == moving) return;
    _cameraMoving = moving;
    if (!_layersReady) return;
    if (moving) {
      // Stop the animations as well: their ticks would only rewrite the empty
      // trail forty times a second, and the pulsing stop twenty, while the
      // camera moves. Each of those writes rebuilds the style under a camera
      // that is already asking for new tiles, and the frames that lose every
      // tile — the ground flashing — come from exactly that.
      _busTrailController.stop();
      _pulseController.stop();
      unawaited(_updateBusTrailSource());
      return;
    }
    if (_selectedIndex != null) {
      _startPulse();
      unawaited(_updateStationSource());
    }
    _syncBusTrailAnimation();
    unawaited(_updateBusTrailSource());
  }

  void _onMapClick(Offset tap) {
    final MapController? controller = _mapController;
    if (controller == null || !_layersReady) return;
    final List<RouteMapStation> stations = _validStations();
    if (stations.isEmpty) return;

    final List<Offset> screenPoints;
    try {
      screenPoints = controller.toScreenLocations([
        for (final RouteMapStation station in stations)
          Geographic(lon: station.stop.lng, lat: station.stop.lat),
      ]);
    } catch (_) {
      return;
    }
    if (screenPoints.length != stations.length) return;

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

    _selectedIndex = stations[nearestIndex].index;
    unawaited(_updateStationSource());
    widget.onStationTap(stations[nearestIndex].index);
  }

  /// Reads the attributions the style reports.
  ///
  /// A source's attribution can arrive after the style loads, when its TileJSON
  /// does, so the map listens rather than reading once.
  void _refreshAttributions() {
    final StyleController? style = _styleController;
    if (!mounted || style == null) return;
    final List<String> next = style.attributions;
    if (listEquals(next, _attributions)) return;
    setState(() => _attributions = next);
  }

  Future<String> _prepareMap(Future<String> styleFuture) async {
    final String style = await styleFuture;
    await _waypointsFuture;
    await _minimumLoadingTime;
    return style;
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

  Future<void> _onStyleLoaded(StyleController style) async {
    if (!mounted) return;
    if (!identical(_styleController, style)) {
      _styleController?.removeListener(_refreshAttributions);
      style.addListener(_refreshAttributions);
    }
    _styleController = style;
    _attributions = style.attributions;
    _layersReady = false;
    if (mounted) setState(() {});
    final List<RouteMapStation> stations = _validStations();
    final List<Geographic> points = [
      for (final RouteMapStation station in stations)
        Geographic(lon: station.stop.lng, lat: station.stop.lat),
    ];
    if (points.isEmpty) return;

    await _buildLayers(style, points);
    if (!mounted || !identical(_styleController, style)) return;
    _layersReady = true;
    await _updateBusSource();

    if (_pendingLocate && _showUserLocation && _userPosition != null) {
      _pendingLocate = false;
      await _updateUserOverlaySources();
      if (!mounted) return;
      await _fitUserLocation(_userPosition!);
      return;
    }

    final ({int index, bool withBus})? pending = _pendingFocus;
    if (pending != null) {
      _pendingFocus = null;
      await _focusStationCamera(pending.index, withBus: pending.withBus);
    } else if (_openingFitDeferred) {
      // The page's own focus is still on its way; the camera stays where the
      // map opened until it lands.
      if (_selectedIndex != null) {
        await _updateStationSource();
      }
    } else {
      await _fitCamera(points);
      if (_selectedIndex != null) {
        await _updateStationSource();
      }
    }
  }

  Future<void> _buildLayers(
    StyleController style,
    List<Geographic> points,
  ) async {
    final ColorScheme scheme =
        AppColorSchemes.lightOf(context) ?? Theme.of(context).colorScheme;
    final String routeColor = _hex(scheme.primary);
    // Read before the first await so the build never touches context later.
    final String trailHaloColor = _hex(scheme.surface);

    await _removeLayers(style);

    final Map<String, dynamic>? waypoints = await _waypointsFuture;
    final List<Map<String, dynamic>> variants =
        await _variantWaypointsFuture ?? const <Map<String, dynamic>>[];
    if (!mounted || !identical(_styleController, style)) return;
    _routePath = waypoints == null ? null : RoutePath.fromGeoJson(waypoints);
    final Map<String, dynamic> fallback = _fallbackRouteGeoJson(points);
    // A merged line is the roads its trips name, and only those: a trip with no
    // waypoint file is not drawn at all rather than as the straight line between
    // its stops, which is not the road it takes. The stop-to-stop line stands in
    // only where no trip of the line names a road at all — 7S to the cemetery
    // has none between them.
    Map<String, dynamic> routeData =
        (variants.isEmpty ? null : _withVariants(waypoints, variants)) ??
        (waypoints ?? fallback);
    try {
      await style.sources.add(
        GeoJsonSource.data(
          id: _routeSourceId,
          data: GeoJsonData.text(jsonEncode(routeData)),
        ),
      );
    } catch (error) {
      debugPrint('Unable to add route source: $error');
      routeData = fallback;
      try {
        await style.sources.add(
          GeoJsonSource.data(
            id: _routeSourceId,
            data: GeoJsonData.text(jsonEncode(routeData)),
          ),
        );
      } catch (error) {
        debugPrint('Unable to add fallback route source: $error');
        return;
      }
    }

    await style.layers.add(
      StyleLayer.fromJson(<String, Object?>{
        'id': _routeLayerId,
        'type': 'line',
        'source': _routeSourceId,
        // line-join is a layout property: maplibre 0.4 passed the paint block
        // through unvalidated, mln-rs refuses the layer when it sits there.
        'layout': <String, Object?>{'line-join': 'round'},
        'paint': <String, Object?>{
          'line-color': routeColor,
          'line-width': 4.0,
          'line-opacity': 0.9,
        },
      }),
    );

    try {
      await style.removeImage(_arrowImageName);
    } catch (_) {
      // First style load has no arrow image yet.
    }
    try {
      await style.addImageFromAssets(
        id: _arrowImageName,
        asset: 'assets/images/route_arrow.png',
      );
      await style.layers.add(
        StyleLayer.fromJson(<String, Object?>{
          'id': _routeArrowLayerId,
          'type': 'symbol',
          'source': _routeSourceId,
          'layout': <String, Object?>{
            'symbol-placement': 'line',
            'symbol-spacing': 50.0,
            'icon-image': _arrowImageName,
            'icon-size': 0.3,
            'icon-rotate': 90.0,
            'icon-allow-overlap': true,
            'icon-ignore-placement': true,
            'icon-rotation-alignment': 'map',
          },
        }),
      );
    } catch (error) {
      debugPrint('Unable to draw route direction arrows: $error');
    }

    await style.sources.add(
      GeoJsonSource.data(
        id: _busTrailSourceId,
        data: GeoJsonData.text(jsonEncode(_busTrailGeoJson())),
      ),
    );
    // The trail runs along the route line, so a halo underneath separates it
    // from both the route line and the map. Without it the animated tail is
    // only visible where its colour happens to differ from the line.
    await style.layers.add(
      StyleLayer.fromJson(<String, Object?>{
        'id': _busTrailHaloLayerId,
        'type': 'line',
        'source': _busTrailSourceId,
        'layout': <String, Object?>{'line-cap': 'butt', 'line-join': 'round'},
        'paint': <String, Object?>{
          'line-color': trailHaloColor,
          'line-width': 10.0,
          'line-opacity': <Object>['get', 'opacity'],
        },
      }),
    );
    await style.layers.add(
      StyleLayer.fromJson(<String, Object?>{
        'id': _busTrailLayerId,
        'type': 'line',
        'source': _busTrailSourceId,
        'layout': <String, Object?>{'line-cap': 'butt', 'line-join': 'round'},
        'paint': <String, Object?>{
          'line-color': <Object>[
            'match',
            <Object>['get', 'brand'],
            'kmb',
            _hex(busBrandColors[BusBrand.kmb]!),
            'citybus',
            _hex(busBrandColors[BusBrand.citybus]!),
            'cityflyer',
            _hex(busBrandColors[BusBrand.cityflyer]!),
            'lwb',
            _hex(busBrandColors[BusBrand.lwb]!),
            _hex(busBrandColors[BusBrand.kmb]!),
          ],
          // Slightly wider than the route line, and the route line itself is
          // drawn underneath in the same colour, so the moving tail reads as
          // part of the route rather than as a second route.
          'line-width': 6.0,
          'line-opacity': <Object>['get', 'opacity'],
        },
      }),
    );
    await style.sources.add(
      GeoJsonSource.data(
        id: _userAccuracySourceId,
        data: GeoJsonData.text(jsonEncode(_userAccuracyGeoJson())),
      ),
    );
    await style.layers.add(
      StyleLayer.fromJson(<String, Object?>{
        'id': _userAccuracyLayerId,
        'type': 'fill',
        'source': _userAccuracySourceId,
        'paint': <String, Object?>{
          'fill-color': _userColor,
          'fill-opacity': 0.16,
          'fill-outline-color': _userColor,
        },
      }),
    );

    await style.sources.add(
      GeoJsonSource.data(
        id: _userDirectionSourceId,
        data: GeoJsonData.text(jsonEncode(_userDirectionGeoJson())),
      ),
    );
    await style.layers.add(
      StyleLayer.fromJson(<String, Object?>{
        'id': _userDirectionLayerId,
        'type': 'fill',
        'source': _userDirectionSourceId,
        'paint': <String, Object?>{
          'fill-color': _userColor,
          'fill-opacity': 0.22,
        },
      }),
    );

    await style.sources.add(
      GeoJsonSource.data(
        id: _userLocationSourceId,
        data: GeoJsonData.text(jsonEncode(_userLocationGeoJson())),
      ),
    );
    await style.layers.add(
      StyleLayer.fromJson(<String, Object?>{
        'id': _userLocationLayerId,
        'type': 'circle',
        'source': _userLocationSourceId,
        'paint': <String, Object?>{
          'circle-radius': 7.0,
          'circle-color': _userColor,
          'circle-stroke-width': 2.5,
          'circle-stroke-color': '#FFFFFF',
        },
      }),
    );

    await style.sources.add(
      GeoJsonSource.data(
        id: _stationSourceId,
        data: GeoJsonData.text(jsonEncode(_stationGeoJson())),
      ),
    );
    await style.layers.add(
      StyleLayer.fromJson(<String, Object?>{
        'id': _stationLayerId,
        'type': 'circle',
        'source': _stationSourceId,
        'paint': <String, Object?>{
          'circle-radius': 6.0,
          'circle-color': routeColor,
          'circle-stroke-width': 1.5,
          'circle-stroke-color': '#FFFFFF',
          'circle-opacity': <Object>['get', 'opacity'],
        },
      }),
    );

    await style.sources.add(
      GeoJsonSource.data(
        id: _busSourceId,
        data: GeoJsonData.text(jsonEncode(_busGeoJson())),
      ),
    );
    await style.layers.add(
      StyleLayer.fromJson(<String, Object?>{
        'id': _busLayerId,
        'type': 'circle',
        'source': _busSourceId,
        'paint': <String, Object?>{
          'circle-radius': 9.0,
          'circle-color': <Object>[
            'match',
            <Object>['get', 'brand'],
            'kmb',
            _hex(busBrandColors[BusBrand.kmb]!),
            'citybus',
            _hex(busBrandColors[BusBrand.citybus]!),
            'cityflyer',
            _hex(busBrandColors[BusBrand.cityflyer]!),
            'lwb',
            _hex(busBrandColors[BusBrand.lwb]!),
            _hex(busBrandColors[BusBrand.kmb]!),
          ],
          // The outline keeps the dot apart from the route line and the map.
          'circle-stroke-width': 3.0,
          'circle-stroke-color': <Object>[
            'match',
            <Object>['get', 'brand'],
            'citybus',
            _hex(busDotDarkOutline),
            _hex(busDotLightOutline),
          ],
        },
      }),
    );
  }

  Future<void> _updateBusSource() async {
    final StyleController? style = _styleController;
    if (!_layersReady || style == null) return;
    final bool hadMarker = _busPoint != null;
    _busPoint = _busPathPosition()?.point;
    if ((_busPoint != null) != hadMarker) {
      widget.onBusMarkerChanged?.call(_busPoint != null);
    }
    try {
      await style.sources.updateGeoJsonData(
        _busSourceId,
        GeoJsonData.text(jsonEncode(_busGeoJson())),
      );
    } catch (error) {
      debugPrint('Unable to update next bus marker: $error');
    }
    _syncBusTrailAnimation();
    await _updateBusTrailSource();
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
    final MapController? controller = _mapController;
    if (controller == null) return null;
    const int sampleCount = 48;
    final double span = range.end - range.start;
    final List<Geographic> points = <Geographic>[
      for (int index = 0; index <= sampleCount; index++)
        _geographicAt(range.path, range.start + span * index / sampleCount),
    ];
    final List<Offset> screenPoints;
    try {
      screenPoints = controller.toScreenLocations(points);
    } catch (_) {
      return null;
    }
    if (screenPoints.length != points.length) return null;
    double pixels = 0;
    for (int index = 1; index < screenPoints.length; index++) {
      pixels += (screenPoints[index] - screenPoints[index - 1]).distance;
    }
    if (pixels <= 0) return null;
    return (pixels / _busTrailScreenPixelsPerSecond * 1000).round().clamp(
      500,
      60000,
    );
  }

  Geographic _geographicAt(RoutePath path, double distance) {
    final RoutePoint point = path.pointAtDistance(distance);
    return Geographic(lon: point.lng, lat: point.lat);
  }

  Future<void> _updateBusTrailSource() async {
    final StyleController? style = _styleController;
    if (!_layersReady || style == null) return;
    if (_busTrailSourceWriting) {
      _busTrailSourceDirty = true;
      return;
    }
    _busTrailSourceWriting = true;
    try {
      do {
        _busTrailSourceDirty = false;
        await style.sources.updateGeoJsonData(
          _busTrailSourceId,
          GeoJsonData.text(jsonEncode(_busTrailGeoJson())),
        );
      } while (_busTrailSourceDirty &&
          mounted &&
          identical(_styleController, style));
    } catch (error) {
      debugPrint('Unable to update next bus trail: $error');
    } finally {
      _busTrailSourceWriting = false;
    }
  }

  Map<String, dynamic> _busTrailGeoJson() {
    if (_cameraMoving) return _emptyGeoJson();
    final ({RoutePath path, double start, double end, BusEta bus})? range =
        _busTrailRange();
    if (range == null) return _emptyGeoJson();

    const int segmentCount = 320;
    final double span = range.end - range.start;
    final double trailLength = span * _busTrailFraction;
    final double headDistance =
        range.start +
        span * (1 + _busTrailFraction) * _busTrailController.value;
    final List<dynamic> features = <dynamic>[];
    for (int index = 0; index < segmentCount; index++) {
      final double t0 = index / segmentCount;
      final double t1 = (index + 1) / segmentCount;
      final double midpoint = (t0 + t1) / 2;
      final double midpointDistance = range.start + span * midpoint;
      final double age = headDistance - midpointDistance;
      if (age < 0 || age > trailLength) continue;

      final double opacity =
          0.96 * math.pow(1 - age / trailLength, 1.35).toDouble();
      if (opacity <= 0.02) continue;
      final RoutePoint start = range.path.pointAtDistance(
        range.start + span * t0,
      );
      final RoutePoint end = range.path.pointAtDistance(
        range.start + span * t1,
      );
      features.add(<String, dynamic>{
        'type': 'Feature',
        'properties': <String, dynamic>{
          'company': range.bus.company.name,
          'brand': widget.route.brandOf(range.bus.company).name,
          'opacity': opacity,
        },
        'geometry': <String, dynamic>{
          'type': 'LineString',
          'coordinates': <dynamic>[
            <double>[start.lng, start.lat],
            <double>[end.lng, end.lat],
          ],
        },
      });
    }
    return <String, dynamic>{'type': 'FeatureCollection', 'features': features};
  }

  Map<String, dynamic> _busGeoJson() {
    final RoutePoint? point = _busPoint;
    final BusEta? bus = widget.nextBus;
    if (point == null || bus == null) return _emptyGeoJson();
    return <String, dynamic>{
      'type': 'FeatureCollection',
      'features': <dynamic>[
        <String, dynamic>{
          'type': 'Feature',
          'properties': <String, dynamic>{
            'company': bus.company.name,
            'brand': widget.route.brandOf(bus.company).name,
          },
          'geometry': <String, dynamic>{
            'type': 'Point',
            'coordinates': <double>[point.lng, point.lat],
          },
        },
      ],
    };
  }

  Future<void> _removeLayers(StyleController style) async {
    for (final String layerId in <String>[
      _userLocationLayerId,
      _userDirectionLayerId,
      _userAccuracyLayerId,
      _routeArrowLayerId,
      _routeLayerId,
      _stationLayerId,
      _busLayerId,
      _busTrailLayerId,
      _busTrailHaloLayerId,
    ]) {
      try {
        await style.layers.remove(layerId);
      } catch (_) {
        // Layer does not exist on a fresh style.
      }
    }
    for (final String sourceId in <String>[
      _userLocationSourceId,
      _userDirectionSourceId,
      _userAccuracySourceId,
      _routeSourceId,
      _stationSourceId,
      _busSourceId,
      _busTrailSourceId,
    ]) {
      try {
        await style.sources.remove(sourceId);
      } catch (_) {
        // Source does not exist on a fresh style.
      }
    }
  }

  Future<void> _updateStationSource() async {
    final StyleController? style = _styleController;
    if (!_layersReady || style == null) return;
    if (_stationSourceWriting) {
      _stationSourceDirty = true;
      return;
    }
    _stationSourceWriting = true;
    try {
      do {
        _stationSourceDirty = false;
        await style.sources.updateGeoJsonData(
          _stationSourceId,
          GeoJsonData.text(jsonEncode(_stationGeoJson())),
        );
      } while (_stationSourceDirty &&
          mounted &&
          identical(_styleController, style));
    } catch (error) {
      debugPrint('Unable to update station highlighting: $error');
    } finally {
      _stationSourceWriting = false;
    }
  }

  Map<String, dynamic> _stationGeoJson() {
    return <String, dynamic>{
      'type': 'FeatureCollection',
      'features': <dynamic>[
        for (final RouteMapStation station in _validStations())
          <String, dynamic>{
            'type': 'Feature',
            'properties': <String, dynamic>{
              'index': station.index,
              'selected': station.index == _selectedIndex ? 1 : 0,
              'opacity': station.index == _selectedIndex
                  ? _selectedOpacity
                  : 1.0,
            },
            'geometry': <String, dynamic>{
              'type': 'Point',
              'coordinates': <double>[station.stop.lng, station.stop.lat],
            },
          },
      ],
    };
  }

  /// The alignment of [route] and of each of [variants] as one
  /// FeatureCollection, or null when none of them names a road.
  ///
  /// They are all roads of the one number, so they belong in the one source the
  /// route line is drawn from: 1 towards 大澳 calls at 梅窩熟食市場 on the plain
  /// trip and runs straight past it on five others, and both are the line's.
  Map<String, dynamic>? _withVariants(
    Map<String, dynamic>? route,
    List<Map<String, dynamic>> variants,
  ) {
    final List<dynamic> features = <dynamic>[
      ...?(route?['features'] as List<dynamic>?),
    ];
    for (final Map<String, dynamic> document in variants) {
      final List<dynamic>? own = document['features'] as List<dynamic>?;
      if (own == null) continue;
      features.addAll(own);
    }
    if (features.isEmpty) return null;
    return <String, dynamic>{'type': 'FeatureCollection', 'features': features};
  }

  Map<String, dynamic> _fallbackRouteGeoJson(List<Geographic> points) {
    if (points.length < 2) {
      return <String, dynamic>{
        'type': 'FeatureCollection',
        'features': <dynamic>[],
      };
    }
    return <String, dynamic>{
      'type': 'FeatureCollection',
      'features': <dynamic>[
        <String, dynamic>{
          'type': 'Feature',
          'properties': <String, dynamic>{},
          'geometry': <String, dynamic>{
            'type': 'LineString',
            'coordinates': <List<double>>[
              for (final Geographic point in points)
                <double>[point.lon, point.lat],
            ],
          },
        },
      ],
    };
  }

  Future<void> _fitCamera(List<Geographic> points) async {
    if (points.isEmpty) return;
    await _fitCameraTo(
      _boundsForPoints(points),
      padding: const EdgeInsets.all(44),
      animation: teleportFlight(
        _teleportSpeed,
        _teleportCustomFlight,
        CameraAnimation.fly(duration: _routeFitFlight),
      ),
    );
  }

  GeoBox _boundsForPoints(List<Geographic> points) {
    if (points.length == 1) {
      return _boundsAround(points.first.lat, points.first.lon, 0.004);
    }
    final GeoBox bounds = _boxForPoints(points);
    if (bounds.west == bounds.east || bounds.south == bounds.north) {
      return _boundsAround(
        (bounds.south + bounds.north) / 2,
        (bounds.west + bounds.east) / 2,
        0.004,
      );
    }
    return bounds;
  }

  GeoBox _boundsAround(double lat, double lng, double delta) {
    return GeoBox(
      west: lng - delta,
      south: lat - delta,
      east: lng + delta,
      north: lat + delta,
    );
  }

  List<RouteMapStation> _validStations() {
    return [
      for (final RouteMapStation station in widget.stations)
        if (_validCoordinate(station.stop.lat, station.stop.lng)) station,
    ];
  }

  /// One fill of the permanent base, drawn from the basemap's own tiles.
  static Map<String, dynamic> _baseFill(
    String id,
    String sourceLayer,
    String color, {
    double? minZoom,
  }) {
    return <String, dynamic>{
      'id': id,
      'type': 'fill',
      'source': _baseSourceId,
      'source-layer': sourceLayer,
      'minzoom': ?minZoom,
      'paint': <String, dynamic>{'fill-color': color},
    };
  }

  /// One road of the permanent base, drawn from the basemap's own tiles.
  static Map<String, dynamic> _baseLine(String id, String sourceLayer) {
    return <String, dynamic>{
      'id': id,
      'type': 'line',
      'source': _baseSourceId,
      'source-layer': sourceLayer,
      'layout': <String, dynamic>{'line-join': 'round', 'line-cap': 'round'},
      'paint': <String, dynamic>{
        'line-color': _baseRoadColor,
        // A line keeps its width as the camera zooms, so the same road stays a
        // road line at every zoom instead of widening into a band of colour.
        'line-width': <Object>[
          'interpolate',
          <Object>['linear'],
          <Object>['zoom'],
          10,
          1.0,
          17,
          6.0,
        ],
      },
    };
  }

  Future<String> _loadStyle(bool zh, MapStyleChoice choice) async {
    final String lang = zh ? 'tc' : 'en';
    final String cacheKey = '${choice.name}:$lang';
    final String? cached = _styleCache[cacheKey];
    if (cached != null) return cached;

    if (choice == MapStyleChoice.esriSatellite) {
      final String style = _esriSatelliteStyle();
      _styleCache[cacheKey] = style;
      return style;
    }

    if (choice == MapStyleChoice.liberty2D ||
        choice == MapStyleChoice.liberty3D) {
      final http.Response response = await http
          .get(Uri.parse(_libertyStyleUrl))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw Exception('Unable to load map style');
      }
      final String served = utf8.decode(response.bodyBytes);
      final String style = choice == MapStyleChoice.liberty2D
          ? _withoutExtrudedBuildings(served)
          : served;
      _styleCache[cacheKey] = style;
      return style;
    }

    final Uri baseUri = Uri.parse(_baseStyleUrl);
    final Uri labelUri = Uri.parse(
      '$_labelStyleBase/$lang/WGS84/resources/styles/root.json',
    );
    final List<http.Response> responses = await Future.wait([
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

    baseSource
      ..remove('url')
      ..['tiles'] = <String>[_basemapTiles]
      ..['maxzoom'] = 15
      ..['attribution'] = zh
          ? "<a href='https://api.portal.hkmapservice.gov.hk/disclaimer'>&copy; 地圖由地政總署提供</a>"
          : "<a href='https://api.portal.hkmapservice.gov.hk/disclaimer'>&copy; Map provided by Lands Department</a>";
    labelSource
      ..remove('url')
      ..['tiles'] = <String>[
        '$_labelTilesBase/$lang/WGS84/tile/{z}/{y}/{x}.pbf',
      ]
      ..['maxzoom'] = 15
      ..['attribution'] = zh
          ? '&copy; 地圖標籤由 GeoData Hong Kong 提供'
          : '&copy; Map labels by GeoData Hong Kong';

    final List<dynamic> baseLayers = base['layers'] is List
        ? base['layers'] as List<dynamic>
        : const [];
    final List<dynamic> labelLayers = label['layers'] is List
        ? label['layers'] as List<dynamic>
        : const [];
    final List<Map<String, dynamic>> groundLayers = [];
    for (final dynamic value in baseLayers) {
      if (value is! Map) continue;
      final Map<String, dynamic> layer = _map(value);
      // The mainland mask is dropped rather than painted, which it used to be:
      // it covered the mainland in the background colour, and a frame holding
      // nothing but a coarse mask tile was a flat cream rectangle — the map
      // appearing to vanish while tiles load. The mainland now draws its own
      // cartography, which is what a half-loaded frame should look like.
      if (layer['source-layer'] == 'mainland_mask') continue;
      groundLayers.add(layer);
    }

    // The permanent base, under everything the basemap draws: the basemap's
    // own ground at every family it has, painted in the order it paints them.
    final List<String> baseNames =
        <String>{
          for (final Map<String, dynamic> layer in groundLayers)
            if (layer['source-layer'] case final String name)
              if (_isBaseLayer(name)) name,
        }.toList()..sort((String first, String second) {
          final int rank = _baseRank(first).compareTo(_baseRank(second));
          return rank != 0 ? rank : first.compareTo(second);
        });

    final List<Map<String, dynamic>> layers = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'background',
        'type': 'background',
        'paint': <String, dynamic>{'background-color': _mapBackgroundColor},
      },
      for (final String name in baseNames)
        if (_baseRank(name) == 5)
          if (_isBaseRoad(name))
            _baseLine('base/road/$name', name)
          else
            const <String, dynamic>{}
        else
          _baseFill(
            'base/ground/$name',
            name,
            switch (_baseRank(name)) {
              0 || 3 => _baseWaterColor,
              1 => _baseLandColor,
              2 => _baseHillColor,
              _ => _baseBlockColor,
            },
            // Blocks are noise at the zooms that show a whole district, and the
            // basemap's own coarser cartography is what a frame needs there.
            minZoom: _baseRank(name) == 4 ? 12 : null,
          ),
    ]..removeWhere((Map<String, dynamic> layer) => layer.isEmpty);
    layers.addAll(groundLayers);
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
      _baseSourceId: <String, dynamic>{
        'type': 'vector',
        'tiles': <String>[_basemapTiles],
        'minzoom': _baseMinZoom,
        'maxzoom': _baseMaxZoom,
      },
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
    _styleCache[cacheKey] = style;
    return style;
  }

  void _retryStyle() {
    final bool zh = _isChinese ?? true;
    final MapStyleChoice choice = context.read<AppSettings>().mapStyle;
    _styleCache.remove('${choice.name}:${zh ? 'tc' : 'en'}');
    final Future<String> styleFuture = _loadStyle(zh, choice);
    setState(() {
      _styleFuture = styleFuture;
      _mapFuture = _prepareMap(styleFuture);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppSettings settings = context.watch<AppSettings>();
    final bool dimMap =
        theme.brightness == Brightness.dark && settings.dimMapInDarkMode;
    final Future<String>? styleFuture = _mapFuture;
    return SizedBox(
      height: _mapHeight,
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(24),
          bottom: Radius.circular(8),
        ),
        child: FutureBuilder<String>(
          future: styleFuture,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return ColoredBox(
                color: theme.colorScheme.surfaceContainerHigh,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.map_outlined,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        context.read<AppSettings>().text(
                          '無法載入地圖',
                          'Unable to load map',
                        ),
                      ),
                      M3EButton.text(
                        onPressed: _retryStyle,
                        child: Text(
                          context.read<AppSettings>().text('重試', 'Retry'),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }
            final String? style = snapshot.data;
            if (style == null || !_stationsReady) {
              return ColoredBox(
                color: theme.colorScheme.surfaceContainerHigh,
                child: const Center(child: M3ELoadingIndicator()),
              );
            }
            return Stack(
              children: [
                MapLibreMap(
                  key: ValueKey<String>(
                    'route-map-${_isChinese == true}-${settings.mapStyle.name}',
                  ),
                  options: MapOptions(
                    style: MapStyle.json(style),
                    initCamera: CameraUpdate.position(
                      center: _initialCenter(),
                      zoom: 11,
                    ),
                    minZoom: 8,
                    maxZoom: 17,
                    // The compass shows the bearing, so rotation stays; the map
                    // is never tilted.
                    movements: const MapMovements(pitch: false),
                  ),
                  onMapCreated: (MapController controller) {
                    _mapController = controller;
                  },
                  onStyleLoaded: (StyleController style) {
                    unawaited(_onStyleLoaded(style));
                  },
                  onClick: (MapEventClick event) =>
                      _onMapClick(event.screenPoint),
                  // A pan, a zoom or a fit moves the camera under a trail laid
                  // out for the old one, so the band is dropped until the
                  // camera settles. The dot stays: a point does not need the
                  // camera to stay still.
                  onCameraMoveStart: (MapEventCameraMoveStart event) =>
                      _cameraMoved(),
                  onCameraMove: _onCameraMove,
                  onCameraMoveEnd: (MapEventCameraMoveEnd event) =>
                      _cameraSettled(),
                  onIdle: (MapEventIdle event) => _cameraSettled(),
                  children: [
                    MapCompass(
                      hideIfRotatedNorth: true,
                      alignment: Alignment.topLeft,
                      padding: const EdgeInsets.all(12),
                      radius: 18,
                      rotationOffset: 0,
                      child: Tooltip(
                        message: settings.text('重置地圖方向', 'Reset north'),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surface.withValues(
                              alpha: 0.92,
                            ),
                            shape: BoxShape.circle,
                          ),
                          child: SizedBox.square(
                            dimension: 36,
                            child: Icon(
                              Icons.navigation,
                              size: 20,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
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
                if (settings.mapStyle == MapStyleChoice.landsDepartment)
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

  Geographic _initialCenter() {
    final List<RouteMapStation> valid = _validStations();
    if (valid.isEmpty) {
      return const Geographic(lon: 114.1694, lat: 22.3193);
    }
    double lat = 0;
    double lng = 0;
    for (final RouteMapStation station in valid) {
      lat += station.stop.lat;
      lng += station.stop.lng;
    }
    return Geographic(lon: lng / valid.length, lat: lat / valid.length);
  }

  bool _validCoordinate(double lat, double lng) {
    return lat.abs() <= 90 && lng.abs() <= 180 && !(lat == 0 && lng == 0);
  }

  String _hex(Color color) {
    final int value = color.toARGB32() & 0xFFFFFF;
    return '#${value.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  Map<String, dynamic> _map(dynamic value) {
    if (value is! Map) return <String, dynamic>{};
    return value.map(
      (dynamic key, dynamic value) => MapEntry(key.toString(), value),
    );
  }
}
