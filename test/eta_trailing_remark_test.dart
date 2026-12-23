import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/model/bus_models.dart';

BusEta _row(
  BusCompany company, {
  String remarkZh = '',
  String remarkEn = '',
  DateTime? time,
  String? statusZh,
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

    test('a placed remark is not repeated at the end', () {
      final BusEta eta = _row(BusCompany.kmb, remarkZh: '預定班次');

      expect(trailingEtaRemark(eta, 'zh'), isNull);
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
