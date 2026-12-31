import 'dart:io';

import 'package:flutter/services.dart';

/// One installed GmsCore build (Android only).
class MicrogProvider {
  const MicrogProvider(
    this.package, {
    required this.name,
    this.version,
    this.accountType,
  });

  final String package;
  final String name;
  final String? version;

  /// Null when the app registers no account authenticator.
  final String? accountType;

  /// A GmsCore that can hand Looper a YouTube token.
  bool get usable => accountType != null;
}

/// The GmsCore builds found, in the order Looper prefers them.
class MicrogInfo {
  const MicrogInfo([this.providers = const [], this.playServices = false]);

  factory MicrogInfo.fromMap(Map<Object?, Object?>? map) => MicrogInfo([
    for (final p in (map?['providers'] as List?) ?? const [])
      if (p case {'package': final String package})
        MicrogProvider(
          package,
          name: p['name'] as String? ?? package,
          version: p['version'] as String?,
          accountType: p['accountType'] as String?,
        ),
  ], map?['playServices'] == true);

  final List<MicrogProvider> providers;

  /// Google's own Play Services, which cannot sign Looper in.
  final bool playServices;

  Iterable<MicrogProvider> get usable => providers.where((p) => p.usable);
}

/// The `com.looper.music/microg` channel (MicrogAuth.kt). Never logs
/// tokens or cookies.
abstract final class MicrogPlatform {
  static const _channel = MethodChannel('com.looper.music/microg');
  static const _secretChannel = MethodChannel('com.looper.music/secret_box');

  /// A one-time link that signs a browser into Google and lands on YouTube
  /// Music. Bearer tokens are refused by music.youtube.com's web API (HTTP
  /// 400 on a live test, November 2026), so microG sign-in ends in cookies.
  static const _weblogin =
      'weblogin:service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F';

  static Future<MicrogInfo> detect() async {
    if (!Platform.isAndroid) return const MicrogInfo();
    try {
      return MicrogInfo.fromMap(await _channel.invokeMapMethod('detect'));
    } on PlatformException {
      return const MicrogInfo();
    } on MissingPluginException {
      return const MicrogInfo();
    }
  }

  /// The system account picker for [type]; null when cancelled.
  static Future<String?> chooseAccount(String type) =>
      _channel.invokeMethod<String>('chooseAccount', {'type': type});

  /// A web sign-in link for the account. GmsCore may first show its own
  /// approval dialogs, unless [silent], which fails instead.
  static Future<String> webloginUrl(
    String name,
    String type, {
    bool silent = false,
  }) async {
    final r = await _channel.invokeMapMethod<String, Object?>('token', {
      'name': name,
      'type': type,
      'scope': _weblogin,
      'silent': silent,
    });
    final url = r?['token'];
    if (url is String && url.startsWith('https://')) return url;
    throw MicrogException('${r?['error'] ?? 'GmsCore gave no sign-in link'}');
  }

  /// The WebView cookie store's `Cookie` header for [url].
  static Future<String?> webCookies(String url) =>
      _channel.invokeMethod<String>('webCookies', {'url': url});

  static Future<void> clearWebCookies() async {
    if (Platform.isAndroid) await _channel.invokeMethod('clearWebCookies');
  }

  /// Android Keystore AES-GCM.
  static Future<String> seal(String text) async =>
      (await _secretChannel.invokeMethod<String>('seal', {'text': text}))!;

  /// Null when the key is gone; the session is then lost.
  static Future<String?> open(String text) =>
      _secretChannel.invokeMethod<String>('open', {'text': text});
}

class MicrogException implements Exception {
  MicrogException(this.message);
  final String message;
  @override
  String toString() => message;
}
