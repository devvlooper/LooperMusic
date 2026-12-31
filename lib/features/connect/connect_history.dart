import 'package:flutter/foundation.dart';
import 'package:looper_player/core/services/storage/db_service.dart';
import 'package:looper_player/core/services/storage/local_json_store.dart';

import 'connect_playback_protocol.dart';

/// The songs played together with each paired device ("Both"), for the chips
/// in History. This phone writes down what it played itself; nothing is asked
/// from or sent to the other device.
class ConnectHistory extends ChangeNotifier {
  static const _storageKey = 'connect_device_history_v1';
  static const maxSongs = 200;

  final Map<String, List<ConnectTrackDescriptor>> _songs = {};

  /// When each was last played together, by device and track. Missing for
  /// songs from before this was kept.
  final Map<String, Map<String, DateTime>> _playedAt = {};
  Future<void>? _loading;
  String? _lastPlayed;

  Future<void> load() => _loading ??= () async {
    final stored = await LocalJsonStore.read(_storageKey);
    if (stored is! Map) return;
    for (final MapEntry(:key, :value) in stored.entries) {
      if (key is! String) continue;
      _songs[key] = _read(value);
      _playedAt[key] = {
        if (value is List)
          for (final entry in value)
            if (entry case {'trackKey': String track, 'playedAt': int at})
              track: DateTime.fromMillisecondsSinceEpoch(at),
      };
    }
  }();

  /// Newest first.
  List<ConnectTrackDescriptor> songsOf(String deviceId) =>
      _songs[deviceId] ?? const [];

  DateTime? playedAt(String deviceId, String trackKey) =>
      _playedAt[deviceId]?[trackKey];

  /// [song] is playing here and on [deviceIds]. Called with every position
  /// tick, so the same song on the same devices returns at once.
  Future<void> played(Song song, Set<String> deviceIds) async {
    final now = '${song.path}|${(deviceIds.toList()..sort()).join('|')}';
    if (now == _lastPlayed) return;
    _lastPlayed = now;
    if (deviceIds.isEmpty) return;
    final track = ConnectTrackDescriptor.fromSong(song);
    await load();
    for (final id in deviceIds) {
      final songs = _songs[id] ??= [];
      songs
        ..removeWhere((t) => t.trackKey == track.trackKey)
        ..insert(0, track);
      final at = _playedAt[id] ??= {};
      at[track.trackKey] = DateTime.now();
      if (songs.length > maxSongs) at.remove(songs.removeLast().trackKey);
    }
    notifyListeners();
    await _save();
  }

  Future<void> forget(String deviceId) async {
    await load();
    _playedAt.remove(deviceId);
    if (_songs.remove(deviceId) != null) await _save();
    notifyListeners();
  }

  static List<ConnectTrackDescriptor> _read(Object? value) {
    final songs = <ConnectTrackDescriptor>[];
    if (value is! List) return songs;
    for (final entry in value) {
      try {
        songs.add(ConnectTrackDescriptor.fromJson(entry));
      } on FormatException {
        // One bad entry doesn't cost the rest.
      }
    }
    return songs;
  }

  Future<void> _save() => LocalJsonStore.write(_storageKey, {
    for (final MapEntry(:key, :value) in _songs.entries)
      key: [
        for (final track in value)
          {
            ...track.toJson(),
            'playedAt': ?playedAt(key, track.trackKey)?.millisecondsSinceEpoch,
          },
      ],
  });
}
