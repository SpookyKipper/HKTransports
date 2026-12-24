import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/notice/citybus_remarks_service.dart';
import 'package:hktransports/bus/notice/proprietary_notice_service.dart';
import 'package:hktransports/bus/notice/route_notice_rules.dart';

ProprietaryNotice _notice(String title) =>
    ProprietaryNotice(title: title, url: Uri.parse('https://search.kmb.hk/x'));

CitybusRemarkLine _line(String text) =>
    CitybusRemarkLine(<CitybusRemarkRun>[CitybusRemarkRun(text: text)]);

void main() {
  group('KMB service change notices', () {
    test('a diversion and a timetable change are pinned', () {
      final List<ProprietaryNotice> notices = <ProprietaryNotice>[
        _notice('平安夜 - 巴士改道安排'),
        _notice('竹園道(東行)，竹園南邨榮園樓巴士站暫時遷移'),
        _notice('2026 冬至, 平安夜及除夕服務改動(將軍澳區)'),
        _notice('使用學校假期時間表'),
      ];

      final List<ProprietaryNotice> pinned = kmbServiceChangeNotices(notices);

      expect(pinned.map((ProprietaryNotice notice) => notice.title), <String>[
        '平安夜 - 巴士改道安排',
        '2026 冬至, 平安夜及除夕服務改動(將軍澳區)',
      ]);
    });

    test('a stop relocation is not a service change', () {
      final List<ProprietaryNotice> notices = <ProprietaryNotice>[
        _notice('太子道西巴士站(往洗衣街方向)站暫時遷移'),
        _notice('維園正門巴士站 香港工展會 – 巴士站臨時安排'),
        _notice('新增龍庭里(往黃大仙方向)巴士站'),
        _notice('13:49 皇后大道中交通意外'),
        _notice('九巴班次時間表'),
      ];

      expect(kmbServiceChangeNotices(notices), isEmpty);
    });

    test('the English titles match too', () {
      final List<ProprietaryNotice> notices = <ProprietaryNotice>[
        _notice('Temporary Diversion on Christmas Eve'),
        _notice(
          'Service Adjustments for Winter Solstice, Christmas Eve and New Y',
        ),
        _notice('Bus Stop Temporary Relocation'),
      ];

      expect(kmbServiceChangeNotices(notices), hasLength(2));
    });
  });

  group('section fare notices', () {
    test('KMB announces section fares by its own title', () {
      expect(
        kmbAnnouncesSectionFare(<ProprietaryNotice>[
          _notice('平安夜 – 巴士改道安排'),
          _notice('八達通及電子支付分段收費'),
        ]),
        isTrue,
      );
      expect(
        kmbAnnouncesSectionFare(<ProprietaryNotice>[
          _notice('Octopus and E-payment Section Fare'),
        ]),
        isTrue,
      );
      expect(
        kmbAnnouncesSectionFare(<ProprietaryNotice>[
          _notice('平安夜 – 巴士改道安排'),
          _notice('巴士站暫時遷移'),
        ]),
        isFalse,
      );
      expect(kmbAnnouncesSectionFare(const <ProprietaryNotice>[]), isFalse);
    });

    test('Citybus heads section fares inside its remarks', () {
      expect(
        citybusAnnouncesSectionFare(<CitybusRemarkLine>[
          _line('車費備註'),
          _line('短途分段收費'),
          _line('由蘇屋往將軍澳工業邨'),
        ]),
        isTrue,
      );
      expect(
        citybusAnnouncesSectionFare(<CitybusRemarkLine>[
          _line('Short-haul Section Fare'),
        ]),
        isTrue,
      );
      expect(
        citybusAnnouncesSectionFare(<CitybusRemarkLine>[
          _line('車費備註'),
          _line('成人收費'),
          _line('巴士轉乘計劃'),
        ]),
        isFalse,
      );
      expect(citybusAnnouncesSectionFare(null), isFalse);
    });
  });
}
