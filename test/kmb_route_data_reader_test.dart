import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/kmb/kmb_route_data_service.dart';
import 'package:hktransports/bus/kmb/kmb_route_list.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:sqlite3/sqlite3.dart';

RouteEntry _route({String serviceType = '1', String bound = 'O'}) {
  return RouteEntry(
    key: '87C+1+TEST+DEST',
    slug: '87c',
    route: '87C',
    serviceType: serviceType,
    companies: const <BusCompany>[BusCompany.kmb],
    orig: const Terminal(en: 'TEST', zh: '測試'),
    dest: const Terminal(en: 'DEST', zh: '終點'),
    stops: const <BusCompany, List<String>>{
      BusCompany.kmb: <String>['A', 'B', 'C'],
    },
    bound: <BusCompany, String>{BusCompany.kmb: bound},
    seq: 1,
  );
}

void main() {
  late Database db;
  late KmbRouteDataReader reader;

  setUp(() {
    db = sqlite3.openInMemory();
    db.execute('''
      CREATE TABLE kmb_stop (
        route_no TEXT NOT NULL, bound TEXT NOT NULL,
        stop_seq INTEGER NOT NULL, service_type TEXT NOT NULL,
        stop_loc1 TEXT, stop_loc2 TEXT, stop_loc3 TEXT,
        stop_loc_chi1 TEXT, stop_loc_chi2 TEXT, stop_loc_chi3 TEXT,
        PRIMARY KEY (route_no, bound, stop_seq, service_type)
      )
    ''');
    db.execute('''
      CREATE TABLE kmb_bound (
        route_no TEXT NOT NULL, bound_no INTEGER NOT NULL,
        service_type TEXT NOT NULL,
        service_type_desc_eng TEXT, service_type_desc_chi TEXT,
        PRIMARY KEY (route_no, bound_no, service_type)
      )
    ''');
    db.execute('''
      INSERT INTO kmb_stop VALUES
        ('87C','1',1,'01','ROAD','NEAR PARK','','道路','近公園','')
      ''');
    db.execute('''
      INSERT INTO kmb_bound VALUES
        ('87C',1,'01','Special departures','特別班次')
      ''');
    reader = KmbRouteDataReader(db);
  });

  tearDown(() => reader.dispose());

  test('reads localised extended stop names by bound and service type', () {
    expect(reader.stopLocations(_route(), 1, 'zh'), <String>['道路', '近公園']);
    expect(reader.stopLocations(_route(), 1, 'en'), <String>[
      'ROAD',
      'NEAR PARK',
    ]);
  });

  test('maps inbound bound to bound 2', () {
    db.execute('''
      INSERT INTO kmb_stop VALUES
        ('87C','2',1,'01','INBOUND ROAD','','','入站道路','','')
      ''');
    expect(reader.stopLocations(_route(bound: 'I'), 1, 'en'), <String>[
      'INBOUND ROAD',
    ]);
  });

  test('reads service type descriptions and hides normal text', () {
    expect(reader.serviceDescription(_route(), 'zh'), '特別班次');
    expect(reader.serviceDescription(_route(), 'en'), 'Special departures');
    db.execute("UPDATE kmb_bound SET service_type_desc_eng = 'Normal'");
    expect(reader.serviceDescription(_route(), 'en'), '特別班次');
  });

  test('a Chinese page is not shown an English wording', () {
    // 63 KMB rows describe a trip in English only: X42C's and 41A's plain trip
    // read `Express`, 8P's reads `Circular`.
    db.execute(
      "UPDATE kmb_bound SET service_type_desc_eng = 'Express', service_type_desc_chi = ''",
    );
    expect(reader.serviceDescription(_route(), 'zh'), isNull);
    expect(reader.serviceDescription(_route(), 'en'), 'Express');
  });

  test('reports no codes when the database predates the stop names', () {
    expect(reader.stopCodes(_route()), isNull);
  });

  test('reads the codes out of the stop names, terminus last', () {
    final Database named = sqlite3.openInMemory();
    addTearDown(named.close);
    named.execute('''
      CREATE TABLE kmb_stop (
        route_no TEXT NOT NULL, bound TEXT NOT NULL,
        stop_seq INTEGER NOT NULL, service_type TEXT NOT NULL,
        stop_loc1 TEXT, stop_loc2 TEXT, stop_loc3 TEXT,
        stop_loc_chi1 TEXT, stop_loc_chi2 TEXT, stop_loc_chi3 TEXT,
        stop_name TEXT, stop_name_chi TEXT,
        PRIMARY KEY (route_no, bound, stop_seq, service_type)
      )
    ''');
    named.execute('''
      INSERT INTO kmb_stop VALUES
        ('87C','1',0,'01','','','','','','','CHOI MING BUS TERMINUS (TK915)','彩明總站 (TK915)'),
        ('87C','1',1,'01','','','','','','','ROAD WITHOUT CODE','沒有編號的道路'),
        ('87C','1',999,'01','','','','','','','DESTINATION (TK917)','終點 (TK917)')
    ''');
    final KmbRouteDataReader namedReader = KmbRouteDataReader(named);
    addTearDown(namedReader.dispose);

    expect(namedReader.stopCodes(_route()), <int, String>{
      0: 'TK915',
      2: 'TK917',
    });
  });

  test('reads the wording of every trip the route runs', () {
    // B10 towards 皇崗口岸 as KMB's file has it: the plain trip says nothing,
    // the one from 青衣站 and the one that omits it name themselves.
    db.execute('''
      INSERT INTO kmb_bound VALUES
        ('87C',1,'02','(Depart from Tsing Yi Station)','(由青衣站開出)'),
        ('87C',1,'04','(Omit Tsing Yi)','(不經青衣)')
      ''');
    db.execute('''
      UPDATE kmb_bound SET service_type_desc_chi = '', service_type_desc_eng = ''
      WHERE service_type = '01'
      ''');

    expect(reader.serviceDescriptions(_route(), 'zh'), <int, String>{
      2: '由青衣站開出',
      4: '不經青衣',
    });
    expect(reader.serviceDescriptions(_route(), 'en'), <int, String>{
      2: 'Depart from Tsing Yi Station',
      4: 'Omit Tsing Yi',
    });
  });

  test('a trip nobody describes is left out of the wording', () {
    db.execute("UPDATE kmb_bound SET service_type_desc_chi = '特別班次'");

    expect(reader.serviceDescriptions(_route(), 'zh'), <int, String>{
      1: '特別班次',
    });
  });

  test('removes brackets from service type descriptions', () {
    db.execute(
      "UPDATE kmb_bound SET service_type_desc_chi = '(經樂華)', service_type_desc_eng = '(Via Lok Wah)'",
    );
    expect(reader.serviceDescription(_route(), 'zh'), '經樂華');
    expect(reader.serviceDescription(_route(), 'en'), 'Via Lok Wah');
  });

  group('the road the file names', () {
    Database schema10() {
      final Database database = sqlite3.openInMemory();
      addTearDown(database.close);
      database.execute('''
        CREATE TABLE kmb_stop (
          route_no TEXT NOT NULL, bound TEXT NOT NULL,
          stop_seq INTEGER NOT NULL, service_type TEXT NOT NULL,
          stop_loc1 TEXT, stop_loc2 TEXT, stop_loc3 TEXT,
          stop_loc_chi1 TEXT, stop_loc_chi2 TEXT, stop_loc_chi3 TEXT,
          stop_name TEXT, stop_name_chi TEXT,
          stop_id TEXT, lat TEXT, lng TEXT,
          normal_fare REAL, air_cond_fare REAL,
          PRIMARY KEY (route_no, bound, stop_seq, service_type)
        )
      ''');
      database.execute('''
        CREATE TABLE kmb_bound (
          route_no TEXT NOT NULL, bound_no INTEGER NOT NULL,
          service_type TEXT NOT NULL,
          service_type_desc_eng TEXT, service_type_desc_chi TEXT,
          origin TEXT, origin_chi TEXT, destination TEXT, destination_chi TEXT,
          PRIMARY KEY (route_no, bound_no, service_type)
        )
      ''');
      return database;
    }

    test('reads the stops in order with their ids, codes and fares', () {
      final Database database = schema10();
      database.execute('''
        INSERT INTO kmb_stop VALUES
          ('87C','1',0,'01','','','','','','','FUNG WONG LENG ESTATE (ND865)','鳳凰嶺邨 (ND865)','A',22.5,114.1,5.8,NULL),
          ('87C','1',1,'01','','','','','','','HEUNG TSZ ROAD (ND630)','鄉梓路 (ND630)','B',22.51,114.11,5.8,NULL),
          ('87C','1',999,'01','','','','','','','KWU TUNG NORTH (ND852)','古洞北巴士總站 (ND852)','C',22.52,114.12,0.0,NULL)
      ''');
      database.execute('''
        INSERT INTO kmb_bound VALUES
          ('87C',1,'01','','','FUNG WONG LENG ESTATE','鳳凰嶺邨','KWU TUNG NORTH','古洞北')
      ''');
      final KmbRouteDataReader reading = KmbRouteDataReader(database);
      addTearDown(reading.dispose);

      final KmbRouteRoad road = reading.road(_route())!;
      expect(road.orig.zh, '鳳凰嶺邨');
      expect(road.dest.zh, '古洞北');
      expect(road.stops.length, 3);
      expect(road.stops.map((KmbRouteStop stop) => stop.stopId), <String>[
        'A',
        'B',
        'C',
      ]);
      expect(road.stops.map((KmbRouteStop stop) => stop.code), <String>[
        'ND865',
        'ND630',
        'ND852',
      ]);
      // The terminus charges nothing, so it carries no fare: nobody boards there.
      expect(road.stops.map((KmbRouteStop stop) => stop.fare), <String?>[
        '5.8',
        '5.8',
        null,
      ]);
    });

    test('a stop no app stop stands at keeps no id', () {
      final Database database = schema10();
      database.execute('''
        INSERT INTO kmb_stop VALUES
          ('87C','1',0,'01','','','','','','','SOMEWHERE (ND1)','某處 (ND1)',NULL,22.5,114.1,5.8,5.8)
      ''');
      database.execute('''
        INSERT INTO kmb_bound VALUES
          ('87C',1,'01','','','A','甲','B','乙')
      ''');
      final KmbRouteDataReader reading = KmbRouteDataReader(database);
      addTearDown(reading.dispose);
      expect(reading.road(_route())!.stops.single.stopId, isNull);
    });

    test('a route the file does not carry has no road', () {
      final Database database = schema10();
      database.execute('''
        INSERT INTO kmb_bound VALUES
          ('87C',1,'01','','','A','甲','B','乙')
      ''');
      final KmbRouteDataReader reading = KmbRouteDataReader(database);
      addTearDown(reading.dispose);
      expect(reading.road(_route()), isNull);
    });

    test('names KMB gives every direction, so the list can draw them', () {
      final Database database = schema10();
      database.execute('''
        INSERT INTO kmb_bound VALUES
          ('49E',1,'01','','','TSING YI (CHEUNG WANG ESTATE)','青衣(長宏邨)','TSEUNG KWAN O INDUSTRIAL ESTATE','將軍澳工業邨'),
          ('49E',2,'01','','','TSEUNG KWAN O INDUSTRIAL ESTATE','將軍澳工業邨','TSING YI (CHEUNG WANG ESTATE)','青衣(長宏邨)'),
          ('87C',6,'01','','','A','甲','B','乙')
      ''');
      final KmbRouteDataReader reading = KmbRouteDataReader(database);
      addTearDown(reading.dispose);
      final List<KmbRouteRow> rows = reading.routeRows()!;
      // Bound 6 is the Citybus-provided half of the file, not a KMB direction.
      expect(rows.length, 2);
      expect(rows.first.route, '49E');
      expect(rows.first.bound, 'O');
      expect(rows.first.serviceType, '1');
      expect(rows.first.dest.zh, '將軍澳工業邨');
      expect(rows.last.bound, 'I');
    });

    test('a file that names no direction answers no rows', () {
      final Database database = schema10();
      database.execute('''
        INSERT INTO kmb_bound VALUES
          ('87C',1,'01','','','','','','')
      ''');
      final KmbRouteDataReader reading = KmbRouteDataReader(database);
      addTearDown(reading.dispose);
      expect(reading.routeRows(), isNull);
    });
  });
}
