import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/app/app_update.dart';

void main() {
  test('reads the newest release note', () {
    final AppReleaseNotes? notes = appReleaseNotesFromJson(<String, dynamic>{
      'name': '0.1.4 BETA',
      'tag_name': 'v0.1.4',
      'prerelease': false,
      'draft': false,
      'body': '- Add flavors\r\n- Fix download\r\n',
    });
    expect(notes, isNotNull);
    expect(notes!.version, '0.1.4 BETA');
    expect(notes.body, '- Add flavors\n- Fix download');
  });

  test('skips pre releases and drafts', () {
    expect(
      appReleaseNotesFromJson(<String, dynamic>{
        'body': 'next',
        'prerelease': true,
      }),
      isNull,
    );
    expect(
      appReleaseNotesFromJson(<String, dynamic>{'body': 'soon', 'draft': true}),
      isNull,
    );
  });

  test('a release with nothing to say is no note', () {
    expect(appReleaseNotesFromJson(<String, dynamic>{'body': '  '}), isNull);
    expect(appReleaseNotesFromJson(<String, dynamic>{}), isNull);
    expect(appReleaseNotesFromJson(null), isNull);
    expect(appReleaseNotesFromJson(<Object>[]), isNull);
  });

  test('falls back to the tag when the release has no name', () {
    final AppReleaseNotes? notes = appReleaseNotesFromJson(<String, dynamic>{
      'tag_name': 'v0.2.0',
      'body': 'notes',
    });
    expect(notes!.version, 'v0.2.0');
  });
}
