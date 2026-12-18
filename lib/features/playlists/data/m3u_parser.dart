import 'package:looper_player/features/library/domain/models/models.dart';

/// One track line of an M3U playlist, with the `#EXTINF` artist/title that
/// preceded it when the playlist is an extended one.
class M3uEntry {
  final String path;
  final String? title;
  final String? artist;
  final String? albumArtist;
  final String? album;
  final int? durationMs;

  const M3uEntry({
    required this.path,
    this.title,
    this.artist,
    this.albumArtist,
    this.album,
    this.durationMs,
  });
}

/// Reads `.m3u` / `.m3u8` playlists, plain or extended (`#EXTM3U`). Network
/// entries remain skipped unless [includeStreams] is enabled for online import.
class M3uParser {
  /// Entries of [content] in playlist order. Comments are skipped; network
  /// streams are included only when requested.
  static List<M3uEntry> parse(String content, {bool includeStreams = false}) {
    final entries = <M3uEntry>[];
    String? title;
    String? artist;
    int? durationMs;

    for (var line in content.split(RegExp(r'\r\n|\r|\n'))) {
      line = line.replaceAll('\uFEFF', '').trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#')) {
        if (line.toUpperCase().startsWith('#EXTINF:')) {
          // #EXTINF:<seconds>[ attributes],<Artist - Title>
          final comma = line.indexOf(',');
          final duration = RegExp(
            r'^#EXTINF:([+-]?\d+(?:\.\d+)?)',
          ).firstMatch(line);
          final seconds = duration == null
              ? null
              : double.tryParse(duration.group(1)!);
          durationMs = seconds == null || seconds < 0
              ? null
              : (seconds * 1000).round();
          final info = comma == -1 ? '' : line.substring(comma + 1).trim();
          final dash = info.indexOf(' - ');
          if (dash == -1) {
            title = info.isEmpty ? null : info;
            artist = null;
          } else {
            artist = info.substring(0, dash).trim();
            title = info.substring(dash + 3).trim();
          }
        }
        continue;
      }

      final path = _localPath(line) ?? (includeStreams ? line : null);
      if (path != null) {
        entries.add(
          M3uEntry(
            path: path,
            title: title,
            artist: artist,
            durationMs: durationMs,
          ),
        );
      }
      title = null;
      artist = null;
      durationMs = null;
    }
    return entries;
  }

  /// [line] as a file path with forward slashes, or null for a network
  /// stream.
  static String? _localPath(String line) {
    var path = line;
    final scheme = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]+)://').firstMatch(path);
    if (scheme != null) {
      if (scheme.group(1)!.toLowerCase() != 'file') return null;
      path = path.substring(scheme.end);
      // file://localhost/music/a.mp3 and file:///C:/music/a.mp3
      if (path.startsWith('localhost/')) path = path.substring(9);
      if (RegExp(r'^/[a-zA-Z]:/').hasMatch(path)) path = path.substring(1);
      if (!path.startsWith('/') && !RegExp(r'^[a-zA-Z]:/').hasMatch(path)) {
        // A non-local file URI authority is a UNC-style path, not a relative
        // path from the playlist's folder.
        path = '//$path';
      }
      try {
        path = Uri.decodeFull(path);
      } catch (_) {
        // Not percent-encoded after all - keep it as written.
      }
    }
    path = path.replaceAll('\\', '/');
    return path.isEmpty ? null : path;
  }
}

/// CSV parser for common streaming-service exports.
abstract final class PlaylistCsvParser {
  static final _titleHeaders = {'track name', 'title', 'song'};
  static final _artistHeaders = {
    'artist',
    'artists',
    'artist(s)',
    'artist name(s)',
    'artist names',
    'track artist',
    'track artists',
  };
  static final _albumArtistHeaders = {
    'album artist',
    'albumartist',
    'album artist(s)',
    'album artist names',
  };
  static final _albumHeaders = {'album', 'album name'};

