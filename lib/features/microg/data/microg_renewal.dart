import 'dart:async';

import 'package:looper_player/features/microg/data/microg_platform.dart';
import 'package:looper_player/features/microg/domain/auth_session.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Fresh cookies for a microG session with no UI: a new weblogin link, loaded
/// in a WebView that is never shown.
abstract final class MicrogRenewal {
  static const userAgent =
      'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
  static const _home = 'https://music.youtube.com';

  /// Null (or a throw) when GmsCore wants approval or the link signs nobody in.
  static Future<AuthSession?> renew(AuthSession old) async {
    final account = old.microgAccount;
    if (account == null) return null;
    // Sessions saved before the package was stored take the preferred one.
    final provider = (await MicrogPlatform.detect()).usable
        .where(
          (p) => old.microgPackage == null || p.package == old.microgPackage,
        )
        .firstOrNull;
    if (provider == null) return null;
    final url = await MicrogPlatform.webloginUrl(
      account,
      provider.accountType!,
      silent: true,
    );
    // The refused cookies must not be read back as the new ones.
    await MicrogPlatform.clearWebCookies();

    final done = Completer<AuthSession?>();
    final web = WebViewController();
    await web.setJavaScriptMode(JavaScriptMode.unrestricted);
    await web.setUserAgent(userAgent);
    await web.setNavigationDelegate(
      NavigationDelegate(
        onPageFinished: (page) async {
          if (Uri.tryParse(page)?.host != Uri.parse(_home).host) return;
          final session = AuthSession.fromCookieHeader(
            await MicrogPlatform.webCookies(_home) ?? '',
            microgAccount: account,
            microgPackage: provider.package,
          );
          if (session != null && !done.isCompleted) done.complete(session);
        },
      ),
    );
    await web.loadRequest(Uri.parse(url));
    return done.future.timeout(
      const Duration(seconds: 30),
      onTimeout: () => null,
    );
  }
}
