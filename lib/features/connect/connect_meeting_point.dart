import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:looper_player/core/services/storage/local_json_store.dart';
import 'package:looper_player/core/utils/logger_helper.dart';
import 'package:looper_player/features/library/domain/models/models.dart';

/// Where two paired phones find each other again after both changed network,
/// or when neither network lets the other one call in.
///
/// Each phone of a pair has one slot in a small online database that only the
/// two of them can name or read. Both leave a note there while the other is
/// missing. Once both are there, the usual signed relink request and its reply
/// go through the slots, and the phones call each other at once. Music and
/// chat never pass through it.
///
/// Built around the database's free plan: only 100 phones may listen at once,
/// but plain requests don't count, so phones look at set times instead. What
/// is left to spend is 10 GB of downloads a month, mostly TLS handshakes
/// (3.5 KB each).
class ConnectMeetingPoint {
  ConnectMeetingPoint({
    required this.call,
    required this.answer,
    required this.endpoints,
    required this.onEndpoints,
    Uri? base,
    this.pace = 1,
  }) : base = base ?? Uri.parse(_database);

  /// From env.json, so it stays out of git. Empty in a build without it.
  static const _database = String.fromEnvironment('CONNECT_MEETING_URL');
  static const _enabledKey = 'connect_meeting_point_v1';

  final Uri base;

  bool get isAvailable => base.hasAuthority;

  /// Below 1 only in tests, to wait less.
  final double pace;

  /// Makes a relink request for a phone, hands it to `exchange`, and links
  /// with the reply that returns. True once linked.
  final Future<bool> Function(
    TrustedDevice device,
    Future<String?> Function(String request) exchange,
  )
  call;

  /// Checks the other phone's relink request and gives the reply.
  final Future<String?> Function(String request) answer;

  /// Where this phone's listener is now.
  final Future<List<String>> Function() endpoints;
  final void Function(String deviceId, List<String> endpoints) onEndpoints;

  /// Off until the user turns it on: the app promises that.
  final ValueNotifier<bool> enabled = ValueNotifier(false);

  /// The user said yes or no; before that they are asked once.
  // True until loaded, so nobody is asked again before that.
  bool isAnswered = true;

  // The other phone may be at the slow pace, one look in 5 minutes: looking
  // often for longer than that is sure to meet it.
  static const _eager = Duration(minutes: 6);
  static const _eagerEvery = Duration(seconds: 20);
  static const _slowEvery = Duration(minutes: 5);
  static const _rareAfter = Duration(hours: 24);
  static const _rareEvery = Duration(hours: 1);

  /// How far ahead [tick] plans; it must run at least this often.
  static const tickEvery = Duration(seconds: 15);

  /// A note this young means its phone is there right now.
  static const _fresh = Duration(seconds: 30);
  static const _maxNote = 8000;

  /// About 100 phones could use this up every day of the month for free.
  // ponytail: an estimate kept in memory; a restart starts it over.
  static const _maxBytesPerDay = 3 * 1000 * 1000;

  static final _cipher = AesGcm.with256bits();
  final Random _random = Random.secure();

  final Map<String, DateTime> _missingSince = {};
  final Map<String, DateTime> _eagerSince = {};
  final Map<String, DateTime> _next = {};
  final Map<String, Future<bool>> _looking = {};

  /// Requests already answered, by the time the database gave them.
  final Map<String, int> _answered = {};
  HttpClient? _client;
  int _round = 0;
  int _day = 0;
  int _bytes = 0;
  DateTime _lastRequest = DateTime(0);
  DateTime _pausedUntil = DateTime(0);

  /// The database's clock minus this phone's: phones that look at set times
  /// must agree on the time.
  Duration _clockOffset = Duration.zero;

  Future<void> load() async {
    final saved = await LocalJsonStore.read(_enabledKey);
    isAnswered = saved is bool;
    enabled.value = saved == true;
  }

  Future<void> setEnabled(bool value) async {
    isAnswered = true;
    enabled.value = value;
    if (!value) stop();
    await LocalJsonStore.write(_enabledKey, value);
  }

  void stop() {
    _round++;
    _client?.close(force: true);
    _client = null;
    _missingSince.clear();
    _eagerSince.clear();
    _next.clear();
  }

  /// Something changed (network, app opened): look often again for a while.
  void wake([String? id]) {
    if (id == null) {
      _eagerSince.clear();
      _next.clear();
    } else {
      _eagerSince.remove(id);
      _next.remove(id);
    }
  }

  /// [id] is linked: nothing to look for.
  void found(String id) {
    _missingSince.remove(id);
    wake(id);
  }

