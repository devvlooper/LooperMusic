import 'package:looper_player/core/utils/logger_helper.dart';
import 'package:looper_player/features/online/data/parsers.dart';
import 'package:looper_player/features/playlists/data/m3u_parser.dart';

/// Conservative title/artist ranking for imported entries and online search
/// results. Canonical forms tolerate provider formatting drift; recording
/// modifiers, clear title conflicts and unrelated artists remain hard guards.
abstract final class PlaylistOnlineMatcher {
  static final _titleNoise = [
    RegExp(
      r'\s*[\(\[]\s*(?:feat(?:uring)?|ft)\.?\s+[^)\]]*[\)\]]\s*$',
      caseSensitive: false,
    ),
    RegExp(
      r'\s*[\(\[]\s*(?:official\s+(?:video|audio)|lyrics?\s+video|audio)\s*[\)\]]\s*$',
      caseSensitive: false,
    ),
    RegExp(
      r'\s*[\(\[]\s*(?:(?:19|20)\d{2}\s+)?remaster(?:ed)?(?:\s+(?:19|20)\d{2})?\s*[\)\]]\s*$',
      caseSensitive: false,
    ),
    RegExp(
      r'\s*-\s*(?:(?:19|20)\d{2}\s+)?remaster(?:ed)?(?:\s+(?:19|20)\d{2})?\s*$',
      caseSensitive: false,
    ),
    RegExp(r'\s*(?:-|–)\s*from\s+["“][^"”]*["”]\s*$', caseSensitive: false),
    RegExp(
      r'\s*[\(\[]\s*from\s+["“][^"”]*["”]\s*[\)\]]\s*$',
      caseSensitive: false,
    ),
    RegExp(
      r'\s*[\(\[]\s*(?:(?:back(?:ing|ground)?|back\s+up)\s+)?vocals?(?:\s*[:\-]\s*[^)\]]*)?[\)\]]\s*$',
      caseSensitive: false,
    ),
    RegExp(
      r'\s+(?:(?:back(?:ing|ground)?|back\s+up)\s+)?vocals?\s*[:\-].*$',
      caseSensitive: false,
    ),
    RegExp(
      r'\s+(?:(?:back(?:ing|ground)?|back\s+up)\s+)?vocals?\s*$',
      caseSensitive: false,
    ),
    RegExp(r'\s+(?:feat(?:uring)?|ft)\.?\s+.*$', caseSensitive: false),
  ];
  static final queryVersionSuffix = RegExp(
    r'(?:\s*[\(\[]\s*(?:(?:album|single|radio|original|extended|deluxe|standard)\s+)?(?:version|edit|edition|mix|cut)\s*[\)\]]|\s*(?:\(\s*(?:solo|female|male)\s+version\s*\)|[,–-]?\s*(?:pt\.?\s*\d+|part\s+\d+|(?:solo|female|male)\s+version)))\s*$',
    caseSensitive: false,
  );
  static final _apostrophesAndQuotes = RegExp(r'''['’‘ʼ"“”„‟]''');
  static final _combiningMarks = RegExp(r'\p{M}+', unicode: true);
  static final _nonWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
  static final _artistRoleNoise = RegExp(
    r'\b(?:(?:back(?:ing|ground)?|back\s+up)\s+)?vocals?\b',
    caseSensitive: false,
  );
  static final _modifierPatterns = <String, RegExp>{
    'remix': RegExp(r'\bremix(?:ed)?\b', caseSensitive: false),
    'cover': RegExp(r'\bcover\b', caseSensitive: false),
    'karaoke': RegExp(r'\bkaraoke\b', caseSensitive: false),
    'instrumental': RegExp(r'\binstrumental\b', caseSensitive: false),
    'slowed': RegExp(r'\bslowed\b', caseSensitive: false),
    'sped up': RegExp(r'\bsped\s+up\b', caseSensitive: false),
    'live': RegExp(r'\blive\b', caseSensitive: false),
    'solo version': RegExp(r'\bsolo\s+version\b', caseSensitive: false),
    'female version': RegExp(r'\bfemale\s+version\b', caseSensitive: false),
    'male version': RegExp(r'\bmale\s+version\b', caseSensitive: false),
  };
  static final _unverifiableArtistLabels = {
    'unknown',
    'unknown artist',
    'various artists',
    'various artist',
    'n a',
    'na',
    'none',
    'uncredited',
    'not available',
    'no artist',
  };
  static final _diacritics = <int, String>{
    for (final (letters, base) in const [
      ('àáâãäåāăąǎǟǡǻȁȃạảấầẩẫậắằẳẵặ', 'a'),
      ('æǽ', 'ae'),
      ('çćĉċč', 'c'),
      ('ďđð', 'd'),
      ('èéêëēĕėęěȅȇẹẻẽếềểễệ', 'e'),
      ('ƒ', 'f'),
      ('ĝğġģǧ', 'g'),
      ('ĥħ', 'h'),
      ('ìíîïĩīĭįǐȉȋịỉı', 'i'),
      ('ĵ', 'j'),
      ('ķ', 'k'),
      ('ĺļľŀł', 'l'),
      ('ñńņňŋ', 'n'),
      ('òóôõöøōŏőǒǿȍȏọỏốồổỗộớờởỡợơ', 'o'),
      ('œ', 'oe'),
      ('ŕŗř', 'r'),
      ('śŝşšș', 's'),
      ('ţťŧțþ', 't'),
      ('ùúûüũūŭůűųǔȕȗụủứừửữựư', 'u'),
      ('ŵ', 'w'),
      ('ýÿŷỳỵỷỹ', 'y'),
      ('źżž', 'z'),
      ('ß', 'ss'),
    ])
      for (final rune in letters.runes) rune: base,
  };
  static final _diacriticPattern = RegExp(
    '[${_diacritics.keys.map(String.fromCharCode).join()}]',
  );

