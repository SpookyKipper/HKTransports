import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/data/route_path.dart';

void main() {
  test('builds a path from GeoJSON and interpolates distances', () {
    final RoutePath? path = RoutePath.fromGeoJson(<String, dynamic>{
      'type': 'FeatureCollection',
      'features': <dynamic>[
        <String, dynamic>{
          'type': 'Feature',
          'properties': <String, dynamic>{},
          'geometry': <String, dynamic>{
            'type': 'LineString',
            'coordinates': <dynamic>[
              <double>[114.0, 22.0],
              <double>[114.001, 22.0],
              <double>[114.001, 22.001],
            ],
          },
        },
      ],
    });

    expect(path, isNotNull);
    expect(path!.length, closeTo(213.0, 3.0));
    final RoutePoint afterCorner = path.pointAtDistance(150);
    expect(afterCorner.lat, closeTo(22.00043, 0.0002));
    expect(afterCorner.lng, closeTo(114.001, 0.0002));
  });

  test('flattens joined MultiLineString parts without duplicating points', () {
    final RoutePath? path = RoutePath.fromGeoJson(<String, dynamic>{
      'type': 'FeatureCollection',
      'features': <dynamic>[
        <String, dynamic>{
          'type': 'Feature',
          'geometry': <String, dynamic>{
            'type': 'MultiLineString',
            'coordinates': <dynamic>[
              <dynamic>[
                <double>[114.0, 22.0],
                <double>[114.001, 22.0],
              ],
              <dynamic>[
                <double>[114.001, 22.0],
                <double>[114.002, 22.0],
              ],
            ],
          },
        },
      ],
    });

    expect(path, isNotNull);
    expect(path!.points, hasLength(3));
    expect(path.length, closeTo(205.0, 3.0));
  });

  test('projects a stop onto the route geometry', () {
    final RoutePath path = RoutePath.fromGeoJson(<String, dynamic>{
      'type': 'LineString',
      'coordinates': <dynamic>[
        <double>[114.0, 22.0],
        <double>[114.001, 22.0],
      ],
    })!;

    final RouteProjection? projection = path.project(
      const RoutePoint(lat: 22.0005, lng: 114.0005),
    );

    expect(projection, isNotNull);
    expect(projection!.pathDistance, closeTo(path.length / 2, 2.0));
    expect(projection.distanceFromPath, closeTo(55.0, 3.0));
  });

  test('slices through the intermediate waypoint', () {
    final RoutePath path = RoutePath.fromGeoJson(<String, dynamic>{
      'type': 'LineString',
      'coordinates': <dynamic>[
        <double>[114.0, 22.0],
        <double>[114.001, 22.0],
        <double>[114.001, 22.001],
      ],
    })!;

    final List<RoutePoint> points = path.slice(50, 150);

    expect(points.length, greaterThanOrEqualTo(3));
    expect(points.first.lng, closeTo(114.00049, 0.0002));
    expect(points.any((RoutePoint point) => point.lat > 22.0003), isTrue);
    expect(points.last.lat, closeTo(22.00043, 0.0002));
  });

  group('bus along the route', () {
    test(
      'a distance shorter than the road to the stop places it before it',
      () {
        expect(
          busAlongRouteDistance(stopDistance: 5000, distanceKm: 2.0),
          closeTo(3000, 0.5),
        );
      },
    );

    test('a distance longer than the road to the stop starts the line', () {
      // KMB 290A 特別班: 秀茂坪商場 is 811 m along the line and its row reported
      // 7.0 km, so the trip was still on its way to 上秀茂坪 from 彩明. The dot
      // belongs at the start of the route rather than nowhere.
      expect(busAlongRouteDistance(stopDistance: 811, distanceKm: 7.038), 0);
    });

    test('no distance at all places nothing', () {
      expect(busAlongRouteDistance(stopDistance: 800, distanceKm: 0), isNull);
      expect(busAlongRouteDistance(stopDistance: 800, distanceKm: -1), isNull);
      expect(
        busAlongRouteDistance(stopDistance: 800, distanceKm: double.nan),
        isNull,
      );
    });
  });

  test('returns null for unusable geometry', () {
    expect(
      RoutePath.fromGeoJson(<String, dynamic>{
        'type': 'LineString',
        'coordinates': <dynamic>[
          <double>[114.0, 22.0],
        ],
      }),
      isNull,
    );
  });
}
