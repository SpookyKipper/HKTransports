import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/app/license_notices.dart';

const String _separator =
    '--------------------------------------------------------------------------------';

void main() {
  group('notice file', () {
    test('reads a notice file that ends its lines with a carriage return', () {
      // The file maplibre_native ships is CRLF throughout, which is why its own
      // parser throws and the licenses page used to show only that error.
      const String text =
          'Rust standard library\r\n'
          '\r\n'
          'Short version for non-lawyers\r\n'
          '\r\n'
          'The Rust Standard Library is dual-licensed under Apache 2.0.\r\n'
          '$_separator\r\n'
          'http\r\n'
          'intl\r\n'
          '\r\n'
          'Copyright 2013, the Dart project authors.\r\n';

      final List<LicenseEntry> entries = parseNotices(text);

      expect(entries, hasLength(2));
      expect(entries.first.packages, <String>['Rust standard library']);
      expect(
        (entries.first as LicenseEntryWithLineBreaks).text,
        contains('dual-licensed under Apache 2.0'),
      );
      expect(entries.last.packages, <String>['http', 'intl']);
    });

    test('keeps a section that has no blank line', () {
      const String text = 'lonely package\n$_separator\nhttp\n\nMIT\n';

      final List<LicenseEntry> entries = parseNotices(text);

      expect(entries, hasLength(1));
      expect(entries.single.packages, <String>['http']);
    });

    test('an empty file has no entries', () {
      expect(parseNotices('  \n'), isEmpty);
    });

    test('a notice with no licence text is dropped, not handed on empty', () {
      // An empty licence makes the framework's paragraph parser assert, so a
      // section without a body must not reach the registry.
      expect(parseNotices('empty package\n\n'), isEmpty);
    });
  });
}
