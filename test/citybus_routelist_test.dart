import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/citybus/citybus_routelist_reader.dart';
import 'package:hktransports/bus/citybus/citybus_routelist_service.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Database database;
  late CitybusRoutelistReader reader;

  setUp(() {
    database = sqlite3.openInMemory();
    database.execute('''
      CREATE TABLE ROUTE (
        COMPANY_CODE TEXT,
        SERVICE_NO TEXT,
        DIRECTION TEXT,
        DEST_LOCATION TEXT,
        ROUTING_SEQ INTEGER,
        BOUND TEXT,
        WEB_ORIGIN TEXT,
        WEB_DESTIN TEXT,
        WEB_SHOW TEXT,
        ROUTE_RDV TEXT,
        RDV TEXT,
        ROUTING_REMARK TEXT,
        VARDESC TEXT,
        ROUTE_INDEX INTEGER,
        START_STOP_SEQ INTEGER
      )
    ''');
    database.execute('''
      CREATE TABLE ROUTESTOP (
        COMPANY_CODE TEXT,
        SERVICE_NO TEXT,
        ROUTE_INDEX INTEGER,
        BSA_SEQ INTEGER,
        STOP_ID TEXT,
        ADULT_FARE REAL,
        CHILD_FARE REAL,
        SENIOR_FARE REAL,
        BUSSTOP_INFO TEXT,
        DESC_NAME TEXT,
        LAT REAL,
        LON REAL
      )
    ''');
    database.execute('''
      CREATE TABLE STOP (
        STOP_ID TEXT,
        STOP_NAME TEXT
      )
    ''');
    database.execute('''
      CREATE TABLE ROUTELIST (
        service_no TEXT,
        dest_location TEXT
      )
    ''');
    database.execute('''
      INSERT INTO ROUTE VALUES (
        'CTB', '792M', 'O', 'SAK', 1, 'O',
        'Tseung Kwan O Station', 'Sai Kung', 'Y',
        '792M-SAK-1', '792M-SAK-1', 'Normal Route', 'Normal Route', 100, 1
      )
      ''');
    database.execute('''
      INSERT INTO ROUTE VALUES (
        'CTB', '792M', 'I', 'TKO', 1, 'I',
        'Sai Kung', 'Tseung Kwan O Station', 'Y',
        '792M-TKO-1', '792M-TKO-1', 'Normal Route', 'Normal Route', 101, 1
      )
      ''');
    database.execute(
      "INSERT INTO ROUTESTOP (COMPANY_CODE, SERVICE_NO, ROUTE_INDEX, BSA_SEQ, STOP_ID, ADULT_FARE, CHILD_FARE, SENIOR_FARE, BUSSTOP_INFO, DESC_NAME) VALUES ('CTB', '792M', 100, 1, '002918', 9.4, 4.7, 2, NULL, 'Sai Kung')",
    );
    database.execute(
      "INSERT INTO ROUTESTOP (COMPANY_CODE, SERVICE_NO, ROUTE_INDEX, BSA_SEQ, STOP_ID, ADULT_FARE, CHILD_FARE, SENIOR_FARE, BUSSTOP_INFO, DESC_NAME) VALUES ('CTB', '792M', 100, 2, '001823', 6.5, 3.3, 2, 'Tseung Kwan O', 'Sai Kung')",
    );
    database.execute(
      "INSERT INTO ROUTESTOP (COMPANY_CODE, SERVICE_NO, ROUTE_INDEX, BSA_SEQ, STOP_ID, ADULT_FARE, CHILD_FARE, SENIOR_FARE, BUSSTOP_INFO, DESC_NAME) VALUES ('CTB', '792M', 100, 3, '002109', 0, 0, 0, NULL, 'Sai Kung')",
    );
    database.execute(
      "INSERT INTO ROUTESTOP (COMPANY_CODE, SERVICE_NO, ROUTE_INDEX, BSA_SEQ, STOP_ID, ADULT_FARE, CHILD_FARE, SENIOR_FARE, BUSSTOP_INFO, DESC_NAME) VALUES ('CTB', '792M', 101, 1, '002109', 9.4, 4.7, 2, NULL, 'Tseung Kwan O Station')",
    );
    database.execute(
      "INSERT INTO ROUTESTOP (COMPANY_CODE, SERVICE_NO, ROUTE_INDEX, BSA_SEQ, STOP_ID, ADULT_FARE, CHILD_FARE, SENIOR_FARE, BUSSTOP_INFO, DESC_NAME) VALUES ('CTB', '792M', 101, 2, '001823', 6.5, 3.3, 2, 'Tseung Kwan O', 'Tseung Kwan O Station')",
    );
    database.execute(
      "INSERT INTO ROUTESTOP (COMPANY_CODE, SERVICE_NO, ROUTE_INDEX, BSA_SEQ, STOP_ID, ADULT_FARE, CHILD_FARE, SENIOR_FARE, BUSSTOP_INFO, DESC_NAME) VALUES ('CTB', '792M', 101, 3, '002918', 0, 0, 0, NULL, 'Tseung Kwan O Station')",
    );
    database.execute(
      "INSERT INTO ROUTELIST VALUES ('792M', 'CTB||792M||SAK||2||Tseung Kwan O Station||Sai Kung||2||792M--Sai_Kung||100||O||Scenic Summit||792M-SAK-1||Sai Kung')",
    );
    database.execute(
      "INSERT INTO ROUTELIST VALUES ('792M', 'CTB||792M||TKO||2||Sai Kung||Tseung Kwan O Station||2||792M--Tseung_Kwan_O_Station||101||I||Scenic Return||792M-TKO-1||Tseung Kwan O Station')",
    );
    database.execute(
      "INSERT INTO ROUTELIST VALUES ('792M', 'NLB||792M||N/A||1||Sai Kung||Tseung Kwan O||1||792M--Other||900||I||Other operator||N/A||Not used')",
    );
    database.execute(
      "UPDATE ROUTESTOP SET LAT = 22.3, LON = 114.2 WHERE SERVICE_NO = '792M'",
    );
    database.execute('''
      INSERT INTO ROUTE VALUES (
        'CTB', 'A28', 'I', 'LHP', 1, 'I',
        'Airport', 'LOHAS Park', 'Y',
        '0A28-LHP-1', 'A28-LHP-1', 'Normal Route', 'Normal Route', 200, 1
      )
      ''');
    database.execute(
      "INSERT INTO ROUTESTOP (COMPANY_CODE, SERVICE_NO, ROUTE_INDEX, BSA_SEQ, STOP_ID, ADULT_FARE, CHILD_FARE, SENIOR_FARE, BUSSTOP_INFO, DESC_NAME) VALUES ('CTB', 'A28', 200, 1, '001837', 44, 22, 22, NULL, 'LOHAS Park')",
    );
    database.execute(
      "INSERT INTO ROUTESTOP (COMPANY_CODE, SERVICE_NO, ROUTE_INDEX, BSA_SEQ, STOP_ID, ADULT_FARE, CHILD_FARE, SENIOR_FARE, BUSSTOP_INFO, DESC_NAME) VALUES ('CTB', 'A28', 200, 2, '003329', 0, 0, 0, NULL, 'LOHAS Park')",
    );
    database.execute(
      "INSERT INTO ROUTELIST VALUES ('A28', 'CTB||A28||LHP||2||Airport||LOHAS Park||1||A28--LOHAS_Park||200||I||||A28-LHP-1||LOHAS Park')",
    );
    reader = CitybusRoutelistReader(database);
  });

  tearDown(() {
    reader.dispose();
  });

  test('parses packed ROUTELIST route metadata', () {
    final CitybusRoutelistRecord? record = parseCitybusRoutelistRecord(
      'CTB||792M||SAK||2||Tseung Kwan O Station||Sai Kung||2||792M--Sai_Kung||10596||O||Scenic Summit||792M-SAK-1||Sai Kung',
    );
    expect(record, isNotNull);
    expect(record!.company, 'CTB');
    expect(record.serviceNo, '792M');
    expect(record.origin, 'Tseung Kwan O Station');
    expect(record.destination, 'Sai Kung');
    expect(record.routeIndex, 10596);
    expect(record.bound, 'O');
    expect(record.name, 'Scenic Summit');
    expect(record.rdv, '792M-SAK-1');
    expect(record.destinationLabel, 'Sai Kung');
  });

  test('matches the outbound variant, route name, fare and bus stop info', () {
    final RouteEntry route = _route(
      orig: const Terminal(en: 'Tseung Kwan O Station', zh: '將軍澳站'),
      dest: const Terminal(en: 'Sai Kung', zh: '西貢'),
      bound: 'O',
      stops: <String>['002918', '001823', '002109'],
    );

    final CitybusRouteData? data = reader.routeData(route, 'en');
    expect(data, isNotNull);
    expect(data!.routeIndex, 100);
    expect(data.rdv, '792M-SAK-1');
    expect(data.routeName, 'Scenic Summit');
    expect(reader.routeName(route, 'en'), 'Scenic Summit');
    expect(reader.remarkInfoKeys(route), <String>['792M-SAK-1']);

    final CitybusStopData? stop = reader.stopData(route, 1, 'en');
    expect(stop, isNotNull);
    expect(stop!.stopId, '001823');
    expect(stop.landmark, 'Tseung Kwan O');
    expect(stop.adultFare, 6.5);
    expect(stop.childFare, 3.3);
    expect(stop.routeSeq, 2);
    expect(stop.lat, 22.3);
    expect(stop.lon, 114.2);

    final CitybusEtaArguments? args = reader.etaArguments(route, 1, 'en');
    expect(args, isNotNull);
    expect(args!.stopId, '001823');
    expect(args.rdv, '792M-SAK-1');
    expect(args.seq, 2);
    expect(args.bound, 'O');
    expect(args.lat, 22.3);
    expect(args.lon, 114.2);
    expect(args.info, '001823||792M-SAK-1||2||O');
  });

  test('uses bound and terminals to choose the matching direction', () {
    final RouteEntry route = _route(
      orig: const Terminal(en: 'Sai Kung', zh: '西貢'),
      dest: const Terminal(en: 'Tseung Kwan O Station', zh: '將軍澳站'),
      bound: 'I',
      stops: <String>['002109', '001823', '002918'],
    );

    final CitybusRouteData? data = reader.routeData(route, 'en');
    expect(data, isNotNull);
    expect(data!.routeIndex, 101);
    expect(data.rdv, '792M-TKO-1');
    expect(reader.routeName(route, 'en'), 'Scenic Return');
  });

  test('keeps matching a variant when the stop list has minor differences', () {
    final RouteEntry route = _route(
      orig: const Terminal(en: 'Tseung Kwan O Station', zh: '將軍澳站'),
      dest: const Terminal(en: 'Sai Kung', zh: '西貢'),
      bound: 'O',
      stops: <String>['002918', '001823'],
    );

    final CitybusRouteData? data = reader.routeData(route, 'en');
    expect(data, isNotNull);
    expect(data!.routeIndex, 100);
    expect(reader.stopData(route, 1, 'en')?.landmark, 'Tseung Kwan O');
  });

  test('uses the unpadded RDV identifier for A28 remarks', () {
    final RouteEntry route = _route(
      routeNumber: 'A28',
      orig: const Terminal(en: 'Airport', zh: '機場'),
      dest: const Terminal(en: 'LOHAS Park', zh: '日出康城'),
      bound: 'I',
      stops: <String>['001837', '003329'],
    );

    expect(reader.remarkInfoKeys(route), <String>['A28-LHP-1']);
  });

  test('extracts only non-normal special route descriptions', () {
    const CitybusRouteData normal = CitybusRouteData(
      routeIndex: 1,
      stops: <CitybusStopData>[],
      routingRemark: '正常路線',
      variantDescription: 'Normal Route',
    );
    const CitybusRouteData special = CitybusRouteData(
      routeIndex: 2,
      stops: <CitybusStopData>[],
      routingRemark: '經國泰城',
      variantDescription: '晨早特別班次，經國泰城',
    );
    const CitybusRouteData h1Holiday = CitybusRouteData(
      routeIndex: 3,
      stops: <CitybusStopData>[],
      routeName: '開篷巴士 觀光城巴-懷舊之旅',
      routingRemark: '假日經銅鑼灣',
      variantDescription: '懷舊之旅 (星期日及假日不經遮打道)',
    );
    const CitybusRouteData h1Weekday = CitybusRouteData(
      routeIndex: 4,
      stops: <CitybusStopData>[],
      routeName: '開篷巴士 觀光城巴-懷舊之旅',
      routingRemark: '平日經銅鑼灣',
      variantDescription: '懷舊之旅',
    );
    expect(normal.specialDescription, isNull);
    expect(special.specialDescription, '晨早特別班次，經國泰城');
    expect(h1Holiday.specialDescription, '星期日及假日不經遮打道');
    expect(h1Weekday.specialDescription, '平日經銅鑼灣');
  });

  test('reads a departure from its own direction of the route index', () {
    // Citybus numbers both directions of 14 under one route index: the 嘉亨灣 run
    // is 1..23 and the 赤柱炮台 one starts at 24, which is what START_STOP_SEQ
    // says. A page for the 赤柱炮台 departure has to start there, not at 1.
    database.execute(
      'INSERT INTO ROUTE (COMPANY_CODE, SERVICE_NO, DIRECTION, DEST_LOCATION, '
      'ROUTING_SEQ, BOUND, WEB_ORIGIN, WEB_DESTIN, WEB_SHOW, ROUTE_RDV, RDV, '
      'ROUTING_REMARK, VARDESC, ROUTE_INDEX, START_STOP_SEQ) VALUES '
      "('CTB', '900', 'I', 'GRP', 1, 'I', 'Stanley Fort, Wong Ma Kok Road', "
      "'Grand Promenade', 'Y', '0900-GRP-1', '900-GRP-1', '', "
      "'經赤柱炮台班次', 300, 24)",
    );
    database.execute(
      'INSERT INTO ROUTE (COMPANY_CODE, SERVICE_NO, DIRECTION, DEST_LOCATION, '
      'ROUTING_SEQ, BOUND, WEB_ORIGIN, WEB_DESTIN, WEB_SHOW, ROUTE_RDV, RDV, '
      'ROUTING_REMARK, VARDESC, ROUTE_INDEX, START_STOP_SEQ) VALUES '
      "('CTB', '900', 'I', 'GRP', 1, 'O', 'Grand Promenade', "
      "'Stanley Fort, Wong Ma Kok Road', 'Y', '0900-GRP-1', '900-GRP-1', '', "
      "'經赤柱村往赤柱炮台班次', 300, 1)",
    );
    for (int seq = 1; seq <= 30; seq++) {
      database.execute(
        'INSERT INTO ROUTESTOP (COMPANY_CODE, SERVICE_NO, ROUTE_INDEX, '
        'BSA_SEQ, STOP_ID, ADULT_FARE, DESC_NAME) '
        "VALUES ('CTB', '900', 300, $seq, '00$seq', 12.1, 'Grand Promenade')",
      );
    }

    final RouteEntry outbound = _route(
      routeNumber: '900',
      orig: const Terminal(en: 'Grand Promenade', zh: '嘉亨灣'),
      dest: const Terminal(
        en: 'Stanley Fort, Wong Ma Kok Road',
        zh: '赤柱炮台, 黃麻角道',
      ),
      bound: 'O',
      stops: <String>[for (int seq = 1; seq <= 23; seq++) '00$seq'],
    );
    final CitybusRouteData? outboundData = reader.routeData(outbound, 'en');
    expect(outboundData, isNotNull);
    expect(outboundData!.stops.length, 23);
    expect(outboundData.stops.first.stopId, '001');
    expect(outboundData.stops.last.routeSeq, 23);

    final RouteEntry inbound = _route(
      routeNumber: '900',
      orig: const Terminal(
        en: 'Stanley Fort, Wong Ma Kok Road',
        zh: '赤柱炮台, 黃麻角道',
      ),
      dest: const Terminal(en: 'Grand Promenade', zh: '嘉亨灣'),
      bound: 'I',
      stops: <String>[for (int seq = 24; seq <= 30; seq++) '00$seq'],
    );
    final CitybusRouteData? inboundData = reader.routeData(inbound, 'en');
    expect(inboundData, isNotNull);
    expect(inboundData!.bound, 'I');
    expect(inboundData.stops.length, 7);
    expect(inboundData.stops.first.stopId, '0024');
    // Citybus counts along the whole line, so the departure that begins partway
    // along it prints the numbers it begins at.
    expect(inboundData.stopNumbers, <int>[24, 25, 26, 27, 28, 29, 30]);
    expect(outboundData.stopNumbers, isNull);
  });

  test('one departure per Citybus route row', () {
    // 796P towards 尖沙咀東 comes twice in the bundled list — an `O` entry and an
    // `OI` one — where Citybus has the single route 10958.
    for (int seq = 1; seq <= 3; seq++) {
      database.execute(
        'INSERT INTO ROUTESTOP (COMPANY_CODE, SERVICE_NO, ROUTE_INDEX, '
        'BSA_SEQ, STOP_ID, ADULT_FARE, DESC_NAME) '
        "VALUES ('CTB', '796P', 400, $seq, '10$seq', 12.1, '尖沙咀東')",
      );
    }
    database.execute(
      "INSERT INTO ROUTE (COMPANY_CODE, SERVICE_NO, DIRECTION, DEST_LOCATION, "
      "ROUTING_SEQ, BOUND, WEB_ORIGIN, WEB_DESTIN, WEB_SHOW, ROUTE_RDV, RDV, "
      "ROUTING_REMARK, VARDESC, ROUTE_INDEX, START_STOP_SEQ) VALUES "
      "('CTB', '796P', 'O', 'TST', 1, 'O', '將軍澳站', '尖沙咀東', 'Y', "
      "'0796P-TST-1', '796P-TST-1', '正常路線', '正常路線', 400, 1)",
    );
    RouteEntry departure(
      String serviceType,
      String bound, {
      String? gtfsId,
      Map<String, Map<String, List<String>?>>? freq,
    }) => _route(
      routeNumber: '796P',
      serviceType: serviceType,
      gtfsId: gtfsId,
      freq: freq,
      orig: const Terminal(en: 'Tseung Kwan O Station', zh: '將軍澳站'),
      dest: const Terminal(en: 'Tsim Sha Tsui East', zh: '尖沙咀東'),
      bound: bound,
      stops: <String>['101', '102', '103'],
    );
    final RouteEntry plain = departure('1', 'O');
    // Neither entry knows of an alignment, so the first answers the row.
    final RouteEntry noAlignment = reader.uniqueDepartures(<RouteEntry>[
      plain,
      departure('2', 'O'),
    ], 'zh').single;
    expect(noAlignment.key, plain.key);
    expect(noAlignment.gtfsId, isNull);

    // The `OI` entry is the round trip of the plain one, so the plain departure
    // answers the row and takes from it what it has nothing for: the `gtfsId`
    // naming the road it drives, and the timetable — the plain entry carries
    // none, which left the page with no times.
    final List<RouteEntry> unique = reader.uniqueDepartures(<RouteEntry>[
      plain,
      departure(
        '2',
        'O',
        gtfsId: '8091',
        freq: <String, Map<String, List<String>?>>{
          '287': <String, List<String>?>{
            '0600': <String>['0630', '900'],
          },
        },
      ),
    ], 'zh');
    expect(unique, hasLength(1));
    expect(unique.single.key, plain.key);
    expect(unique.single.serviceType, '1');
    expect(unique.single.gtfsId, '8091');
    expect(unique.single.freq, isNotNull);
    expect(unique.single.freq!['287']!['0600'], <String>['0630', '900']);
  });

  test('a number\'s rows are its departures, named as Citybus names them', () {
    // 14 west to 赤柱: a one-way run to 赤柱廣場, one to 赤柱炮台, and a run that
    // comes back where it started. Citybus names the whole direction
    // 赤柱炮台 (閘口)／馬坑 and gives each departure its own last stop.
    final Database own = sqlite3.openInMemory();
    addTearDown(own.close);
    own.execute('''
      CREATE TABLE ROUTE (
        COMPANY_CODE TEXT, SERVICE_NO TEXT, DIRECTION TEXT, DEST_LOCATION TEXT,
        ROUTING_SEQ INTEGER, BOUND TEXT, WEB_ORIGIN TEXT, WEB_DESTIN TEXT,
        WEB_SHOW TEXT, ROUTE_RDV TEXT, RDV TEXT, ROUTING_REMARK TEXT,
        VARDESC TEXT, ROUTE_INDEX INTEGER, START_STOP_SEQ INTEGER,
        END_STOP_SEQ INTEGER, CDEST TEXT
      )
    ''');
    own.execute('''
      CREATE TABLE ROUTESTOP (
        COMPANY_CODE TEXT, SERVICE_NO TEXT, ROUTE_INDEX INTEGER, BSA_SEQ INTEGER,
        STOP_ID TEXT, ADULT_FARE REAL, CHILD_FARE REAL, SENIOR_FARE REAL,
        BUSSTOP_INFO TEXT, DESC_NAME TEXT, LAT REAL, LON REAL
      )
    ''');
    own.execute('''
      CREATE TABLE STOP (STOP_ID TEXT, STOP_NAME TEXT)
    ''');
    own.execute('''
      CREATE TABLE ROUTELIST (service_no TEXT, dest_location TEXT)
    ''');
    const String direction = '赤柱炮台 (閘口)／馬坑';
    void row(int index, String bound, int start, int end, String wording) {
      own.execute(
        'INSERT INTO ROUTE (COMPANY_CODE, SERVICE_NO, DIRECTION, '
        'DEST_LOCATION, ROUTING_SEQ, BOUND, WEB_ORIGIN, WEB_DESTIN, '
        'ROUTING_REMARK, VARDESC, ROUTE_INDEX, START_STOP_SEQ, END_STOP_SEQ, '
        'CDEST) VALUES (?, ?, ?, ?, 1, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        <Object?>[
          'CTB',
          '14',
          'O',
          'MAH',
          bound,
          '嘉亨灣',
          direction,
          '',
          wording,
          index,
          start,
          end,
          direction,
        ],
      );
    }

    void stops(int index, List<String> ids) {
      for (int seq = 1; seq <= ids.length; seq++) {
        own.execute(
          'INSERT INTO ROUTESTOP (COMPANY_CODE, SERVICE_NO, ROUTE_INDEX, '
          'BSA_SEQ, STOP_ID, ADULT_FARE, DESC_NAME) VALUES (?, ?, ?, ?, ?, 12.1, ?)',
          <Object?>['CTB', '14', index, seq, ids[seq - 1], direction],
        );
        own.execute('INSERT INTO STOP VALUES (?, ?)', <Object?>[
          ids[seq - 1],
          'stop $seq',
        ]);
      }
    }

    // 10405 is 西灣河 to 赤柱廣場; 10409 goes out and comes back, so it carries
    // two directions over one index.
    row(10405, 'O', 1, 3, '經赤柱村、赤柱炮台往赤柱廣場班次');
    stops(10405, <String>['a1', 'a2', 'a3']);
    // 10409's two directions overlap: the outbound run is 1..5 and the inbound
    // one begins at 3 on the stops it comes back over.
    row(10409, 'O', 1, 5, '下午班次，經赤柱村、赤柱炮台、赤柱監獄往赤柱廣場');
    row(10409, 'I', 3, 5, '下午班次，赤柱炮台開出經赤柱監獄、赤柱警署和赤柱廣場');
    // A run that comes back ends on the stop it set off from, which is how a
    // direction says it is one of those.
    stops(10409, <String>['b1', 'b2', 'b3', 'b4', 'b1']);

    final List<CitybusDepartureData> departures = CitybusRoutelistReader(
      own,
    ).departuresFor('14');
    expect(departures, hasLength(3));
    // The one-way run lets off where it ends.
    expect(departures.first.destination, 'stop 3');
    expect(departures.first.destinationName, direction);
    expect(
      departures.first.stops.map((CitybusStopData s) => s.stopId),
      <String>['a1', 'a2', 'a3'],
    );
    // The run that comes back ends where it set off, so it has no last stop of
    // its own and lets off where Citybus says the direction goes.
    final CitybusDepartureData circular = departures.firstWhere(
      (CitybusDepartureData d) => d.routeIndex == 10409 && d.bound == 'O',
    );
    expect(circular.destination, direction);
    expect(circular.destinationName, direction);
    // The outbound direction reaches its own `END_STOP_SEQ`, past the stop the
    // inbound one begins at.
    expect(circular.stops.map((CitybusStopData s) => s.stopId), <String>[
      'b1',
      'b2',
      'b3',
      'b4',
      'b1',
    ]);
    final CitybusDepartureData inbound = departures.firstWhere(
      (CitybusDepartureData d) => d.routeIndex == 10409 && d.bound == 'I',
    );
    expect(inbound.stops.map((CitybusStopData s) => s.stopId), <String>[
      'b3',
      'b4',
      'b1',
    ]);
    // The inbound direction ends on a stop of its own, so it lets off there.
    expect(inbound.destination, 'stop 1');
  });

  test('a direction is named by the rows that agree on it', () {
    // 14 towards 赤柱: the direction reads 赤柱炮台 (閘口)／馬坑, and 10409/O — the
    // round trip, listed in both bounds — carries 嘉亨灣, which is where that run
    // comes back to. Reading the name off the row the page opened named the
    // 赤柱-bound page 往 嘉亨灣.
    CitybusDepartureData row(String? name) => CitybusDepartureData(
      routeIndex: 10405,
      bound: 'O',
      stops: const <CitybusStopData>[],
      destinationName: name,
    );
    expect(
      citybusDirectionName(<CitybusDepartureData>[
        row('赤柱炮台 (閘口)／馬坑'),
        row('嘉亨灣'),
        row('赤柱炮台 (閘口)／馬坑'),
      ]),
      '赤柱炮台 (閘口)／馬坑',
    );
    // A direction whose rows all agree keeps that name, and one whose rows give
    // none answers nothing.
    expect(
      citybusDirectionName(<CitybusDepartureData>[row('嘉亨灣'), row('嘉亨灣')]),
      '嘉亨灣',
    );
    expect(citybusDirectionName(<CitybusDepartureData>[row(null)]), isNull);
  });

  test('a row the list does not match keeps the trip it runs', () {
    // 20A towards 啟德郵輪碼頭: Citybus' rows are 38 and 39 stops and the list's are
    // 37 and 38, so no entry answers either. The entry of that direction sharing
    // most of the trip names the road — and, where one stands clear, the trip: the
    // 沐安街 run is `2` to the list and must keep its 特別班 tag, while the plain
    // row sits on both entries alike and stays the plain trip.
    final List<String> plain = <String>[
      for (int index = 1; index <= 37; index++) 'p$index',
    ];
    CitybusDepartureData row(String bound, List<String> stops) =>
        CitybusDepartureData(
          routeIndex: 11458,
          bound: bound,
          stops: <CitybusStopData>[
            for (final String stop in stops) CitybusStopData(stopId: stop),
          ],
        );
    final RouteEntry plainEntry = _route(
      routeNumber: '20A',
      serviceType: '1',
      gtfsId: '1000405',
      orig: const Terminal(en: 'HSR WEST KOWLOON STATION', zh: '高鐵西九龍站'),
      dest: const Terminal(en: 'KAI TAK CRUISE TERMINAL', zh: '啟德郵輪碼頭'),
      bound: 'I',
      stops: plain,
    );
    final RouteEntry viaEntry = _route(
      routeNumber: '20A',
      serviceType: '2',
      gtfsId: '1000406',
      orig: const Terminal(en: 'HSR WEST KOWLOON STATION', zh: '高鐵西九龍站'),
      dest: const Terminal(en: 'KAI TAK CRUISE TERMINAL', zh: '啟德郵輪碼頭'),
      bound: 'I',
      stops: <String>[...plain, 'muk on street'],
    );
    final List<RouteEntry> bundled = <RouteEntry>[plainEntry, viaEntry];

    // The 沐安街 trip: one entry stands clear, so both its road and its trip come
    // from it.
    final ({String? alignment, String? serviceType}) via = citybusRoadFor(
      row('I', <String>[...plain, 'muk on street', 'one stop more']),
      bundled,
    );
    expect(via.alignment, '1000406');
    expect(via.serviceType, '2');

    // The plain run sits on both entries equally: the road is named, the trip is
    // not.
    final ({String? alignment, String? serviceType}) unpicked = citybusRoadFor(
      row('I', <String>[...plain, 'one stop more']),
      bundled,
    );
    expect(unpicked.alignment, '1000405');
    expect(unpicked.serviceType, isNull);

    // Another direction, or a trip sharing almost nothing, is not this road.
    expect(citybusRoadFor(row('O', <String>[...plain, 'x']), bundled), (
      alignment: null,
      serviceType: null,
    ));
    expect(citybusRoadFor(row('I', <String>['a', 'b', 'c', 'd']), bundled), (
      alignment: null,
      serviceType: null,
    ));
  });

  test('a row Citybus does not show is not one of its departures', () {
    // 14 towards 嘉亨灣 is six rows, and Citybus flags the sixth — 11962,
    // 特別班次，只往筲箕灣(南安里) — `WEB_SHOW` `N`: its own app lists five.
    void row(int index, String show, String wording) {
      database.execute(
        'INSERT INTO ROUTE (COMPANY_CODE, SERVICE_NO, DIRECTION, DEST_LOCATION, '
        'ROUTING_SEQ, BOUND, WEB_ORIGIN, WEB_DESTIN, WEB_SHOW, ROUTE_RDV, RDV, '
        'ROUTING_REMARK, VARDESC, ROUTE_INDEX, START_STOP_SEQ) '
        "VALUES ('CTB', '14', 'I', 'GRP', 1, 'I', '赤柱炮台 (閘口)／馬坑', "
        "'嘉亨灣', ?, '14-GRP-1', '14-GRP-1', '', ?, ?, 1)",
        <Object?>[show, wording, index],
      );
      for (final String stopId in <String>['c1', 'c2']) {
        database.execute(
          'INSERT INTO ROUTESTOP (COMPANY_CODE, SERVICE_NO, ROUTE_INDEX, '
          "BSA_SEQ, STOP_ID, ADULT_FARE) VALUES ('CTB', '14', ?, ?, ?, 12.1)",
          <Object?>[index, stopId == 'c1' ? 1 : 2, stopId],
        );
        database.execute('INSERT INTO STOP VALUES (?, ?)', <Object?>[
          stopId,
          stopId == 'c1' ? '赤柱炮台, 黃麻角道' : '嘉亨灣',
        ]);
      }
    }

    row(10411, 'Y', '赤柱炮台開出，經赤柱警署班次');
    row(11962, 'N', '特別班次，只往筲箕灣(南安里)，經赤柱警署和赤柱廣場');

    final List<CitybusDepartureData> departures = reader.departuresFor('14');
    expect(departures.map((CitybusDepartureData d) => d.routeIndex), <int>[
      10411,
    ]);
    expect(departures.single.specialDescription, '赤柱炮台開出，經赤柱警署班次');
    expect(departures.single.destination, '嘉亨灣');
  });

  test('a departure is named by the wording of its own row', () {
    // The plain trip carries no wording, and the trip beside it keeps its own
    // rather than the number's: 14's rows are read one by one, never as one.
    database.execute(
      'INSERT INTO ROUTE (COMPANY_CODE, SERVICE_NO, DIRECTION, DEST_LOCATION, '
      'ROUTING_SEQ, BOUND, WEB_ORIGIN, WEB_DESTIN, WEB_SHOW, ROUTE_RDV, RDV, '
      'ROUTING_REMARK, VARDESC, ROUTE_INDEX, START_STOP_SEQ) '
      "VALUES ('CTB', '14', 'O', 'MAH', 1, 'O', '嘉亨灣', '赤柱炮台 (閘口)／馬坑', "
      "'Y', '14-SFG-1', '14-SFG-1', '', '正常路線', 10406, 1)",
    );
    database.execute(
      'INSERT INTO ROUTE (COMPANY_CODE, SERVICE_NO, DIRECTION, DEST_LOCATION, '
      'ROUTING_SEQ, BOUND, WEB_ORIGIN, WEB_DESTIN, WEB_SHOW, ROUTE_RDV, RDV, '
      'ROUTING_REMARK, VARDESC, ROUTE_INDEX, START_STOP_SEQ) '
      "VALUES ('CTB', '14', 'O', 'MAH', 2, 'O', '嘉亨灣', '赤柱炮台 (閘口)／馬坑', "
      "'Y', '14-SFG-2', '14-SFG-2', '', '星期一至六晨早班次，只往赤柱廣場', "
      '10407, 1)',
    );
    for (final int index in <int>[10406, 10407]) {
      database.execute(
        'INSERT INTO ROUTESTOP (COMPANY_CODE, SERVICE_NO, ROUTE_INDEX, BSA_SEQ, '
        "STOP_ID, ADULT_FARE) VALUES ('CTB', '14', ?, 1, 'd1', 12.1)",
        <Object?>[index],
      );
      database.execute(
        'INSERT INTO ROUTESTOP (COMPANY_CODE, SERVICE_NO, ROUTE_INDEX, BSA_SEQ, '
        "STOP_ID, ADULT_FARE) VALUES ('CTB', '14', ?, 2, 'd2', 0)",
        <Object?>[index],
      );
    }

    final List<String?> wordings = <String?>[
      for (final CitybusDepartureData departure in reader.departuresFor('14'))
        departure.specialDescription,
    ];
    expect(wordings, <String?>[null, '星期一至六晨早班次，只往赤柱廣場']);
  });

  test('a jointly operated number is not Citybus to draw', () {
    // 690 is 九巴's and Citybus' both and its page leads with the 九巴 list, so
    // Citybus' own rows of the number are not that list: drawing them stood the
    // 九巴 row aside and put a 城巴 row of the same number and direction beside
    // it, and the search list read 690 towards 中環 twice.
    const Terminal orig = Terminal(en: 'HONG SING GARDEN', zh: '康盛花園');
    const Terminal dest = Terminal(
      en: 'CENTRAL (EXCHANGE SQUARE)',
      zh: '中環(交易廣場)',
    );
    final RouteEntry joint = RouteEntry(
      key: '690+1+HONG SING GARDEN+CENTRAL (EXCHANGE SQUARE)',
      slug: '690-1-hong-sing-garden-central-exchange-square',
      route: '690',
      serviceType: '1',
      companies: const <BusCompany>[BusCompany.kmb, BusCompany.ctb],
      orig: orig,
      dest: dest,
      stops: <BusCompany, List<String>>{
        BusCompany.kmb: <String>['k1', 'k2'],
        BusCompany.ctb: <String>['c1', 'c2'],
      },
      bound: const <BusCompany, String>{
        BusCompany.kmb: 'O',
        BusCompany.ctb: 'I',
      },
      seq: 2,
    );
    expect(citybusDrawsRow(joint), isFalse);
    // A number Citybus operates alone is its own to draw: 20A, and 14's
    // departures the bundled list does not carry.
    expect(
      citybusDrawsRow(
        _route(
          routeNumber: '20A',
          orig: dest,
          dest: orig,
          bound: 'O',
          stops: <String>['c1', 'c2'],
        ),
      ),
      isTrue,
    );
  });

  test('prepares indexes before the database is stored', () {
    prepareCitybusRoutelistDatabase(database);
    final ResultSet indexes = database.select(
      "SELECT name FROM sqlite_master WHERE type = 'index' "
      "AND name LIKE 'citybus_%' ORDER BY name",
    );
    expect(
      indexes.map((Row row) => row['name']),
      containsAll(<String>[
        'citybus_route_service',
        'citybus_routestop_service',
        'citybus_routelist_service',
      ]),
    );
  });

  test('extracts a routelist database from the ZIP payload', () {
    final Uint8List bytes = Uint8List.fromList(<int>[
      ...'SQLite format 3\u0000'.codeUnits,
      ...List<int>.filled(32, 0),
    ]);
    final Archive archive = Archive()
      ..addFile(ArchiveFile('routelist0.db', bytes.length, bytes));
    final Uint8List zip = ZipEncoder().encodeBytes(archive);
    expect(extractCitybusDatabaseBytes(zip, '0'), bytes);
    expect(() => extractCitybusDatabaseBytes(zip, '1'), throwsFormatException);
  });
}

RouteEntry _route({
  String routeNumber = '792M',
  String serviceType = '1',
  String? gtfsId,
  Map<String, Map<String, List<String>?>>? freq,
  required Terminal orig,
  required Terminal dest,
  required String bound,
  required List<String> stops,
}) {
  return RouteEntry(
    key: '$routeNumber+1+${orig.en}+${dest.en}',
    slug: '$routeNumber-ctb',
    route: routeNumber,
    serviceType: serviceType,
    gtfsId: gtfsId,
    freq: freq,
    companies: <BusCompany>[BusCompany.ctb],
    orig: orig,
    dest: dest,
    stops: <BusCompany, List<String>>{BusCompany.ctb: stops},
    bound: <BusCompany, String>{BusCompany.ctb: bound},
    seq: stops.length,
  );
}
