import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/eta/clients/kmb_eta_client.dart';
import 'package:hktransports/bus/eta/clients/kmb_eta_v3_client.dart';
import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/eta/upstream_eta_scan.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:hktransports/bus/ui/route_eta_view.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const String _noticeZh = '服務只限於星期一至五 (公眾假期除外)';
const String _noticeEn =
    'This route only operates on Mondays to Fridays (Except Public Holidays)';
const String _v3Notice = '此路線只於星期一至五提供服務 (公眾假期除外)';

http.Response _json(Object body) {
  return http.Response(
    jsonEncode(body),
    200,
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );
}

RouteEntry _route({String number = '690S', int stops = 3}) {
  return RouteEntry(
    key: '$number+1',
    slug: '$number-1',
    route: number,
    serviceType: '1',
    companies: const [BusCompany.kmb],
    orig: const Terminal(en: 'HANG HAU', zh: '坑口'),
    dest: const Terminal(en: 'CENTRAL', zh: '中環'),
    stops: <BusCompany, List<String>>{
      BusCompany.kmb: <String>[
        for (int index = 0; index < stops; index++) 'S$index',
      ],
    },
    bound: const {BusCompany.kmb: 'O'},
    seq: 1,
  );
}

BusEta _row({
  DateTime? eta,
  String remarkZh = '',
  String remarkEn = '',
  int etaSeq = 1,
  bool kmbProprietary = false,
}) {
  return BusEta(
    company: BusCompany.kmb,
    eta: eta,
    remarkZh: remarkZh,
    remarkEn: remarkEn,
    destZh: '中環',
    destEn: 'CENTRAL',
    etaSeq: etaSeq,
    kmbProprietary: kmbProprietary,
  );
}

/// 23:59:59 on the Hong Kong clock: the KMB proprietary placeholder, and also
/// a possible real last departure.
DateTime _placeholder() => DateTime.utc(2026, 11, 29, 15, 59, 59);

DateTime? Function(int) _stops(List<DateTime?> clocks) {
  return (int index) =>
      index >= 0 && index < clocks.length ? clocks[index] : null;
}

