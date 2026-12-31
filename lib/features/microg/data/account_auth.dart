import 'package:looper_player/features/online/data/online_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:looper_player/core/utils/logger_helper.dart';
import 'package:looper_player/features/microg/data/microg_renewal.dart';
import 'package:looper_player/features/microg/domain/auth_session.dart';
import 'package:looper_player/features/microg/data/auth_store.dart';
import 'package:looper_player/features/microg/data/microg_platform.dart';
import 'package:looper_player/features/microg/data/sapisid_hasher.dart';
import 'package:looper_player/features/microg/domain/auth_state.dart';

/// The signed-in Google account that signs every music.youtube.com call
/// (InnerTube.music). Streams (`/player`) never use it.
class AccountAuth {
  AccountAuth._();
  static final instance = AccountAuth._();

  final state = ValueNotifier<AuthState>(const AuthState.signedOut());

  bool get signedIn => state.value.status == AuthStatus.signedIn;

  bool _restoringState = false;

  /// True only while [restore] is applying the saved session from disk, so
  /// listeners can tell a cold-start restore apart from a new sign-in.
  bool get isRestoring => _restoringState;

  AuthSession? _session;
  Future<void>? _restoring;

  /// Loads the saved session once.
  Future<void> restore() => _restoring ??= () async {
    final saved = await AuthStore.load();
    if (saved == null || _session != null) return;
    if (state.value.status != AuthStatus.signedOut) return;
    _session = saved;
    _restoringState = true;
    try {
      state.value = AuthState(AuthStatus.signedIn, session: saved);
    } finally {
      _restoringState = false;
    }
  }();

  /// Headers that sign a music.youtube.com call; empty when signed out.
  Future<Map<String, String>> headers() async {
    await restore();
    final s = _session;
    if (s == null || !OnlineSettingsNotifier.current.useAccount) {
      return const {};
    }
    return {
      'Cookie': s.cookie,
      'Authorization': SapisidHasher.generateHeader(s.sapisid!),
      'X-Goog-AuthUser': '0',
    };
  }

  /// Replaced in tests.
  Future<AuthSession?> Function(AuthSession) renewer = MicrogRenewal.renew;

  Future<bool>? _recovering;
  DateTime? _renewedAt;

  /// After a 401 on a request signed with [usedCookie]; true means retry. A
  /// microG session is renewed without any dialog. Otherwise, or when that
  /// fails, the session expires and the user signs in again.
  Future<bool> recover(String? usedCookie) {
    final s = _session;
    if (s == null) return Future.value(false);
    // A late 401 from before a renewal: the current cookie is already newer.
    if (usedCookie != s.cookie) return Future.value(true);
    return _recovering ??= _recover(s).whenComplete(() => _recovering = null);
  }

  Future<bool> _recover(AuthSession s) async {
    final last = _renewedAt;
    // A fresh cookie refused again would otherwise renew forever.
    final justRenewed =
        last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 10);
    if (signedIn && s.microgAccount != null && !justRenewed) {
      try {
        final fresh = await renewer(s);
        if (_session != s) return false; // signed out or replaced meanwhile
        if (fresh != null) {
          _renewedAt = DateTime.now();
          await commit(fresh.withName(s.displayName));
          return true;
        }
      } catch (e) {
        LoggerHelper.write('microG renewal failed: ${e.runtimeType}');
      }
    }
    if (_session != s) return false;
    _session = null;
    state.value = AuthState(AuthStatus.expired, session: s);
    return false;
  }

  /// Signs requests with [session] without saving it, so sign-in can check
  /// that YouTube accepts it.
  void trial(AuthSession session) {
    _restoring ??= Future.value();
    _session = session;
    state.value = AuthState(AuthStatus.authenticating, session: session);
  }

  Future<void> commit(AuthSession session) async {
    await AuthStore.save(session);
    _session = session;
    state.value = AuthState(AuthStatus.signedIn, session: session);
  }

  /// A failed sign-in: go back to the saved session, if any.
  Future<void> abort(String? error) async {
    final saved = await AuthStore.load();
    _session = saved;
    state.value = saved == null
        ? AuthState(AuthStatus.signedOut, error: error)
        : AuthState(AuthStatus.signedIn, session: saved, error: error);
  }

  Future<void> signOut() async {
    _session = null;
    await AuthStore.clear();
    try {
      await MicrogPlatform.clearWebCookies();
    } catch (_) {}
    state.value = const AuthState.signedOut();
  }
}
