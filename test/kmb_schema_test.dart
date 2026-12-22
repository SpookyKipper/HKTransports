import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/kmb/kmb_route_data_service.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('a database from another app version is downloaded again', () {
    // 0.1.4 never stamped its file, so the first check after 0.2.0 reads 0
    // against the 8 the download url declares.
    expect(
      kmbDatabaseNeedsDownload(stored: 0, schema: 8, downloaded: 0),
      isTrue,
    );
    expect(
      kmbDatabaseNeedsDownload(stored: 7, schema: 8, downloaded: 7),
      isTrue,
    );
  });

  test('a stamped database is kept', () {
    expect(
      kmbDatabaseNeedsDownload(stored: 8, schema: 8, downloaded: 0),
      isFalse,
    );
  });

  test('a config without a schema checks nothing', () {
    expect(
      kmbDatabaseNeedsDownload(stored: 0, schema: 0, downloaded: 0),
      isFalse,
    );
  });

  test('reads the stamp the slim file carries', () async {
    final Directory root = await Directory.systemTemp.createTemp('kmb-schema');
    addTearDown(() => root.delete(recursive: true));
    final Directory kmb = Directory('${root.path}/hktransports/kmb');
    await kmb.create(recursive: true);
    final Database db = sqlite3.open('${kmb.path}/routedata.db');
    db.execute('CREATE TABLE kmb_stop (route_no TEXT)');
    db.userVersion = 8;
    db.close();

    final KmbRouteDataService service = KmbRouteDataService(directory: root);
    expect(await service.storedSchema(), 8);
  });

  test('a url that arrives unstamped does not download on every check', () {
    expect(
      kmbDatabaseNeedsDownload(stored: 0, schema: 8, downloaded: 8),
      isFalse,
    );
  });
}