  static List<M3uEntry> parse(String content) {
    final rows = _records(content.replaceFirst('\uFEFF', ''));
    if (rows.isEmpty) return const [];
    final headers = rows.first.map(_header).toList();
    final titleIndex = _indexOf(headers, _titleHeaders);
    if (titleIndex == -1) return const [];
    final artistIndex = _indexOf(headers, _artistHeaders);
    final albumArtistIndex = _indexOf(headers, _albumArtistHeaders);
    final albumIndex = _indexOf(headers, _albumHeaders);
    final durationIndex = headers.indexWhere(
      (h) => h == 'duration' || h == 'duration ms' || h == 'duration (ms)',
    );
    final entries = <M3uEntry>[];
    for (final row in rows.skip(1)) {
      if (titleIndex >= row.length) continue;
      final title = row[titleIndex].trim();
      if (title.isEmpty) continue;
      final artist = artistIndex >= 0 && artistIndex < row.length
          ? row[artistIndex].trim()
          : '';
      final album = albumIndex >= 0 && albumIndex < row.length
          ? row[albumIndex].trim()
          : '';
      final albumArtist = albumArtistIndex >= 0 && albumArtistIndex < row.length
          ? row[albumArtistIndex].trim()
          : '';
      final duration = durationIndex >= 0 && durationIndex < row.length
          ? _durationMs(row[durationIndex], headers[durationIndex])
          : null;
      entries.add(
        M3uEntry(
          path: '',
          title: title,
          artist: artist.isEmpty ? null : artist,
          albumArtist: albumArtist.isEmpty ? null : albumArtist,
          album: album.isEmpty ? null : album,
          durationMs: duration,
        ),
      );
    }
    return entries;
  }

  static int _indexOf(List<String> headers, Set<String> names) =>
      headers.indexWhere(names.contains);

  static String _header(String value) => value
      .replaceAll('\uFEFF', '')
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ');

  static int? _durationMs(String value, String header) {
    final raw = value.trim();
    if (raw.isEmpty) return null;
    if (header.contains('ms')) return int.tryParse(raw);
    final clock = raw.split(':');
    if (clock.length == 2 || clock.length == 3) {
      final parts = clock.map(double.tryParse).toList();
      if (parts.any((part) => part == null)) return null;
      final seconds = clock.length == 2
          ? parts[0]! * 60 + parts[1]!
          : parts[0]! * 3600 + parts[1]! * 60 + parts[2]!;
      return (seconds * 1000).round();
    }
    final seconds = double.tryParse(raw);
    return seconds == null || seconds < 0 ? null : (seconds * 1000).round();
  }

  /// RFC-4180 style fields, including escaped quotes. CSV exports generally
  /// keep each track on one line; malformed quoted rows are skipped so a
  /// broken record cannot consume the rest of the playlist.
  static List<List<String>> _records(String content) {
    final rows = <List<String>>[];
    for (final line in content.split(RegExp(r'\r\n|\r|\n'))) {
      if (line.trim().isEmpty) continue;
      final row = <String>[];
      final field = StringBuffer();
      var quoted = false;
      var malformed = false;
      for (var i = 0; i < line.length; i++) {
        final char = line[i];
        if (quoted) {
          if (char == '"' && i + 1 < line.length && line[i + 1] == '"') {
            field.write('"');
            i++;
          } else if (char == '"') {
            quoted = false;
          } else {
            field.write(char);
          }
        } else if (char == ',') {
          row.add(field.toString());
          field.clear();
        } else if (char == '"' && field.isEmpty) {
          quoted = true;
        } else if (char == '"') {
          malformed = true;
          break;
        } else {
          field.write(char);
        }
      }
      if (quoted || malformed) continue;
      row.add(field.toString());
      rows.add(row);
    }
    return rows;
  }
}

/// Finds the library songs an M3U playlist refers to. Playlists usually come
/// from another app or device, so a path that doesn't exist here falls back
/// to the file name and then to the `#EXTINF` title and artist.
enum M3uSongMatchKind { path, fileName, metadata }

class M3uSongMatchResult {
  const M3uSongMatchResult({
    this.song,
    this.kind,
    this.titleCandidateCount = 0,
    this.hadIndexedCandidates = false,
    this.rejection,
  });

  final Song? song;
  final M3uSongMatchKind? kind;

  /// Indexed rows with the same canonical title, before artist/duration guards.
  final int titleCandidateCount;
  final bool hadIndexedCandidates;

  /// Null on success; a concise reason on a metadata/path miss.
  final String? rejection;
}

class M3uSongMatcher {
  final Map<String, Song> _byPath = {};
  final Map<String, List<Song>> _byFileName = {};
  final Map<String, List<Song>> _byTitle = {};
  final Map<String, String> _albumArtists;

