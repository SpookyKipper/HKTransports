import 'dart:math' as math;

/// A latitude/longitude point in WGS84 coordinates.
class RoutePoint {
  const RoutePoint({required this.lat, required this.lng});

  final double lat;
  final double lng;
}

/// A point projected onto a route path.
class RouteProjection {
  const RouteProjection({
    required this.point,
    required this.pathDistance,
    required this.distanceFromPath,
  });

  final RoutePoint point;

  /// Distance from the start of the path, in metres.
  final double pathDistance;

  /// Perpendicular distance from the target to the path, in metres.
  final double distanceFromPath;
}

/// Where along the route a feed's distance places the bus.
///
/// [stopDistance] is the route position of the stop the bus is heading for and
/// [distanceKm] the distance the feed reports to that stop, so subtracting one
/// from the other is where the bus sits.
///
/// A distance longer than the road from the first stop puts the bus before the
/// route begins: it is still on its way to the first stop, which is where a bus
/// waiting to depart is drawn. The dot sits at the start of the line rather than
/// disappearing, because the app does know which way the bus is coming and the
/// row carries how far back it is.
///
/// Returns null when the row has no distance to place the bus with.
///
/// KMB 290A 特別班: 秀茂坪商場 is 811 m along a 21.8 km line and the row the app
/// announced reported 7.0 km, the trip still on its way to 上秀茂坪 from 彩明.
double? busAlongRouteDistance({
  required double stopDistance,
  required double distanceKm,
}) {
  if (!distanceKm.isFinite || distanceKm <= 0) return null;
  final double busDistance = stopDistance - distanceKm * 1000;
  return busDistance < 0 ? 0 : busDistance;
}

/// Ordered geometry for a route, built from the waypoint GeoJSON.
class RoutePath {
  RoutePath._(this.points, this._cumulative);

  final List<RoutePoint> points;
  final List<double> _cumulative;

  /// Total path length in metres.
  double get length => _cumulative.last;

  /// Builds an ordered path from a GeoJSON LineString, MultiLineString,
  /// Feature, or FeatureCollection.
  static RoutePath? fromGeoJson(Map<String, dynamic> geoJson) {
    final List<RoutePoint> rawPoints = <RoutePoint>[];
    _readGeoJson(geoJson, rawPoints);

    final List<RoutePoint> points = <RoutePoint>[];
    for (final RoutePoint point in rawPoints) {
      if (!_validCoordinate(point)) continue;
      if (points.isNotEmpty && _samePoint(points.last, point)) continue;
      points.add(point);
    }
    if (points.length < 2) return null;

    final List<double> cumulative = <double>[0];
    for (int index = 1; index < points.length; index++) {
      cumulative.add(
        cumulative.last + _distanceMeters(points[index - 1], points[index]),
      );
    }
    if (cumulative.last < 20) return null;
    return RoutePath._(List<RoutePoint>.unmodifiable(points), cumulative);
  }

  /// Projects [target] onto the nearest path segment.
  RouteProjection? project(RoutePoint target) {
    if (points.length < 2) return null;
    RouteProjection? best;

    for (int index = 0; index < points.length - 1; index++) {
      final RoutePoint start = points[index];
      final RoutePoint end = points[index + 1];
      final double midLat = (start.lat + end.lat) * math.pi / 360;
      final double metersPerLng = 111320 * math.cos(midLat);
      const double metersPerLat = 110540;

      final double segmentX = (end.lng - start.lng) * metersPerLng;
      final double segmentY = (end.lat - start.lat) * metersPerLat;
      final double targetX = (target.lng - start.lng) * metersPerLng;
      final double targetY = (target.lat - start.lat) * metersPerLat;
      final double segmentLengthSquared =
          segmentX * segmentX + segmentY * segmentY;
      final double t = segmentLengthSquared <= 0
          ? 0
          : ((targetX * segmentX + targetY * segmentY) / segmentLengthSquared)
                .clamp(0.0, 1.0)
                .toDouble();
      final RoutePoint projected = RoutePoint(
        lat: start.lat + (end.lat - start.lat) * t,
        lng: start.lng + (end.lng - start.lng) * t,
      );
      final double distanceFromPath = _distanceMeters(projected, target);
      if (best != null && distanceFromPath >= best.distanceFromPath) {
        continue;
      }
      best = RouteProjection(
        point: projected,
        pathDistance: _cumulative[index] + _distanceMeters(start, projected),
        distanceFromPath: distanceFromPath,
      );
    }
    return best;
  }

