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
    const Duration custom = Duration(milliseconds: 400);

    test('gives every flight the one duration the reader set', () {
      // The stop jump, the bus fit, the whole-route fit and the reader's own
      // position all fly through this: told the duration, the engine still
      // works the arc out from the move and lands at once.
      expect(
        RouteMapState.teleportFlight(MapTeleportSpeed.custom, custom, paced),
        const CameraAnimation.fly(duration: custom),
      );
    });

    test('keeps the page pacing in balanced mode', () {
      expect(
        RouteMapState.teleportFlight(MapTeleportSpeed.balanced, custom, paced),
        paced,
      );
    });
  });
}