  M3uSongMatcher(
    Iterable<Song> songs, {
    Map<String, String?> albumArtists = const {},
  }) : _albumArtists = {
         for (final entry in albumArtists.entries)
           if (_normalizeText(entry.key).isNotEmpty &&
               (entry.value?.trim().isNotEmpty ?? false))
             _normalizeText(entry.key): entry.value!.trim(),
       } {
    for (final song in songs) {
      final path = _normalizePath(song.path);
      _byPath[path] = song;
      _byFileName.putIfAbsent(_fileName(path), () => []).add(song);
      final title = _normalizeTitle(song.title);
      if (title.isNotEmpty) _byTitle.putIfAbsent(title, () => []).add(song);
    }
  }

  /// The song [entry] refers to, or null when the library has none.
  /// [playlistDir] is the folder the playlist file sits in, for relative
  /// paths.
  Song? match(M3uEntry entry, {String? playlistDir}) {
    return matchWithDiagnostics(entry, playlistDir: playlistDir).song;
  }

  /// Detailed matching used by import diagnostics to separate missing index
  /// rows from rows rejected by artist/duration safeguards.
  M3uSongMatchResult matchWithDiagnostics(
    M3uEntry entry, {
    String? playlistDir,
  }) {
    final path = _normalizePath(entry.path);
    var pathCandidatesFound = false;

    if (path.isNotEmpty) {
      final exact = _byPath[path];
      if (exact != null) {
        return M3uSongMatchResult(
          song: exact,
          kind: M3uSongMatchKind.path,
          hadIndexedCandidates: true,
        );
      }

      if (playlistDir != null && !_isAbsolute(path)) {
        final relative = _byPath[_join(_normalizePath(playlistDir), path)];
        if (relative != null) {
          return M3uSongMatchResult(
            song: relative,
            kind: M3uSongMatchKind.path,
            hadIndexedCandidates: true,
          );
        }
      }

      final sameName = _byFileName[_fileName(path)];
      if (sameName != null) {
        pathCandidatesFound = sameName.isNotEmpty;
        if (sameName.length == 1) {
          return M3uSongMatchResult(
            song: sameName.first,
            kind: M3uSongMatchKind.fileName,
            hadIndexedCandidates: true,
          );
        }
        // Prefer a basename only when folder segments actually corroborate it;
        // otherwise let title/artist metadata disambiguate duplicate names.
        Song? best;
        var bestShared = 0;
        var tied = false;
        for (final song in sameName) {
          final shared = _sharedTrailingSegments(
            path,
            _normalizePath(song.path),
          );
          if (shared > bestShared) {
            best = song;
            bestShared = shared;
            tied = false;
          } else if (shared > 0 && shared == bestShared) {
            tied = true;
          }
        }
        if (best != null && !tied) {
          return M3uSongMatchResult(
            song: best,
            kind: M3uSongMatchKind.fileName,
            hadIndexedCandidates: true,
          );
        }
      }
    }

    final title = _normalizeTitle(entry.title ?? '');
    if (title.isEmpty) {
      return M3uSongMatchResult(
        hadIndexedCandidates: pathCandidatesFound,
        rejection: pathCandidatesFound
            ? 'ambiguous local filename candidates'
            : 'no path or title metadata',
      );
    }
    final titleCandidates = _byTitle[title] ?? const <Song>[];
    if (titleCandidates.isEmpty) {
      return M3uSongMatchResult(
        hadIndexedCandidates: pathCandidatesFound,
        rejection: pathCandidatesFound
            ? 'filename candidate title does not match local index'
            : 'title not present in local index',
      );
    }

    final importedArtists = {
      ..._artistNames(entry.artist),
      ..._artistNames(entry.albumArtist),
    };
    final importedAlbumArtists = _artistNames(entry.albumArtist);
    final album = _normalizeText(entry.album ?? '');
    final accepted = <({Song song, int score})>[];
    var artistRejected = false;
    var durationRejected = false;
    for (final song in titleCandidates) {
      final songArtists = {
        ..._artistNames(song.artist),
        ..._artistNames(_albumArtists[_normalizeText(song.album ?? '')]),
      };
      final artistOverlap = importedArtists.intersection(songArtists).length;
      final artistUnknown = songArtists.isEmpty;
      if (importedArtists.isNotEmpty && artistOverlap == 0 && !artistUnknown) {
        artistRejected = true;
        continue;
      }
      final durationDelta = entry.durationMs == null || song.duration == null
          ? null
          : (entry.durationMs! - song.duration!).abs();
      if (durationDelta != null && durationDelta > _durationToleranceMs) {
        durationRejected = true;
        continue;
      }
      // Unknown/unindexed artist tags can still represent a local file, but
      // only with a corroborating duration when the file has one.
      if (importedArtists.isNotEmpty &&
          artistUnknown &&
          song.duration != null &&
          (entry.durationMs == null ||
              (entry.durationMs! - song.duration!).abs() >
                  _durationToleranceMs)) {
        durationRejected = true;
        continue;
      }
      final albumMatch =
          album.isNotEmpty && _normalizeText(song.album ?? '') == album;
      final albumArtistMatch = importedAlbumArtists
          .intersection(
            _artistNames(_albumArtists[_normalizeText(song.album ?? '')]),
          )
          .length;
      final durationScore = durationDelta == null
          ? 0
          : _durationToleranceMs - durationDelta;
      accepted.add((
        song: song,
        score:
            artistOverlap * 100000 +
            albumArtistMatch * 50000 +
            (albumMatch ? 10000 : 0) +
            durationScore,
      ));
    }

    if (accepted.isEmpty) {
      return M3uSongMatchResult(
        titleCandidateCount: titleCandidates.length,
        hadIndexedCandidates: true,
        rejection: durationRejected
            ? 'local title candidates rejected by duration'
            : artistRejected
            ? 'local title candidates rejected by artist'
            : 'local title candidates are ambiguous or unverifiable',
      );
    }
    accepted.sort((a, b) => b.score.compareTo(a.score));
    if (accepted.length > 1 &&
        accepted[0].score == accepted[1].score &&
        accepted[0].song.path != accepted[1].song.path) {
      return M3uSongMatchResult(
        titleCandidateCount: titleCandidates.length,
        hadIndexedCandidates: true,
        rejection: 'ambiguous local title/artist candidates',
      );
    }
    return M3uSongMatchResult(
      song: accepted.first.song,
      kind: M3uSongMatchKind.metadata,
      titleCandidateCount: titleCandidates.length,
      hadIndexedCandidates: true,
    );
  }