  /// Called every [tickEvery] for each missing phone; looks when it's time.
  void tick(TrustedDevice device, {required bool Function() stillMissing}) {
    final id = device.deviceId;
    if (!isAvailable || !enabled.value || _looking.containsKey(id)) return;
    final now = DateTime.now();
    if (now.isBefore(_pausedUntil) || _isSpent(now)) return;
    final due = _next[id] ?? now;
    if (due.difference(now) > tickEvery) return;
    final round = _round;
    unawaited(
      _look(device, () async {
        // On the dot: two phones at the slow pace meet only then.
        if (due.isAfter(now)) await Future<void>.delayed(due.difference(now));
        return round == _round && stillMissing();
      }),
    );
  }

  /// The user's "Reconnect": looks right now. True once linked.
  Future<bool> reach(TrustedDevice device) async {
    if (!isAvailable || !enabled.value) return false;
    wake(device.deviceId);
    _pausedUntil = DateTime(0);
    return await _looking[device.deviceId] == true ||
        await _look(device, () async => true);
  }

  Future<bool> _look(TrustedDevice device, Future<bool> Function() ready) {
    final id = device.deviceId;
    return _looking[id] ??= () async {
      try {
        if (!await ready()) return false;
        final now = DateTime.now();
        final missing = _missingSince.putIfAbsent(id, () => now);
        final eager = _eagerSince.putIfAbsent(id, () => now);
        _next[id] = nextLook(
          now: now,
          clockOffset: _clockOffset,
          missingFor: now.difference(missing),
          eagerFor: now.difference(eager),
          spread: _spread(device),
        );
        return await _meet(device);
      } catch (error) {
        LoggerHelper.write('Connect meeting point', error);
        return false;
      } finally {
        unawaited(_looking.remove(id));
      }
    }();
  }

  /// When to look again. At the slow pace both phones look at the same
  /// moments, [spread] apart from other pairs.
  @visibleForTesting
  static DateTime nextLook({
    required DateTime now,
    required Duration missingFor,
    required Duration eagerFor,
    Duration clockOffset = Duration.zero,
    int spread = 0,
  }) {
    DateTime mark(Duration every) {
      final length = every.inMilliseconds;
      final shared =
          now.millisecondsSinceEpoch + clockOffset.inMilliseconds - spread;
      return now.add(Duration(milliseconds: length - shared % length));
    }

    final slow = mark(missingFor < _rareAfter ? _slowEvery : _rareEvery);
    if (eagerFor >= _eager) return slow;
    final soon = now.add(_eagerEvery);
    return soon.isBefore(slow) ? soon : slow;
  }

  List<int> _derive(TrustedDevice device, String what) => crypto.Hmac(
    crypto.sha256,
    base64Decode(device.sharedSecretBase64),
  ).convert(utf8.encode('looper-meet-v1|$what')).bytes;

  int _spread(TrustedDevice device) {
    final bytes = _derive(device, 'spread');
    return (bytes[0] << 16 | bytes[1] << 8 | bytes[2]) %
        _slowEvery.inMilliseconds;
  }

  /// Each phone writes only its own slot. The name says nothing without the
  /// pair's secret.
  @visibleForTesting
  String slotOf(TrustedDevice device, String writer) =>
      base64Url.encode(_derive(device, 'slot|$writer')).replaceAll('=', '');

  Future<void> _wait(double seconds) =>
      Future.delayed(Duration(milliseconds: (seconds * 1000 * pace).round()));

  Future<bool> _meet(TrustedDevice device) async {
    final round = _round;
    final id = device.deviceId;
    final me = localId!;
    // Whoever has the lower id calls, so they never both call.
    final calls = me.compareTo(id) < 0;
    final where = await endpoints();
    await _put(device, me, {'k': 'here', 'e': where});
    final clock = Stopwatch()..start();
    var limit = 15.0;
    var met = false;
    for (var i = 0; clock.elapsedMilliseconds < limit * 1000 * pace; i++) {
      await _wait(
        met
            ? 2
            : i == 0
            ? 1
            : 5,
      );
      if (round != _round) return false;
      final note = await _get(device, id);
      if (note == null || !note.isFresh) continue;
      if (!met) {
        met = true;
        limit = clock.elapsedMilliseconds / 1000 / pace + 45;
        LoggerHelper.record('Connect meeting point: the other phone is there');
        final e = note.data['e'];
        if (e is List) onEndpoints(id, e.whereType<String>().toList());
      }
      if (calls) {
        final linked = await call(device, (request) async {
          await _put(device, me, {'k': 'call', 'b': request});
          for (var tries = 0; tries < 20; tries++) {
            await _wait(2);
            if (round != _round) return null;
            final reply = await _get(device, id);
            if (reply?.data['k'] == 'reply' &&
                reply!.data['to'] == _digest(request)) {
              return reply.data['b'] as String?;
            }
          }
          LoggerHelper.record('Connect meeting point: no reply came');
          return null;
        });
        LoggerHelper.record(
          'Connect meeting point: ${linked ? 'linked' : 'could not link'}',
        );
        // Nothing stays behind once it did its job.
        if (linked) {
          await Future.wait([
            for (final writer in [me, id])
              _request('DELETE', slotOf(device, writer)),
          ]);
        }
        return linked;
      }
      final request = note.data['b'];
      if (note.data['k'] != 'call' ||
          request is! String ||
          _answered[id] == note.at) {
        continue;
      }
      _answered[id] = note.at;
      final reply = await answer(request);
      LoggerHelper.record(
        'Connect meeting point: call ${reply == null ? 'refused' : 'answered'}',
      );
      if (reply == null) return false;
      await _put(device, me, {
        'k': 'reply',
        'to': _digest(request),
        'b': reply,
      });
      // The caller takes it from here; the link opens in a moment.
      for (var i = 0; i < 40 && round == _round; i++) {
        if (isLinked?.call(id) ?? false) return true;
        await _wait(1);
      }
      return false;
    }
    return false;
  }