  static const _durationToleranceWithArtistMs = 18000;
  static const _durationToleranceWithoutArtistMs = 8000;
  static const _unknownDurationPenaltyMs = 20000;
  static const _minimumTitleSimilarity = 0.90;
  static const _minimumTruncatedArtistLength = 4;

  /// Removes export-only suffixes while preserving recording modifiers for
  /// the hard mismatch checks.
  static String cleanTitle(String value) {
    var title = value.trim();
    String previous;
    do {
      previous = title;
      for (final pattern in _titleNoise) {
        title = title.replaceFirst(pattern, '').trim();
      }
      title = title.replaceFirst(queryVersionSuffix, '').trim();
    } while (title != previous);
    return title;
  }

  /// Canonical comparison form. Adjacent repeated phrases collapse here;
  /// original text is still used by [evaluate] for modifier checks.
  static String normalize(String value) =>
      _canonicalTokens(value, cleanAsTitle: true).join(' ');

  static List<String> _canonicalTokens(
    String value, {
    required bool cleanAsTitle,
  }) {
    var text = cleanAsTitle ? cleanTitle(value) : _cleanArtistChunk(value);
    text = text
        .toLowerCase()
        .replaceAll('&', ' and ')
        .replaceAll(_apostrophesAndQuotes, '')
        .replaceAllMapped(
          _diacriticPattern,
          (match) => _diacritics[match[0]!.runes.single]!,
        )
        .replaceAll(_combiningMarks, '');
    final tokens = text
        .replaceAll(_nonWord, ' ')
        .trim()
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .toList();
    return _collapseRepeatedPhrases(tokens);
  }

