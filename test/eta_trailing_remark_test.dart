import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/eta/eta_display.dart';
import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/model/bus_models.dart';

BusEta _row(
  BusCompany company, {
  String remarkZh = '',
  String remarkEn = '',
  DateTime? time,
  String? statusZh,
  int? busServiceType,
}) {
  return BusEta(
    company: company,
    eta: time ?? DateTime.utc(2026, 12, 23, 10),
    remarkZh: remarkZh,
    remarkEn: remarkEn,
    destZh: '乙',
    destEn: 'B',
    etaSeq: 1,
    statusZh: statusZh,
    busServiceType: busServiceType,
  );
}

void main() {
  group('words the page cannot place', () {
    test('a Citybus disruption remark is kept for the end of the row', () {
      // Citybus sends 嚴重受阻 as a remark when the line is badly held up.
      final BusEta eta = _row(BusCompany.ctb, remarkZh: '嚴重受阻');

      expect(trailingEtaRemark(eta, 'zh'), '嚴重受阻');
      expect(isPlacedEtaRemark('', '嚴重受阻'), isFalse);
    });

    test('a KMB remark nobody agreed on is kept too', () {
      final BusEta eta = _row(BusCompany.kmb, remarkEn: 'Road closed');

      expect(trailingEtaRemark(eta, 'en'), 'Road closed');
    });

    test('the states the row already places stay where they are', () {
      expect(isPlacedEtaRemark('', '預定班次'), isTrue);
      expect(isPlacedEtaRemark('Scheduled', ''), isTrue);
      expect(isPlacedEtaRemark('', '只於星期一至五提供服務'), isTrue);
      expect(isPlacedEtaRemark('', '受阻於翠林邨'), isTrue);
      expect(isPlacedEtaRemark('', '已到達'), isTrue);
      expect(isPlacedEtaRemark('', '九巴時段'), isTrue);
      expect(isPlacedEtaRemark('KMB Cycle', ''), isTrue);
      expect(isPlacedEtaRemark('', ''), isTrue);
    });

    test('a bus naming its own state stays in the row', () {
      // KMB's own wording for a bus that is late on the road, the two ways its
      // board names the last departure of the night, and the trip a row runs.
      const List<String> wordings = <String>[
        '行程緩慢',
        '尾班車',
        '最後班次',
        '受阻於呈祥道',
        '特別班',
        '常規班',
      ];
      for (final String wording in wordings) {
        final BusEta eta = _row(BusCompany.kmb, remarkZh: wording);

        expect(isPlacedEtaRemark('', wording), isTrue, reason: wording);
        expect(trailingEtaRemark(eta, 'zh'), isNull, reason: wording);
      }
      expect(isPlacedEtaRemark('Moving slowly', ''), isTrue);
    });

    test('the trip a bus runs is the wording that goes underneath', () {
      final BusEta eta = _row(BusCompany.kmb, remarkZh: '(不經青衣)');

      expect(isPlacedEtaRemark('', '(不經青衣)'), isFalse);
      expect(trailingEtaRemark(eta, 'zh'), '(不經青衣)');
    });

    test('a row names the trip its own bus runs', () {
      // B10 towards 皇崗口岸: KMB numbers the trip that skips 青衣站 `04` and
      // calls it 不經青衣, and the board stamps each row with its bus's type.
      const Map<int, String> wording = <int, String>{2: '由青衣站開出', 4: '不經青衣'};
      final BusEta other = _row(BusCompany.kmb, busServiceType: 4);
      final BusEta plain = _row(BusCompany.kmb, busServiceType: 1);
      final BusEta unnumbered = _row(BusCompany.kmb);

      expect(rowTripDescription(other, 1, wording), '不經青衣');
      // The page is the plain trip, so an ordinary bus says nothing.
      expect(rowTripDescription(plain, 1, wording), isNull);
      // A page showing that trip itself names it above the list.
      expect(rowTripDescription(other, 4, wording), isNull);
      // A row the board never numbered, and a trip KMB does not describe.
      expect(rowTripDescription(unnumbered, 1, wording), isNull);
      expect(rowTripDescription(plain, 4, wording), isNull);
      expect(rowTripDescription(other, 1, const <int, String>{}), isNull);
    });

    test('a placed remark is not repeated at the end', () {
      final BusEta eta = _row(BusCompany.kmb, remarkZh: '預定班次');

      expect(trailingEtaRemark(eta, 'zh'), isNull);
    });

    test('a tile says -- where KMB explains its silence', () {
      // Route 96 answers 暫時沒有預定班次 at every hour it does not run, and the
      // route page is where that sentence is read.
      final BusEta reason = BusEta(
        company: BusCompany.kmb,
        eta: null,
        remarkZh: '暫時沒有預定班次',
        remarkEn: 'No scheduled departure at this moment',
        destZh: '乙',
        destEn: 'B',
        etaSeq: 1,
        kmbProprietary: true,
      );
      expect(compactNoDepartureLabel(reason, 'zh'), '--');
      expect(compactNoDepartureLabel(reason, 'en'), '--');
      // Another feed's notice is the answer to why there is nothing.
      final BusEta openNotice = BusEta(
        company: BusCompany.kmb,
        eta: null,
        remarkZh: '只於星期一至五提供服務',
        remarkEn: 'Only operates on Mondays to Fridays',
        destZh: '乙',
        destEn: 'B',
        etaSeq: 1,
      );
      expect(compactNoDepartureLabel(openNotice, 'zh'), '只於星期一至五提供服務');
      expect(compactNoDepartureLabel(null, 'zh'), '--');
    });

    test('other operators keep their rows as they were', () {
      final BusEta eta = _row(BusCompany.nlb, remarkZh: '嚴重受阻');

      expect(trailingEtaRemark(eta, 'zh'), isNull);
    });

    test('the remarks language is the one being shown', () {
      final BusEta eta = _row(
        BusCompany.ctb,
        remarkZh: '嚴重受阻',
        remarkEn: 'Severely delayed',
      );

      expect(trailingEtaRemark(eta, 'zh'), '嚴重受阻');
      expect(trailingEtaRemark(eta, 'en'), 'Severely delayed');
    });
  });
}
