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

    test('a revised timetable is a service change and is pinned', () {
      // 62P and 68X both list 修訂行車時間表 / Frequency Adjustment above their
      // stop housekeeping, and when the buses run is the page's business.
      expect(
        kmbServiceChangeNotices(<ProprietaryNotice>[
          _notice('鯉魚門道(東行)，油塘邨巴士站暫時遷移'),
          _notice('修訂行車時間表'),
          _notice('彩虹道(東行)，四美街巴士站暫時遷移'),
        ]).map((ProprietaryNotice notice) => notice.title),
        <String>['修訂行車時間表'],
      );
      expect(
        kmbServiceChangeNotices(<ProprietaryNotice>[
          _notice('Frequency Adjustment'),
        ]),
        hasLength(1),
      );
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
      String? titleOf(List<ProprietaryNotice> notices) =>
          kmbSectionFareNotice(notices)?.title;

      expect(
        titleOf(<ProprietaryNotice>[
          _notice('平安夜 – 巴士改道安排'),
          _notice('八達通及電子支付分段收費'),
        ]),
        '八達通及電子支付分段收費',
      );
      expect(
        titleOf(<ProprietaryNotice>[
          _notice('Octopus and E-payment Section Fare'),
        ]),
        'Octopus and E-payment Section Fare',
      );
      expect(
        titleOf(<ProprietaryNotice>[
          _notice('平安夜 – 巴士改道安排'),
          _notice('巴士站暫時遷移'),
        ]),
        isNull,
      );
      expect(titleOf(const <ProprietaryNotice>[]), isNull);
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

    test(
      'the fares button is that notice, and the notices tab keeps it out',
      () {
        final List<ProprietaryNotice> notices = <ProprietaryNotice>[
          _notice('平安夜 – 巴士改道安排'),
          _notice('八達通及電子支付分段收費'),
        ];

        expect(kmbSectionFareNotice(notices)?.title, '八達通及電子支付分段收費');
        expect(
          kmbNoticesWithoutFares(
            notices,
          ).map((ProprietaryNotice notice) => notice.title),
          <String>['平安夜 – 巴士改道安排'],
        );
      },
    );

    test('KMB\'s fare list is a fare, and the notices tab keeps it out', () {
      // 96 lists `96 車費詳情` / `Fare Details of Route 96`, route number and all.
      final List<ProprietaryNotice> notices = <ProprietaryNotice>[
        _notice('96 車費詳情'),
        _notice('八達通及電子支付分段收費'),
        _notice('2026 冬至, 平安夜及除夕服務改動(將軍澳區)'),
      ];

      expect(kmbFareDetailsNotice(notices)?.title, '96 車費詳情');
      expect(
        kmbFareDetailsNotice(<ProprietaryNotice>[
          _notice('Fare Details of Route 96'),
        ])?.title,
        'Fare Details of Route 96',
      );
      expect(
        kmbFareDetailsNotice(<ProprietaryNotice>[_notice('八達通及電子支付分段收費')]),
        isNull,
      );
      expect(
        kmbNoticesWithoutFares(
          notices,
        ).map((ProprietaryNotice notice) => notice.title),
        <String>['2026 冬至, 平安夜及除夕服務改動(將軍澳區)'],
      );
    });

    test('the two fare notices are told apart', () {
      // The fares tab shows both, the detail above the section-fare button, so
      // neither may answer for the other.
      const List<ProprietaryNotice> both = <ProprietaryNotice>[
        ProprietaryNotice(title: '96 車費詳情'),
        ProprietaryNotice(title: '八達通及電子支付分段收費'),
      ];
      expect(kmbFareDetailsNotice(both)?.title, '96 車費詳情');
      expect(kmbSectionFareNotice(both)?.title, '八達通及電子支付分段收費');
    });

    test('a route that sells no section fares has no fares button', () {
      expect(
        kmbSectionFareNotice(<ProprietaryNotice>[
          _notice('平安夜 – 巴士改道安排'),
          _notice('使用學校假期時間表'),
        ]),
        isNull,
      );
      expect(
        kmbNoticesWithoutFares(<ProprietaryNotice>[
          _notice('使用學校假期時間表'),
        ]).length,
        1,
      );
    });

    test('NLB says it in the note above its fare table', () {
      // Live NLB route 1 reads this as the whole note.
      expect(nlbSectionFareLine('所有班次均設雙程分段收費'), '所有班次均設雙程分段收費');
      expect(
        nlbSectionFareLine('Two-way sectional fares are available'),
        'Two-way sectional fares are available',
      );
    });

    test('a note with several lines gives the one about the fares', () {
      expect(
        nlbSectionFareLine('a經沙咀懲教所\nT經梅嶼舊墟\n所有班次均設雙程分段收費'),
        '所有班次均設雙程分段收費',
      );
    });

    test('a note about something else says nothing', () {
      expect(nlbSectionFareLine('a經沙咀懲教所\nT經梅嶼舊墟'), isNull);
      expect(nlbSectionFareLine('  '), isNull);
      expect(nlbSectionFareLine(null), isNull);
    });
  });
}