  static String _cleanArtistChunk(String value) {
    var clean = value.trim().replaceAll(_artistRoleNoise, ' ');
    clean = clean.replaceAll(
      RegExp(r'\b(?:from)\s+["“][^"”]*["”]', caseSensitive: false),
      ' ',
    );
    return clean.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Removes immediately repeated word sequences such as "Vasudeva
  /// Vasudeva" and "Uyir Uruvaatha Uyir Uruvaatha".
  static List<String> _collapseRepeatedPhrases(List<String> tokens) {
    final result = <String>[];
    var index = 0;
    while (index < tokens.length) {
      var repeatLength = 0;
      for (var length = 1; index + length * 2 <= tokens.length; length++) {
        var same = true;
        for (var offset = 0; offset < length; offset++) {
          if (tokens[index + offset] != tokens[index + length + offset]) {
            same = false;
            break;
          }
        }
        if (same) {
          repeatLength = length;
          break;
        }
      }
      if (repeatLength == 0) {
        result.add(tokens[index]);
        index++;
        continue;
      }
      result.addAll(tokens.skip(index).take(repeatLength));
      index += repeatLength;
      while (index + repeatLength <= tokens.length) {
        var same = true;
        for (var offset = 0; offset < repeatLength; offset++) {
          if (tokens[index + offset] !=
              result[result.length - repeatLength + offset]) {
            same = false;
            break;
          }
        }
        if (!same) break;
        index += repeatLength;
      }
    }
    return result;
  }

  /// Evaluates every search result, ranks valid matches, and retains the best
  /// rejected candidate for diagnostics.
  static ({OnlineSong? match, String? rejection, OnlineSong? rejectedCandidate})
  evaluate(M3uEntry entry, Iterable<OnlineSong> candidates) {
    final entryProfile = _TitleProfile(entry.title ?? '');
    if (entryProfile.tokens.isEmpty) {
      return (
        match: null,
        rejection: 'empty imported title',
        rejectedCandidate: null,
      );
    }
    final importedArtists = _ArtistProfile(_entryArtistMetadata(entry));
    final ranked = <({OnlineSong song, int score})>[];
    final rejected = <({OnlineSong song, String reason, double relevance})>[];

    for (final candidate in candidates) {
      final candidateProfile = _TitleProfile(candidate.title);
      final titleSimilarity = _titleSimilarity(
        entryProfile.tokens,
        candidateProfile.tokens,
        importedArtists,
      );
      final modifiers = _effectiveModifiers(entryProfile);
      final candidateModifiers = _effectiveModifiers(candidateProfile);
      final modifierDifference = {
        ...modifiers.difference(candidateModifiers),
        ...candidateModifiers.difference(modifiers),
      };

      String? rejection;
      _ArtistRelation? artistRelation;
      final importedPart = _partNumber(entryProfile.original);
      final candidatePart = _partNumber(candidateProfile.original);
      if (modifierDifference.isNotEmpty) {
        rejection = 'modifier mismatch (${modifierDifference.join(', ')})';
      } else if (importedPart != null &&
          candidatePart != null &&
          importedPart != candidatePart) {
        rejection = 'part mismatch';
      } else if (titleSimilarity < _minimumTitleSimilarity) {
        rejection =
            'title mismatch (${(titleSimilarity * 100).round()}% similarity)';
      } else if (importedArtists.names.isNotEmpty) {
        artistRelation = _compareArtists(
          importedArtists,
          _ArtistProfile(candidate.artist),
        );
        if (artistRelation == _ArtistRelation.conflict) {
          rejection = 'artist mismatch';
        } else if (artistRelation != _ArtistRelation.strong &&
            !_fallbackDurationAllows(entry.durationMs, candidate.durationMs)) {
          rejection = candidate.durationMs == null
              ? 'dirty artist metadata with insufficient title confidence'
              : 'artist metadata is unverifiable and duration is outside tolerance';
        }
      }

      if (rejection != null) {
        rejected.add((
          song: candidate,
          reason: rejection,
          relevance:
              titleSimilarity * 1000 +
              _artistSimilarity(
                importedArtists,
                _ArtistProfile(candidate.artist),
              ),
        ));
        continue;
      }

      final durationDelta = _durationDelta(
        entry.durationMs,
        candidate.durationMs,
      );
      final durationTolerance = importedArtists.names.isNotEmpty
          ? _durationToleranceWithArtistMs
          : _durationToleranceWithoutArtistMs;
      if (durationDelta != null && durationDelta > durationTolerance) {
        rejected.add((
          song: candidate,
          reason:
              'duration diff ${(durationDelta / 1000).toStringAsFixed(1)}s '
              '(>${durationTolerance ~/ 1000}s)',
          relevance: titleSimilarity * 1000 + 500,
        ));
        continue;
      }

      // Artist confidence and title similarity lead; duration ranks close
      // alternatives. A missing duration is slightly less informative.
      final relationScore = switch (artistRelation) {
        _ArtistRelation.strong => 3,
        _ArtistRelation.initialEquivalent ||
        _ArtistRelation.secondary ||
        _ArtistRelation.truncated => 2,
        _ArtistRelation.missing || null => 1,
        _ArtistRelation.conflict => 0,
      };
      final durationPenalty = entry.durationMs == null
          ? 0
          : durationDelta ?? _unknownDurationPenaltyMs;
      ranked.add((
        song: candidate,
        score:
            (relationScore * 1000000) +
            (titleSimilarity * 100000).round() -
            durationPenalty,
      ));
    }

    if (ranked.isNotEmpty) {
      ranked.sort((a, b) => b.score.compareTo(a.score));
      if (importedArtists.names.isEmpty &&
          entry.durationMs == null &&
          ranked.length > 1) {
        return (
          match: null,
          rejection:
              'ambiguous title-only results (${ranked.length} candidates)',
          rejectedCandidate: ranked.first.song,
        );
      }
      return (
        match: ranked.first.song,
        rejection: null,
        rejectedCandidate: null,
      );
    }

    rejected.sort((a, b) => b.relevance.compareTo(a.relevance));
    return (
      match: null,
      rejection: rejected.isEmpty ? 'no search results' : rejected.first.reason,
      rejectedCandidate: rejected.isEmpty ? null : rejected.first.song,
    );
  }

  static OnlineSong? bestMatch(
    M3uEntry entry,
    Iterable<OnlineSong> candidates,
  ) => evaluate(entry, candidates).match;

  static double _titleSimilarity(
    List<String> imported,
    List<String> candidate,
    _ArtistProfile artists,
  ) {
    if (imported.isEmpty || candidate.isEmpty) return 0;
    if (_sameTokens(imported, candidate)) return 1;
    final withoutMergedArtist = _removeMergedArtistSuffix(candidate, artists);
    if (withoutMergedArtist != null &&
        _sameTokens(imported, withoutMergedArtist)) {
      return 1;
    }
    if (_sameTokensWithOneTypo(imported, candidate)) return 1;
    var previous = List<int>.filled(candidate.length + 1, 0);
    for (final importedToken in imported) {
      final current = List<int>.filled(candidate.length + 1, 0);
      for (var i = 1; i <= candidate.length; i++) {
        current[i] = importedToken == candidate[i - 1]
            ? previous[i - 1] + 1
            : (current[i - 1] > previous[i] ? current[i - 1] : previous[i]);
      }
      previous = current;
    }
    return (2 * previous[candidate.length]) /
        (imported.length + candidate.length);
  }

  static List<String>? _removeMergedArtistSuffix(
    List<String> candidateTokens,
    _ArtistProfile artists,
  ) {
    if (artists.names.isEmpty) return null;
    for (final form in artists.allForms) {
      final suffixTokens = form
          .split(' ')
          .where((part) => part.isNotEmpty)
          .toList();
      if (suffixTokens.isNotEmpty &&
          candidateTokens.length > suffixTokens.length &&
          _endsWith(candidateTokens, suffixTokens)) {
        return candidateTokens
            .take(candidateTokens.length - suffixTokens.length)
            .toList();
      }
      if (candidateTokens.isEmpty) continue;
      final last = candidateTokens.last;
      final compactForm = form.replaceAll(' ', '');
      if (compactForm.length < 4 || !last.endsWith(compactForm)) continue;
      final titlePrefix = last.substring(0, last.length - compactForm.length);
      if (titlePrefix.isNotEmpty) {
        return [
          ...candidateTokens.take(candidateTokens.length - 1),
          titlePrefix,
        ];
      }
    }
    return null;
  }

  static bool _sameTokens(List<String> left, List<String> right) {
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (left[i] != right[i]) return false;
    }
    return true;
  }

