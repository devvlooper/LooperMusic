import 'dart:convert';

import 'package:looper_player/core/services/storage/local_json_store.dart';
import 'package:looper_player/core/utils/logger_helper.dart';

/// The changelog compiled into a local build:
/// `flutter build apk ... --dart-define=BUILD_CHANGELOG=$(base64 -w0 notes.md)`
/// or `./release.sh android --build --changelog notes.md`.
/// Store and GitHub releases are built without it.
///
/// base64 because the Dart compiler rejects a define with line breaks in it.
class BuildChangelog {
  BuildChangelog._();

  static const _encoded = String.fromEnvironment('BUILD_CHANGELOG');
  static const _seenKey = 'build_changelog_seen_v1';

  /// The notes, the first time a build with this text runs; null otherwise.
  static Future<String?> takeUnseen({String encoded = _encoded}) async {
    if (encoded.isEmpty) return null;
    final String text;
    try {
      text = utf8.decode(base64.decode(encoded)).trim();
    } on FormatException catch (e) {
      LoggerHelper.write('BUILD_CHANGELOG is not base64 text', e);
      return null;
    }
    if (text.isEmpty || await LocalJsonStore.read(_seenKey) == text) {
      return null;
    }
    await LocalJsonStore.write(_seenKey, text);
    return text;
  }
}
