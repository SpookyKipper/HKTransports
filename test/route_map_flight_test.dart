import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/state/app_settings.dart';
import 'package:hktransports/bus/ui/route_map.dart';
import 'package:maplibre/maplibre.dart';

void main() {
  group('a station flight', () {
    test('pulls out when it lands on the zoom it left', () {
      // Both stops fit the map at the zoom the camera is already at, so the
      // move has no scale of its own: the dip is what makes it read as a jump.
      expect(RouteMapState.stationFlightPeakZoom(16, 16, 0.3), 16 - 0.12);
      expect(RouteMapState.stationFlightPeakZoom(16, 15.95, 0.3), 16 - 0.12);
    });

    test('leaves the apex to the engine when it changes zoom', () {
      // A flight in or out already reads as one; pulling further out first only
      // puts more tiles between the two views.
      expect(RouteMapState.stationFlightPeakZoom(16, 17.5, 0.3), isNull);
      expect(RouteMapState.stationFlightPeakZoom(16, 14.2, 0.3), isNull);
    });

    test('never pulls out past the zoom the basemap draws buildings at', () {
      // A camera already wide open stays where it is rather than crossing the
      // zooms that have no detailed tiles.
      expect(RouteMapState.stationFlightPeakZoom(13, 13, 20), 13);
    });

    test('pulls out further the more ground it crosses', () {
      final double nearby = RouteMapState.stationFlightPeakZoom(17, 17, 0.5)!;
      final double faraway = RouteMapState.stationFlightPeakZoom(17, 17, 4)!;
      expect(faraway, lessThan(nearby));
      expect(nearby, lessThan(17));
    });
  });

  group('the map teleport speed', () {
    const CameraAnimation paced = CameraAnimation.fly(
      duration: Duration(milliseconds: 1500),
      peakZoom: 15.5,
    );

    test('gives every move to the engine in fast mode', () {
      // Fast is the engine's own flight: no duration and no apex, so the pace
      // and the arc come from the move itself. The reader's own position is a
      // move like any other, which is why one rule covers all of them.
      expect(
        RouteMapState.teleportFlight(MapTeleportSpeed.fast, paced),
        const CameraAnimation.fly(),
      );
    });

    test('keeps the page pacing in balanced mode', () {
      expect(
        RouteMapState.teleportFlight(MapTeleportSpeed.balanced, paced),
        paced,
      );
    });
  });
}
