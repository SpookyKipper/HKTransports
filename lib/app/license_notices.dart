import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The notice files the app bundle carries.
///
/// `NOTICES` holds every pub package's licence and ships compressed as
/// `NOTICES.Z`; the second file is the notices of the C library that
/// `maplibre_native` bundles, which that package registers itself.
const List<String> _noticeAssets = <String>[
  'NOTICES',
  'packages/maplibre_native/assets/notices/NOTICES',
];

/// Reads the app's notices and hands them to [LicenseRegistry] in a form
/// Material's [LicensePage] can show.
///
/// The page draws `LicenseRegistry`, and one collector that cannot parse its
/// own file takes the whole page down with it: `maplibre_native` splits its
/// notices on `\n\n` and on a line of eighty dashes, while the asset it ships
/// uses `\r\n`, so it throws `FormatException: A notice has no license text`
/// on the first entry and the page shows nothing but that error. The registry
/// is therefore replaced by these entries, read with a parser that accepts
/// either line ending.
Future<void> installLicenseNotices({AssetBundle? bundle}) async {
  final AssetBundle assets = bundle ?? rootBundle;
  final List<LicenseEntry> entries = <LicenseEntry>[];
  for (final String asset in _noticeAssets) {
    entries.addAll(parseNotices(await _readNotices(assets, asset)));
  }
  if (entries.isEmpty) return;
  // The framework's own collector and the broken one both go: the entries
  // above already carry everything they would have contributed.
  // ignore: invalid_use_of_visible_for_testing_member
  LicenseRegistry.reset();
  LicenseRegistry.addLicense(() => Stream<LicenseEntry>.fromIterable(entries));
}

Future<String> _readNotices(AssetBundle bundle, String key) async {
  try {
    final ByteData bytes = await bundle.load('$key.Z');
    final Uint8List compressed = bytes.buffer.asUint8List(
      bytes.offsetInBytes,
      bytes.lengthInBytes,
    );
    return utf8.decode(gzip.decode(compressed), allowMalformed: true);
  } on Object {
    // A bundle without the compressed copy, such as a test's.
    try {
      return await bundle.loadString(key, cache: false);
    } on Object {
      return '';
    }
  }
}

/// The entries of one notice file: the packages, one per line, a blank line,
/// then the licence text, with a line of exactly eighty dashes between entries.
///
/// Both `\r\n` and `\n` end a line, because the file that broke the page uses
/// the former. Only a line of eighty dashes separates entries: a heading inside
/// a licence is underlined with a shorter line, such as `PNG Reference Library
/// License version 2` and its thirty-nine dashes, and splitting on that turned
/// the licence's copyright lines into packages of their own. A section that
/// carries no licence text is dropped rather than handed on as an empty
/// licence.
@visibleForTesting
List<LicenseEntry> parseNotices(String text) {
  if (text.trim().isEmpty) return const <LicenseEntry>[];
  final String normalised = text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  final List<LicenseEntry> entries = <LicenseEntry>[];
  final Iterable<String> sections = normalised.split(
    RegExp(r'^-{80}$', multiLine: true),
  );
  for (final String section in sections) {
    final String entry = section.trim();
    if (entry.isEmpty) continue;
    final int split = entry.indexOf('\n\n');
    final List<String> packages;
    final String body;
    if (split < 0) {
      // A section the writer did not separate from its text. Keep the first
      // line as the name rather than losing the whole notice.
      final List<String> lines = entry.split('\n');
      packages = <String>[lines.first.trim()];
      body = lines.skip(1).join('\n').trim();
    } else {
      packages = entry
          .substring(0, split)
          .split('\n')
          .map((String line) => line.trim())
          .where((String line) => line.isNotEmpty)
          .toList(growable: false);
      body = entry.substring(split + 2).trim();
    }
    if (packages.isEmpty || body.isEmpty) continue;
    entries.add(LicenseEntryWithLineBreaks(packages, body));
  }
  return entries;
}
