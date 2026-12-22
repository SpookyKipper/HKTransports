import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/notice/notice_service.dart';

AppNotice notice({
  String id = 'notice',
  bool isShown = true,
  double probability = 1,
  DateTime? startDate,
  DateTime? endDate,
}) {
  return AppNotice(
    id: id,
    icon: 'info',
    contentZh: const <String>['通告'],
    contentEn: const <String>['Notice'],
    linkZh: '',
    linkEn: '',
    url: '',
    startDate: startDate,
    endDate: endDate,
    probability: probability,
    isShown: isShown,
  );
}

void main() {
  final DateTime now = DateTime.utc(2026, 12, 22, 12);

  test('a notice the feed publishes outright is listed', () {
    expect(noticeIsPublished(notice(), now), isTrue);
  });

  test('a notice that is only sometimes wanted is not listed at all', () {
    // The live feed marks 遇到或見到非禮、偷拍 with `probability: 0.5`, so the
    // roll it used to take showed it on about half of launches and never on the
    // other half.
    expect(noticeIsPublished(notice(probability: 0.5), now), isFalse);
    expect(noticeIsPublished(notice(probability: 0), now), isFalse);
    expect(noticeIsPublished(notice(probability: 0.99), now), isFalse);
  });

  test('the feed withdraws a notice with isShown or with its dates', () {
    expect(noticeIsPublished(notice(isShown: false), now), isFalse);
    expect(
      noticeIsPublished(
        notice(startDate: now.add(const Duration(days: 1))),
        now,
      ),
      isFalse,
    );
    expect(
      noticeIsPublished(
        notice(endDate: now.subtract(const Duration(days: 1))),
        now,
      ),
      isFalse,
    );
    expect(
      noticeIsPublished(
        notice(
          startDate: now.subtract(const Duration(days: 1)),
          endDate: now.add(const Duration(days: 1)),
        ),
        now,
      ),
      isTrue,
    );
  });

  test('a feed that omits probability means every time', () {
    final AppNotice parsed = AppNotice.fromJson(<String, dynamic>{
      'id': 'notice',
      'content': <String, dynamic>{
        'zh': <String>['通告'],
        'en': <String>['Notice'],
      },
      'startDate': '2026-12-22T00:00:00.000Z',
      'endDate': '2099-12-31T15:59:59.000Z',
    });
    expect(parsed.probability, 1);
    expect(noticeIsPublished(parsed, now), isTrue);
  });
}