  static const _durationToleranceMs = 18000;
  static final _localNoise = [
    RegExp(
      r'\s*[\(\[]\s*from\s+["“][^"”]*["”]\s*[\)\]]\s*$',
      caseSensitive: false,
    ),
    RegExp(r'\s*(?:-|–)\s*from\s+["“][^"”]*["”]\s*$', caseSensitive: false),
    RegExp(
      r'\s*[\(\[]\s*(?:official\s+(?:video|audio)|lyrics?\s+video|audio)\s*[\)\]]\s*$',
      caseSensitive: false,
    ),
    RegExp(
      r'\s*[\(\[]\s*(?:(?:19|20)\d{2}\s+)?remaster(?:ed)?(?:\s+(?:19|20)\d{2})?\s*[\)\]]\s*$',
      caseSensitive: false,
    ),
    RegExp(
      r'\s*[\(\[]\s*(?:feat(?:uring)?|ft)\.?\s+[^)\]]*[\)\]]\s*$',
      caseSensitive: false,
    ),
    RegExp(r'\s+(?:feat(?:uring)?|ft)\.?\s+.*$', caseSensitive: false),
  ];
  static final _localDiacritics = <int, String>{
    for (final (letters, base) in const [
      ('àáâãäåāăąǎ', 'a'),
      ('çćĉċč', 'c'),
      ('ďđ', 'd'),
      ('èéêëēĕėęě', 'e'),
      ('ìíîïĩīĭį', 'i'),
      ('ĺļľŀł', 'l'),
      ('ñńņň', 'n'),
      ('òóôõöøōŏő', 'o'),
      ('śŝşš', 's'),
      ('ţťŧ', 't'),
      ('ùúûüũūŭůűų', 'u'),
      ('ýÿŷ', 'y'),
      ('źżž', 'z'),
    ])
      for (final rune in letters.runes) rune: base,
  };
  static final _localDiacriticPattern = RegExp(
    '[${_localDiacritics.keys.map(String.fromCharCode).join()}]',
  );
  static final _localNonWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  static String _normalizePath(String value) {
    var path = value.trim().replaceAll('\\', '/');
    if (path.isEmpty) return '';
    final uri = Uri.tryParse(path);
    if (uri != null && uri.scheme.toLowerCase() == 'file') {
      try {
        path = uri.toFilePath().replaceAll('\\', '/');
      } catch (_) {
        path = uri.path.replaceAll('\\', '/');
      }
      if (RegExp(r'^/[a-zA-Z]:/').hasMatch(path)) {
        path = path.substring(1);
      }
    }
    path = path.replaceAll(RegExp(r'/+'), '/');
    return path.toLowerCase();
  }