  /// This phone's id, and whether a phone is linked; set by the owner before
  /// the first look.
  String? localId;
  bool Function(String deviceId)? isLinked;

  static String _digest(String text) =>
      base64Url.encode(crypto.sha256.convert(utf8.encode(text)).bytes);

  Future<void> _put(TrustedDevice device, String writer, Object note) async {
    final slot = slotOf(device, writer);
    final box = await _cipher.encrypt(
      utf8.encode(jsonEncode(note)),
      secretKey: SecretKey(_derive(device, 'key')),
      nonce: List.generate(12, (_) => _random.nextInt(256)),
      // A note copied into the other slot doesn't open there.
      aad: utf8.encode(slot),
    );
    final text = base64Encode(box.concatenation());
    if (text.length > _maxNote) throw StateError('Note too long');
    await _request('PUT', slot, {
      'm': text,
      't': {'.sv': 'timestamp'},
    });
  }

  Future<ConnectMeetingNote?> _get(TrustedDevice device, String writer) async {
    final slot = slotOf(device, writer);
    final (:body, :now) = await _request('GET', slot);
    final json = jsonDecode(body);
    if (json is! Map) return null;
    final (text, at) = (json['m'], json['t']);
    if (text is! String || at is! int) return null;
    try {
      final clear = await _cipher.decrypt(
        SecretBox.fromConcatenation(
          base64Decode(text),
          nonceLength: 12,
          macLength: 16,
        ),
        secretKey: SecretKey(_derive(device, 'key')),
        aad: utf8.encode(slot),
      );
      return ConnectMeetingNote(
        jsonDecode(utf8.decode(clear)) as Map,
        at,
        // Both times are the database's own, so phone clocks don't matter.
        isFresh: now.millisecondsSinceEpoch - at < _fresh.inMilliseconds,
      );
    } catch (_) {
      return null; // Not written with this pair's key.
    }
  }

  bool _isSpent(DateTime now) {
    final day = now.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
    if (day != _day) {
      _day = day;
      _bytes = 0;
    }
    return _bytes >= _maxBytesPerDay;
  }

  Future<({String body, DateTime now})> _request(
    String method,
    String slot, [
    Object? data,
  ]) async {
    final started = DateTime.now();
    // A new connection costs a handshake; one used lately is still open.
    _bytes += started.difference(_lastRequest).inSeconds > 50 ? 4500 : 800;
    _lastRequest = started;
    final client = _client ??= HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..idleTimeout = const Duration(seconds: 50)
      ..userAgent = null;
    return () async {
      final request = await client.openUrl(
        method,
        base.replace(
          path: '/meet/$slot.json',
          queryParameters: {
            ...base.queryParameters,
            if (data != null) 'print': 'silent',
          },
        ),
      );
      if (data != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(data));
      }
      final response = await request.close();
      final body = await utf8.decoder.bind(response).join();
      _bytes += body.length;
      if (response.statusCode >= 300) {
        // The free quota is used up, or the rules changed: leave it alone.
        _pausedUntil = DateTime.now().add(const Duration(hours: 1));
        throw HttpException('Meeting point said ${response.statusCode}');
      }
      final now = response.headers.date ?? DateTime.now().toUtc();
      _clockOffset = now.difference(DateTime.now());
      return (body: body, now: now);
    }().timeout(const Duration(seconds: 15));
  }
}

class ConnectMeetingNote {
  const ConnectMeetingNote(this.data, this.at, {required this.isFresh});

  final Map<dynamic, dynamic> data;
  final int at;
  final bool isFresh;
}