  /// Returns the point at [distance] metres from the start of the path.
  RoutePoint pointAtDistance(double distance) {
    if (distance <= 0) return points.first;
    if (distance >= length) return points.last;

    int low = 0;
    int high = _cumulative.length - 1;
    while (low + 1 < high) {
      final int middle = (low + high) >> 1;
      if (_cumulative[middle] <= distance) {
        low = middle;
      } else {
        high = middle;
      }
    }

    final double segmentLength = _cumulative[high] - _cumulative[low];
    if (segmentLength <= 0) return points[low];
    final double fraction = (distance - _cumulative[low]) / segmentLength;
    final RoutePoint start = points[low];
    final RoutePoint end = points[high];
    return RoutePoint(
      lat: start.lat + (end.lat - start.lat) * fraction,
      lng: start.lng + (end.lng - start.lng) * fraction,
    );
  }

  /// Returns the ordered path points between [start] and [end] metres.
  List<RoutePoint> slice(double start, double end) {
    if (!start.isFinite || !end.isFinite || end <= start) {
      return const <RoutePoint>[];
    }
    final double from = start.clamp(0.0, length).toDouble();
    final double to = end.clamp(0.0, length).toDouble();
    if (to - from < 0.5) return const <RoutePoint>[];

    final List<RoutePoint> result = <RoutePoint>[pointAtDistance(from)];
    for (int index = 1; index < points.length - 1; index++) {
      final double distance = _cumulative[index];
      if (distance > from && distance < to) {
        result.add(points[index]);
      }
    }
    result.add(pointAtDistance(to));
    return result;
  }

  static void _readGeoJson(
    Map<String, dynamic> geoJson,
    List<RoutePoint> points,
  ) {
    final String type = (geoJson['type'] ?? '').toString().toLowerCase();
    if (type == 'featurecollection') {
      final Object? features = geoJson['features'];
      if (features is! List) return;
      for (final Object? feature in features) {
        if (feature is Map) {
          _readGeoJson(
            feature.map(
              (Object? key, Object? value) => MapEntry(key.toString(), value),
            ),
            points,
          );
        }
      }
      return;
    }
    if (type == 'feature') {
      final Object? geometry = geoJson['geometry'];
      if (geometry is Map) {
        _readGeoJson(
          geometry.map(
            (Object? key, Object? value) => MapEntry(key.toString(), value),
          ),
          points,
        );
      }
      return;
    }
    if (type == 'linestring') {
      _readLine(geoJson['coordinates'], points);
      return;
    }
    if (type == 'multilinestring') {
      final Object? lines = geoJson['coordinates'];
      if (lines is! List) return;
      for (final Object? line in lines) {
        _readLine(line, points);
      }
    }
  }

  static void _readLine(Object? rawLine, List<RoutePoint> points) {
    if (rawLine is! List) return;
    for (final Object? rawPoint in rawLine) {
      if (rawPoint is! List || rawPoint.length < 2) continue;
      final double? lng = _asDouble(rawPoint[0]);
      final double? lat = _asDouble(rawPoint[1]);
      if (lng == null || lat == null) continue;
      points.add(RoutePoint(lat: lat, lng: lng));
    }
  }

  static double? _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '');
  }

  static bool _validCoordinate(RoutePoint point) {
    return point.lat.isFinite &&
        point.lng.isFinite &&
        point.lat.abs() <= 90 &&
        point.lng.abs() <= 180 &&
        !(point.lat == 0 && point.lng == 0);
  }

  static bool _samePoint(RoutePoint a, RoutePoint b) {
    return (a.lat - b.lat).abs() < 1e-9 && (a.lng - b.lng).abs() < 1e-9;
  }

  static double _distanceMeters(RoutePoint a, RoutePoint b) {
    const double earthRadius = 6371000;
    final double lat1 = a.lat * math.pi / 180;
    final double lat2 = b.lat * math.pi / 180;
    final double deltaLat = (b.lat - a.lat) * math.pi / 180;
    final double deltaLng = (b.lng - a.lng) * math.pi / 180;
    final double sinLat = math.sin(deltaLat / 2);
    final double sinLng = math.sin(deltaLng / 2);
    final double variance =
        sinLat * sinLat + math.cos(lat1) * math.cos(lat2) * sinLng * sinLng;
    return 2 * earthRadius * math.asin(math.sqrt(variance.clamp(0.0, 1.0)));
  }
}
