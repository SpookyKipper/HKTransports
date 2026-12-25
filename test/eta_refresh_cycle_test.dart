import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/eta/clients/lrtfeeder_eta_client.dart';
import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/eta/eta_service.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// One MTR Bus schedule answer, with [arrivals] clocks on the one stop.
String schedule(List<int> arrivals) {
  return jsonEncode(<String, Object>{
    'busStop': <Object>[
      <String, Object>{
        'busStopId': '1E7CC4A2F0D3B9C1',
        'busStopRemark': '',
        'bus': <Object>[
          for (final int seconds in arrivals)
            <String, Object>{
              'arrivalTimeInSecond': '$seconds',
              'isScheduled': '0',
            },
        ],
      },
    ],
  });
}

RouteEntry feederRoute() {
  return const RouteEntry(
    key: 'mtr:K68:outbound:1',
    slug: 'K68',
    route: 'K68',
    serviceType: '1',
    companies: <BusCompany>[BusCompany.lrtfeeder],
    orig: Terminal(en: 'Yuen Long', zh: '元朗'),
    dest: Terminal(en: 'Tung Tau', zh: '東頭'),
    stops: <BusCompany, List<String>>{
      BusCompany.lrtfeeder: <String>['1E7CC4A2F0D3B9C1'],
    },
    bound: <BusCompany, String>{BusCompany.lrtfeeder: 'O'},
    seq: 1,
  );
}

void main() {
  test('a refresh cycle leaves room for one scan, and no more', () {
    // The countdown promises that the cycle it belongs to read everything on
    // the page. An answer kept for a whole interval is still inside it at the
    // next tick — the request it came from finished after that tick — so the
    // memory is a second shorter than the cycle.
    expect(cycleCacheTtl(30), const Duration(seconds: 29));
    expect(cycleCacheTtl(5), const Duration(seconds: 4));
    expect(cycleCacheTtl(120), const Duration(seconds: 119));
  });

  test('the interval is held to the range the setting allows', () {
    expect(cycleCacheTtl(0), const Duration(seconds: 4));
    expect(cycleCacheTtl(999), const Duration(seconds: 119));
  });

  test('a schedule is reused inside the cycle and re-read after it', () async {
    int reads = 0;
    final LrtFeederEtaClient client = LrtFeederEtaClient(
      client: MockClient((http.Request request) async {
        reads++;
        // The second answer is a different schedule, so a reused one is visible.
        return http.Response(
          reads == 1 ? schedule(<int>[120]) : schedule(<int>[120, 300]),
          200,
        );
      }),
    );
    final RouteEntry route = feederRoute();

    final List<BusEta> first = await client.fetch(
      route: route,
      company: BusCompany.lrtfeeder,
      seq: 0,
      language: 'zh',
      cacheTtl: const Duration(seconds: 29),
    );
    expect(first.length, 1);

    // Inside the cycle the banner and the marker read one answer, not two.
    final List<BusEta> reused = await client.fetch(
      route: route,
      company: BusCompany.lrtfeeder,
      seq: 0,
      language: 'zh',
      cacheTtl: const Duration(seconds: 29),
    );
    expect(reused.length, 1);
    expect(reads, 1);

    // The page asked again once its countdown ran out, and its answer is the
    // schedule as it stands now, not the one it drew a cycle ago.
    final List<BusEta> fresh = await client.fetch(
      route: route,
      company: BusCompany.lrtfeeder,
      seq: 0,
      language: 'zh',
      cacheTtl: Duration.zero,
    );
    expect(fresh.length, 2);
    expect(reads, 2);
  });
}