  static bool _sameTokensWithOneTypo(List<String> left, List<String> right) {
    if (left.length != right.length) return false;
    var changed = false;
    for (var i = 0; i < left.length; i++) {
      if (left[i] == right[i]) continue;
      if (changed || !_tokensEquivalent(left[i], right[i])) return false;
      changed = true;
    }
    return changed;
  }

  static bool _tokensEquivalent(String first, String second) {
    if (first == second) return true;
    if (first.length < 7 || second.length < 7) return false;
    if ((first.length - second.length).abs() > 1) return false;
    var firstIndex = 0;
    var secondIndex = 0;
    var differences = 0;
    while (firstIndex < first.length && secondIndex < second.length) {
      if (first.codeUnitAt(firstIndex) == second.codeUnitAt(secondIndex)) {
        firstIndex++;
        secondIndex++;
        continue;
      }
      if (++differences > 1) return false;
      if (first.length > second.length) {
        firstIndex++;
      } else if (second.length > first.length) {
        secondIndex++;
      } else {
        firstIndex++;
        secondIndex++;
      }
    }
    if (firstIndex < first.length || secondIndex < second.length) {
      differences++;
    }
    return differences == 1;
  }

  static int? _partNumber(String value) {
    final match = RegExp(
      r'(?:\bpt\.?\s*|\bpart\s+)(\d+)\s*$',
      caseSensitive: false,
    ).firstMatch(value.trim());
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  static bool _endsWith(List<String> values, List<String> suffix) {
    if (suffix.length > values.length) return false;
    final start = values.length - suffix.length;
    for (var i = 0; i < suffix.length; i++) {
      if (values[start + i] != suffix[i]) return false;
    }
    return true;
  }

  static _ArtistRelation _compareArtists(
    _ArtistProfile imported,
    _ArtistProfile candidate,
  ) {
    if (candidate.names.isEmpty) return _ArtistRelation.missing;

    if (_sameArtistSet(imported.canonicalNames, candidate.canonicalNames)) {
      return _ArtistRelation.strong;
    }

    if (_sameArtistForms(imported.forms, candidate.forms)) {
      return _ArtistRelation.initialEquivalent;
    }

    if (candidate.names.length <= imported.names.length &&
        candidate.forms.every(
          (forms) => imported.forms.any((source) => source.any(forms.contains)),
        )) {
      return _ArtistRelation.secondary;
    }

    final represented = <int>{};
    var hasTruncatedName = false;
    for (final candidateForms in candidate.forms) {
      var sourceIndex = -1;
      var truncated = false;
      for (var i = 0; i < imported.forms.length; i++) {
        if (candidateForms.any(imported.forms[i].contains)) {
          sourceIndex = i;
          break;
        }
        if (_isTruncatedArtist(candidateForms, imported.forms[i])) {
          sourceIndex = i;
          truncated = true;
          break;
        }
      }
      if (sourceIndex == -1 || !represented.add(sourceIndex)) {
        return _ArtistRelation.conflict;
      }
      hasTruncatedName |= truncated;
    }
    if (hasTruncatedName) return _ArtistRelation.truncated;
    return _ArtistRelation.conflict;
  }

  static bool _sameArtistForms(
    List<Set<String>> first,
    List<Set<String>> second,
  ) {
    if (first.length != second.length) return false;
    final used = <int>{};
    for (final forms in first) {
      var match = -1;
      for (var i = 0; i < second.length; i++) {
        if (!used.contains(i) && second[i].any(forms.contains)) {
          match = i;
          break;
        }
      }
      if (match == -1) return false;
      used.add(match);
    }
    return true;
  }

  static bool _isTruncatedArtist(
    Set<String> candidateForms,
    Set<String> importedForms,
  ) {
    for (final candidateForm in candidateForms) {
      if (candidateForm.length < _minimumTruncatedArtistLength) continue;
      if (importedForms.any(
        (full) =>
            full.length > candidateForm.length &&
            full.startsWith(candidateForm),
      )) {
        return true;
      }
    }
    return false;
  }

  static bool _sameArtistSet(List<String> first, List<String> second) {
    if (first.length != second.length) return false;
    final left = first.toSet();
    return left.length == first.length && left.containsAll(second);
  }

  static bool _fallbackDurationAllows(int? imported, int? candidate) {
    if (candidate == null) return true;
    if (imported == null) return false;
    return (imported - candidate).abs() <= _durationToleranceWithArtistMs;
  }

  static int? _durationDelta(int? imported, int? candidate) =>
      imported == null || candidate == null
      ? null
      : (imported - candidate).abs();

  static int _artistSimilarity(
    _ArtistProfile imported,
    _ArtistProfile candidate,
  ) {
    if (imported.names.isEmpty || candidate.names.isEmpty) return 0;
    var overlap = 0;
    for (final forms in imported.forms) {
      if (candidate.allForms.any(forms.contains)) overlap++;
    }
    return overlap * 100;
  }

  static Set<String> _modifiers(String value) => {
    for (final entry in _modifierPatterns.entries)
      if (entry.value.hasMatch(value.toLowerCase())) entry.key,
  };

  static Set<String> _effectiveModifiers(_TitleProfile profile) =>
      _modifiers(profile.original);

  static List<String> _splitArtistStrings(String? value) {
    if (value == null || value.trim().isEmpty) return const [];
    return value
        .split(
          RegExp(
            r'\s*(?:,|;|\||/|:|&|\s+x\s+|\b(?:and|feat(?:uring)?|ft)\.?)\s*',
            caseSensitive: false,
          ),
        )
        .map((artist) => artist.trim())
        .where((artist) => artist.isNotEmpty)
        .toList();
  }

  static Set<String> _artistNameForms(String raw) {
    final tokens = _canonicalTokens(raw, cleanAsTitle: false);
    if (tokens.isEmpty) return const {};
    final base = tokens.join(' ');
    final forms = <String>{base};
    var initialCount = 0;
    while (initialCount < tokens.length && tokens[initialCount].length == 1) {
      initialCount++;
    }
    if (initialCount > 0) {
      final initials = tokens.take(initialCount).join();
      final surname = tokens.skip(initialCount).toList();
      if (surname.isNotEmpty) {
        forms
          ..add('$initials ${surname.join(' ')}')
          ..add('$initials${surname.join()}')
          ..add(surname.join(' '));
      } else {
        forms.add(initials);
      }
    }
    return forms;
  }

  static String primaryArtist(String? value) {
    return _artistParts(value).firstOrNull ?? '';
  }

  static String _entryArtistMetadata(M3uEntry entry) => [
    entry.artist,
    entry.albumArtist,
  ].where((artist) => artist?.trim().isNotEmpty ?? false).join('; ');

  static String _fallbackTitle(String title) => _collapseRepeatedPhrases(
    cleanTitle(title)
        .replaceFirst(queryVersionSuffix, '')
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList(),
  ).join(' ');

  static void _logRejection(
    String query,
    M3uEntry entry,
    OnlineSong? candidate,
    String? rejection,
  ) {
    final candidateArtist = candidate?.artist?.trim();
    final candidateDuration = candidate?.durationMs;
    LoggerHelper.record(
      'Playlist online match rejected: query="$query", '
      'title="${entry.title?.trim() ?? ''}", '
      'candidate="${candidate?.title ?? 'none'}", '
      'artist="${candidateArtist?.isNotEmpty == true ? candidateArtist : 'missing'}", '
      'duration=${candidateDuration == null ? 'missing' : '${(candidateDuration / 1000).toStringAsFixed(1)}s'}, '
      'reason=${rejection ?? 'no acceptable result'}',
    );
  }

  static List<String> _artistParts(String? value) {
    final result = <String>[];
    for (final piece in _splitArtistStrings(value)) {
      final forms = _artistNameForms(piece);
      if (forms.isNotEmpty &&
          !_unverifiableArtistLabels.contains(forms.first)) {
        result.add(piece);
      }
    }
    return result;
  }
}

enum _ArtistRelation {
  strong,
  initialEquivalent,
  secondary,
  truncated,
  missing,
  conflict,
}

class _ArtistProfile {
  _ArtistProfile(String? raw)
    : names = PlaylistOnlineMatcher._artistParts(raw) {
    canonicalNames = [
      for (final name in names)
        PlaylistOnlineMatcher._canonicalTokens(
          name,
          cleanAsTitle: false,
        ).join(' '),
    ];
    forms = [
      for (final name in names) PlaylistOnlineMatcher._artistNameForms(name),
    ];
    allForms = {for (final formSet in forms) ...formSet};
  }