void main() {
  group('row classification', () {
    test('23:59:59 is measured on the Hong Kong clock', () {
      expect(isPlaceholderClock(_placeholder()), isTrue);
      expect(
        isPlaceholderClock(DateTime.utc(2026, 11, 29, 15, 59, 58)),
        isFalse,
      );
      expect(isPlaceholderClock(DateTime.utc(2026, 11, 29, 16, 0, 0)), isFalse);
      expect(isPlaceholderClock(null), isFalse);
    });

    test('a lone 23:59:59 is a real departure', () {
      final BusEta row = _row(eta: _placeholder());
      expect(row.hasUsableEta, isTrue);
      expect(row.usableEta, _placeholder());
      expect(isDisplayableEtaRow(row), isTrue);
    });

    test('a marked placeholder is hidden and kept out of the scan', () {
      final BusEta row = _row(
        eta: _placeholder(),
      ).copyWith(placeholderEta: true);
      expect(row.hasUsableEta, isFalse);
      expect(row.usableEta, isNull);
      expect(isDisplayableEtaRow(row), isFalse);
    });

    test('a service notice row has no departure', () {
      final BusEta notice = _row(remarkZh: _noticeZh, remarkEn: _noticeEn);
      expect(notice.isNoDeparture, isTrue);
      expect(notice.hasUsableEta, isFalse);
      expect(isDisplayableEtaRow(notice), isFalse);
    });

    test('a real ETA row stays displayable', () {
      final BusEta row = _row(eta: DateTime.utc(2026, 11, 29, 6, 30));
      expect(row.hasUsableEta, isTrue);
      expect(isDisplayableEtaRow(row), isTrue);
    });
  });

  group('placeholder across stops', () {
    test('a middle stop needs both neighbours', () {
      final clockAt = _stops(<DateTime?>[
        DateTime.utc(2026, 11, 29, 15, 0),
        _placeholder(),
        _placeholder(),
        _placeholder(),
        DateTime.utc(2026, 11, 29, 15, 40),
      ]);
      expect(
        isPlaceholderAtStop(index: 2, stopCount: 5, clockAt: clockAt),
        isTrue,
      );

      final upstreamOnly = _stops(<DateTime?>[
        DateTime.utc(2026, 11, 29, 15, 0),
        _placeholder(),
        _placeholder(),
        DateTime.utc(2026, 11, 29, 15, 30),
        DateTime.utc(2026, 11, 29, 15, 40),
      ]);
      expect(
        isPlaceholderAtStop(index: 2, stopCount: 5, clockAt: upstreamOnly),
        isFalse,
        reason: 'the next stop differs, so the clock does not repeat here',
      );

      final downstreamOnly = _stops(<DateTime?>[
        DateTime.utc(2026, 11, 29, 15, 0),
        DateTime.utc(2026, 11, 29, 15, 30),
        _placeholder(),
        _placeholder(),
        DateTime.utc(2026, 11, 29, 15, 40),
      ]);
      expect(
        isPlaceholderAtStop(index: 2, stopCount: 5, clockAt: downstreamOnly),
        isFalse,
        reason: 'the previous stop differs, so the clock does not repeat here',
      );
    });

    test('an empty neighbour does not count as matching', () {
      final clockAt = _stops(<DateTime?>[
        DateTime.utc(2026, 11, 29, 15, 0),
        _placeholder(),
        _placeholder(),
        null,
      ]);
      expect(
        isPlaceholderAtStop(index: 2, stopCount: 4, clockAt: clockAt),
        isFalse,
      );
    });

    test('the first stop reads the two stops after it', () {
      final clockAt = _stops(<DateTime?>[
        _placeholder(),
        _placeholder(),
        _placeholder(),
        DateTime.utc(2026, 11, 29, 15, 0),
      ]);
      expect(
        isPlaceholderAtStop(index: 0, stopCount: 4, clockAt: clockAt),
        isTrue,
      );
      final lone = _stops(<DateTime?>[
        _placeholder(),
        DateTime.utc(2026, 11, 29, 15, 30),
        DateTime.utc(2026, 11, 29, 15, 40),
      ]);
      expect(
        isPlaceholderAtStop(index: 0, stopCount: 3, clockAt: lone),
        isFalse,
        reason: 'a lone 23:59:59 at the origin is a real departure',
      );
    });

    test('the last stop reads the two stops before it', () {
      final clockAt = _stops(<DateTime?>[
        DateTime.utc(2026, 11, 29, 15, 0),
        _placeholder(),
        _placeholder(),
        _placeholder(),
      ]);
      expect(
        isPlaceholderAtStop(index: 3, stopCount: 4, clockAt: clockAt),
        isTrue,
      );
      final lone = _stops(<DateTime?>[
        DateTime.utc(2026, 11, 29, 15, 0),
        DateTime.utc(2026, 11, 29, 15, 30),
        _placeholder(),
      ]);
      expect(
        isPlaceholderAtStop(index: 2, stopCount: 3, clockAt: lone),
        isFalse,
        reason: 'a lone 23:59:59 at the terminus is a real departure',
      );
    });
  });

  group('KMB open data', () {
    test('690S notice rows are not turned into ETAs', () async {
      final KmbEtaClient client = KmbEtaClient(
        client: MockClient(
          (http.Request request) async => _json(<String, Object>{
            'data': <Object>[
              for (int seq = 1; seq <= 3; seq++)
                <String, Object?>{
                  'co': 'KMB',
                  'route': '690S',
                  'dir': 'O',
                  'service_type': 1,
                  'seq': seq,
                  'dest_tc': '中環(交易廣場)',
                  'dest_en': 'CENTRAL (EXCHANGE SQUARE)',
                  'eta_seq': 1,
                  'eta': null,
                  'rmk_tc': _noticeZh,
                  'rmk_en': _noticeEn,
                },
            ],
          }),
        ),
      );
      final Map<int, List<BusEta>>? rows = await client.fetchRouteEtas(
        _route(),
      );
      expect(rows, isNotNull);
      final List<BusEta> first = rows![1]!;
      expect(first, hasLength(1));
      expect(first.single.eta, isNull);
      expect(first.single.isNoDeparture, isTrue);
      expect(first.single.hasUsableEta, isFalse);
      expect(isDisplayableEtaRow(first.single), isFalse);
    });

    test('open data times are left untouched', () async {
      final KmbEtaClient client = KmbEtaClient(
        client: MockClient(
          (http.Request request) async => _json(<String, Object>{
            'data': <Object>[
              <String, Object>{
                'co': 'KMB',
                'route': '690',
                'dir': 'O',
                'service_type': 1,
                'seq': 1,
                'eta_seq': 1,
                'eta': '2026-11-29T23:59:59+08:00',
                'rmk_tc': '',
                'rmk_en': '',
              },
            ],
          }),
        ),
      );
      final Map<int, List<BusEta>>? rows = await client.fetchRouteEtas(
        _route(number: '690'),
      );
      final BusEta row = rows![1]!.single;
      expect(row.eta, DateTime.parse('2026-11-29T23:59:59+08:00'));
      expect(row.placeholderEta, isFalse);
      expect(row.kmbProprietary, isFalse);
    });
  });

  group('KMB proprietary feed', () {
    test(
      'a service notice is not an arrival even with ex = 23:59:59',
      () async {
        final KmbEtaV3Client client = KmbEtaV3Client(
          client: MockClient(
            (http.Request request) async => _json(<Object>[
              <String, Object>{
                'routeNo': '690S',
                'bound': 1,
                'service_type': 1,
                'seq': 0,
                'responsecode': 0,
                'eta': <Object>[
                  <String, Object?>{
                    't': _v3Notice,
                    'ex': '2026-11-29 23:59:59',
                    'dis': null,
                    'w': 'N',
                  },
                ],
              },
            ]),
          ),
          seedHex: '00112233445566778899aabbccddeeff',
        );
        final KmbRouteEtas? answer = await client.fetchRouteEtas(
          _route(stops: 1),
          language: 'zh',
        );
        final Map<int, List<BusEta>>? rows = answer?.kmb;
        final BusEta row = rows![0]!.single;
        expect(row.eta, isNull);
        expect(row.hasUsableEta, isFalse);
        expect(row.isNoDeparture, isTrue);
        expect(isDisplayableEtaRow(row), isFalse);
      },
    );

    test('a normal proprietary row is marked as proprietary', () async {
      final KmbEtaV3Client client = KmbEtaV3Client(
        client: MockClient(
          (http.Request request) async => _json(<Object>[
            <String, Object>{
              'routeNo': '690',
              'bound': 1,
              'service_type': 1,
              'seq': 0,
              'responsecode': 0,
              'eta': <Object>[
                <String, Object>{
                  't': '22:25 九巴',
                  'ex': '2026-11-16 22:25:57',
                  'dis': 5547,
                  'w': 'Y',
                },
              ],
            },
          ]),
        ),
        seedHex: '00112233445566778899aabbccddeeff',
      );
      final KmbRouteEtas? answer = await client.fetchRouteEtas(
        _route(number: '690', stops: 1),
        language: 'zh',
      );
      final Map<int, List<BusEta>>? rows = answer?.kmb;
      expect(rows![0]!.single.kmbProprietary, isTrue);
      expect(rows[0]!.single.placeholderEta, isFalse);
    });
  });
}
