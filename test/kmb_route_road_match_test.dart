import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/kmb/kmb_route_data_service.dart';
import 'package:hktransports/bus/model/bus_models.dart';

StopEntry _appStop(String id, double lat, double lng) {
  return StopEntry(
    id: id,
    nameEn: 'TSUEN WAN WEST STATION',
    displayEn: 'TSUEN WAN WEST STATION',
    nameZh: '荃灣西站',
    displayZh: '荃灣西站',
    lat: lat,
    lng: lng,
  );
}

KmbRouteStop _kmbStop(int seq, String? id, double lat, double lng) {
  return KmbRouteStop(
    seq: seq,
    stopId: id,
    nameEn: 'TSUEN WAN WEST STATION',
    nameZh: '荃灣西站',
    code: null,
    lat: lat,
    lng: lng,
    fare: null,
  );
}

void main() {
  // The app's stop list holds two ids at one pole: both stand here, and either
  // one names the stop.
  const double lat = 22.367936;
  const double lng = 114.110701;
  final Map<String, StopEntry> stops = <String, StopEntry>{
    'F775411CAE162A5A': _appStop('F775411CAE162A5A', lat, lng),
    '21AD38E162AE7E57': _appStop('21AD38E162AE7E57', lat, lng),
    'A60AE774B09A5E44': _appStop('A60AE774B09A5E44', 22.371519, 114.114991),
  };

  StopEntry? stopAt(String id) => stops[id];

  test('a road the file names with the same ids is the bundled road', () {
    expect(
      kmbRoadMatches(
        road: <KmbRouteStop>[
          _kmbStop(0, 'F775411CAE162A5A', lat, lng),
          _kmbStop(1, 'A60AE774B09A5E44', 22.371519, 114.114991),
        ],
        bundled: <String>['F775411CAE162A5A', 'A60AE774B09A5E44'],
        stopAt: stopAt,
      ),
      isTrue,
    );
  });

  test('another id standing at the same pole is the same road', () {
    // 290A's inbound road comes back named 'F775411CAE162A5A' while the list
    // carries it as '21AD38E162AE7E57', both at the one set of coordinates.
    expect(
      kmbRoadMatches(
        road: <KmbRouteStop>[_kmbStop(0, 'F775411CAE162A5A', lat, lng)],
        bundled: <String>['21AD38E162AE7E57'],
        stopAt: stopAt,
      ),
      isTrue,
    );
  });

  test('a stop standing away from the bundled stop is another road', () {
    // The file calls a pole a hundred metres along 大河路 from where the list
    // stands the stop it names.
    expect(
      kmbRoadMatches(
        road: <KmbRouteStop>[
          _kmbStop(0, 'F775411CAE162A5A', 22.367936, 114.1159),
        ],
        bundled: <String>['21AD38E162AE7E57'],
        stopAt: stopAt,
      ),
      isFalse,
    );
  });

  test('a road of another length is another road', () {
    expect(
      kmbRoadMatches(
        road: <KmbRouteStop>[
          _kmbStop(0, 'F775411CAE162A5A', lat, lng),
          _kmbStop(1, 'A60AE774B09A5E44', 22.371519, 114.114991),
        ],
        bundled: <String>['F775411CAE162A5A'],
        stopAt: stopAt,
      ),
      isFalse,
    );
  });

  test('a bundled stop the app cannot place is not the same road', () {
    expect(
      kmbRoadMatches(
        road: <KmbRouteStop>[_kmbStop(0, 'F775411CAE162A5A', lat, lng)],
        bundled: <String>['NOT-IN-LIST'],
        stopAt: stopAt,
      ),
      isFalse,
    );
  });
}