  static String _normalizeTitle(String value) {
    var text = value.trim();
    String previous;
    do {
      previous = text;
      for (final pattern in _localNoise) {
        text = text.replaceFirst(pattern, '').trim();
      }
    } while (text != previous);
    return _normalizeText(text);
  }

  static String _normalizeText(String value) {
    final text = value
        .toLowerCase()
        .replaceAll('&', ' and ')
        .replaceAll(RegExp(r'''['’‘ʼ"“”„‟]'''), '')
        .replaceAllMapped(
          _localDiacriticPattern,
          (match) => _localDiacritics[match[0]!.runes.single]!,
        )
        .replaceAll(RegExp(r'\p{M}+', unicode: true), '');
    final tokens = text
        .replaceAll(_localNonWord, ' ')
        .trim()
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .toList();
    return _collapseLocalRepeats(tokens).join(' ');
  }

  static List<String> _collapseLocalRepeats(List<String> tokens) {
    final result = <String>[];
    var index = 0;
    while (index < tokens.length) {
      var repeat = 0;
      for (var length = 1; index + length * 2 <= tokens.length; length++) {
        var same = true;
        for (var offset = 0; offset < length; offset++) {
          if (tokens[index + offset] != tokens[index + length + offset]) {
            same = false;
            break;
          }
        }
        if (same) {
          repeat = length;
          break;
        }
      }
      if (repeat == 0) {
        result.add(tokens[index++]);
        continue;
      }
      result.addAll(tokens.skip(index).take(repeat));
      index += repeat;
      while (index + repeat <= tokens.length) {
        var same = true;
        for (var offset = 0; offset < repeat; offset++) {
          if (tokens[index + offset] !=
              result[result.length - repeat + offset]) {
            same = false;
            break;
          }
        }
        if (!same) break;
        index += repeat;
      }
    }
    return result;
  }

  static Set<String> _artistNames(String? value) {
    if (value == null || value.trim().isEmpty) return const {};
    final result = <String>{};
    for (final name in value.split(
      RegExp(
        r'\s*(?:,|;|\||/|:|&|\s+x\s+|\b(?:and|feat(?:uring)?|ft)\.?)\s*',
        caseSensitive: false,
      ),
    )) {
      final tokens = _normalizeText(
        name,
      ).split(' ').where((s) => s.isNotEmpty).toList();
      if (tokens.isEmpty) continue;
      if (const {
        'unknown',
        'unknown artist',
        'various artist',
        'various artists',
        'uncredited',
        'n a',
        'none',
      }.contains(tokens.join(' '))) {
        continue;
      }
      final base = tokens.join(' ');
      result.add(base);
      var initialCount = 0;
      while (initialCount < tokens.length && tokens[initialCount].length == 1) {
        initialCount++;
      }
      if (initialCount > 0) {
        final initials = tokens.take(initialCount).join();
        final suffix = tokens.skip(initialCount).join();
        if (suffix.isNotEmpty) {
          result
            ..add('$initials $suffix')
            ..add('$initials$suffix')
            ..add(suffix);
        } else {
          result.add(initials);
        }
      }
    }
    return result;
  }

  static String _fileName(String path) =>
      path.substring(path.lastIndexOf('/') + 1);

  static bool _isAbsolute(String path) =>
      path.startsWith('/') || RegExp(r'^[a-z]:/').hasMatch(path);

  /// [dir] + relative [path], with `.` and `..` segments resolved.
  static String _join(String dir, String path) {
    final segments = dir.split('/');
    if (segments.isNotEmpty && segments.last.isEmpty) segments.removeLast();
    for (final segment in path.split('/')) {
      if (segment == '.' || segment.isEmpty) continue;
      if (segment == '..') {
        if (segments.length > 1) segments.removeLast();
        continue;
      }
      segments.add(segment);
    }
    return segments.join('/');
  }

  static int _sharedTrailingSegments(String a, String b) {
    final as = a.split('/');
    final bs = b.split('/');
    int shared = 0;
    while (shared < as.length &&
        shared < bs.length &&
        as[as.length - 1 - shared] == bs[bs.length - 1 - shared]) {
      shared++;
    }
    return shared;
  }
}

/// [name], or "[name] (2)", "[name] (3)"... - the first one not in [taken].
String uniquePlaylistName(String name, Set<String> taken) {
  if (!taken.contains(name)) return name;
  int n = 2;
  while (taken.contains('$name ($n)')) {
    n++;
  }
  return '$name ($n)';
}