  final List<String> names;
  late final List<String> canonicalNames;
  late final List<Set<String>> forms;
  late final Set<String> allForms;
}

class _TitleProfile {
  _TitleProfile(String raw)
    : original = raw,
      cleaned = PlaylistOnlineMatcher.cleanTitle(raw),
      tokens = PlaylistOnlineMatcher._canonicalTokens(
        PlaylistOnlineMatcher.cleanTitle(raw),
        cleanAsTitle: true,
      );

  final String original;
  final String cleaned;
  final List<String> tokens;
}

/// Resolves entries one at a time: online searches are paced, duplicate
/// queries are cached, and cancellation is checked between requests.
class PlaylistOnlineResolver {
  const PlaylistOnlineResolver({
    this.requestInterval = const Duration(milliseconds: 500),
  });

  final Duration requestInterval;

  Future<({Map<int, OnlineSong> matches, int failures})> resolve(
    List<M3uEntry> entries, {
    required Future<List<OnlineSong>> Function(String query) search,
    required bool Function() isCancelled,
    void Function(int completed, int total)? onProgress,
    void Function(Object error)? onSearchError,
  }) async {
    final resolved = <int, OnlineSong>{};
    final searchCache = <String, List<OnlineSong>>{};
    var completed = 0;
    var failures = 0;
    var hasSentRequest = false;

    Future<List<OnlineSong>?> searchOnce(String query) async {
      if (searchCache.containsKey(query)) return searchCache[query];
      if (isCancelled()) return null;
      if (hasSentRequest && requestInterval > Duration.zero) {
        await Future<void>.delayed(requestInterval);
        if (isCancelled()) return null;
      }
      hasSentRequest = true;
      try {
        final songs = await search(query);
        searchCache[query] = songs;
        return songs;
      } catch (error) {
        failures++;
        onSearchError?.call(error);
        return null;
      }
    }

    for (var index = 0; index < entries.length; index++) {
      if (isCancelled()) break;
      final entry = entries[index];
      final rawTitle = entry.title?.trim() ?? '';
      final rawArtist = PlaylistOnlineMatcher._entryArtistMetadata(
        entry,
      ).trim();
      if (rawTitle.isNotEmpty) {
        final initialQuery = [
          rawTitle,
          rawArtist,
        ].where((part) => part.isNotEmpty).join(' ');
        var decision = PlaylistOnlineMatcher.evaluate(
          entry,
          await searchOnce(initialQuery) ?? const <OnlineSong>[],
        );
        if (decision.match == null) {
          _logRejection(
            initialQuery,
            entry,
            decision.rejectedCandidate,
            decision.rejection,
          );
          final fallbackTitle = _fallbackTitle(rawTitle);
          final primaryArtist = PlaylistOnlineMatcher.primaryArtist(rawArtist);
          final fallbackQuery = [
            fallbackTitle,
            if (primaryArtist.isNotEmpty) primaryArtist,
          ].where((part) => part.isNotEmpty).join(' ');
          if (!isCancelled() && fallbackQuery.isNotEmpty) {
            if (fallbackQuery != initialQuery) {
              decision = PlaylistOnlineMatcher.evaluate(
                entry,
                await searchOnce(fallbackQuery) ?? const <OnlineSong>[],
              );
              if (decision.match == null) {
                _logRejection(
                  fallbackQuery,
                  entry,
                  decision.rejectedCandidate,
                  decision.rejection,
                );
              }
            }
          }
        }
        if (decision.match != null) resolved[index] = decision.match!;
      }
      completed++;
      onProgress?.call(completed, entries.length);
    }
    return (matches: resolved, failures: failures);
  }

  static String _fallbackTitle(String title) =>
      PlaylistOnlineMatcher._fallbackTitle(title);

  static void _logRejection(
    String query,
    M3uEntry entry,
    OnlineSong? candidate,
    String? rejection,
  ) => PlaylistOnlineMatcher._logRejection(query, entry, candidate, rejection);
}
