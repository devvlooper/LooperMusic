import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:looper_player/features/library/domain/models/models.dart';
import 'package:looper_player/features/online/data/parsers.dart';
import 'package:looper_player/features/playlists/data/m3u_parser.dart';
import 'package:looper_player/features/playlists/data/playlist_formats.dart';
import 'package:looper_player/features/playlists/data/playlist_online_matcher.dart';

void main() {
  group('CSV playlist parsing', () {
    test('supports common case-insensitive headers and quoted commas', () {
      final entries = PlaylistCsvParser.parse(
        'track NAME,ARTIST NAME(s),Album Name,Duration\r\n'
        '"A song, Pt. 2","Artist, Jr.","Album, Vol. 1",3:42\r\n',
      );

      expect(entries, hasLength(1));
      expect(entries.single.title, 'A song, Pt. 2');
      expect(entries.single.artist, 'Artist, Jr.');
      expect(entries.single.album, 'Album, Vol. 1');
      expect(entries.single.durationMs, 222000);
    });

    test('accepts title/song and artist aliases and a UTF-8 BOM', () {
      final entries = PlaylistCsvParser.parse(
        '\uFEFFSong,Artist,Duration\r\n'
        '"Song title","The Artist",214\r\n',
      );

      expect(entries.single.title, 'Song title');
      expect(entries.single.artist, 'The Artist');
      expect(entries.single.durationMs, 214000);
    });

    test('skips empty, malformed and incomplete rows', () {
      final entries = PlaylistCsvParser.parse(
        'Title,Artist,Duration\n'
        ',No title,90\n'
        '"unterminated,Artist,3:00\n'
        'Valid,Artist,not-a-duration\n',
      );

      expect(entries, hasLength(1));
      expect(entries.single.title, 'Valid');
      expect(entries.single.durationMs, isNull);
    });

    test('CSV is a supported playlist extension', () {
      expect(PlaylistFormats.isSupported('mix.CSV'), isTrue);
      expect(
        PlaylistFormats.parse(
          'mix.csv',
          _bytes('Title,Artist\nSong,Performer'),
        ),
        hasLength(1),
      );
    });

    test('reads album artist headers for local matching', () {
      final entries = PlaylistCsvParser.parse(
        'Title,Artist,Album Artist,Album,Duration\n'
        'Vasudeva Vasudeva,,M. S. Subbulakshmi,Classical Collection,180\n',
      );
      expect(entries.single.artist, isNull);
      expect(entries.single.albumArtist, 'M. S. Subbulakshmi');
      expect(entries.single.album, 'Classical Collection');
    });
  });

  group('M3U metadata parsing', () {
    test('extracts EXTINF duration and artist/title for stream entries', () {
      const m3u =
          '#EXTM3U\n#EXTINF:203,Artist Name - Track Name\n'
          'https://stream.example/track?id=1\n';

      expect(M3uParser.parse(m3u), isEmpty);
      final entries = M3uParser.parse(m3u, includeStreams: true);
      expect(entries, hasLength(1));
      expect(entries.single.path, 'https://stream.example/track?id=1');
      expect(entries.single.title, 'Track Name');
      expect(entries.single.artist, 'Artist Name');
      expect(entries.single.durationMs, 203000);
    });
  });

  group('local playlist matching', () {
    test(
      'matches normalized title, artist delimiters, album artist and duration',
      () {
        final song = Song()
          ..path = '/music/rasaali.flac'
          ..title = 'Café Rasaali'
          ..artist = 'Sashaa Thirupati'
          ..album = 'Think Indie'
          ..duration = 200000
          ..dateAdded = DateTime(2026);
        final matcher = M3uSongMatcher(
          [song],
          albumArtists: {'Think Indie': 'Sathyaprakash'},
        );
        final entry = M3uEntry(
          path: '',
          title: 'Cafe Rasaali - From "Think Indie"',
          artist: 'Sathyaprakash;Sashaa Thirupati',
          albumArtist: 'Sathyaprakash',
          album: 'Think Indie',
          durationMs: 202000,
        );

        final result = matcher.matchWithDiagnostics(entry);
        expect(result.song?.path, song.path);
        expect(result.kind, M3uSongMatchKind.metadata);
        expect(result.titleCandidateCount, 1);
      },
    );

    test('uses matching album artist to resolve equal local candidates', () {
      final matchingAlbumArtist = Song()
        ..path = '/music/collection-a/shared.flac'
        ..title = 'Shared Song'
        ..artist = 'Performer'
        ..album = 'Collection A'
        ..dateAdded = DateTime(2026);
      final otherAlbumArtist = Song()
        ..path = '/music/collection-b/shared.mp3'
        ..title = 'Shared Song'
        ..artist = 'Performer'
        ..album = 'Collection B'
        ..dateAdded = DateTime(2026);
      final matcher = M3uSongMatcher(
        [otherAlbumArtist, matchingAlbumArtist],
        albumArtists: {
          'Collection A': 'M. S. Subbulakshmi',
          'Collection B': 'Someone Else',
        },
      );

      final result = matcher.matchWithDiagnostics(
        const M3uEntry(
          path: '',
          title: 'Shared Song',
          artist: 'Performer',
          albumArtist: 'M.s. Subbulakshmi',
        ),
      );
      expect(result.song?.path, matchingAlbumArtist.path);
      expect(result.kind, M3uSongMatchKind.metadata);
    });

    test(
      'keeps equal local candidates ambiguous regardless of file format',
      () {
        final flac = Song()
          ..path = '/music/a/shared.flac'
          ..title = 'Shared Song'
          ..artist = 'Performer'
          ..album = 'Collection'
          ..dateAdded = DateTime(2026);
        final mp3 = Song()
          ..path = '/music/b/shared.mp3'
          ..title = 'Shared Song'
          ..artist = 'Performer'
          ..album = 'Collection'
          ..dateAdded = DateTime(2026);

        final result = M3uSongMatcher([flac, mp3]).matchWithDiagnostics(
          const M3uEntry(path: '', title: 'Shared Song', artist: 'Performer'),
        );
        expect(result.song, isNull);
        expect(result.rejection, 'ambiguous local title/artist candidates');
      },
    );

    test(
      'normalizes file URIs and reports missing-index vs rejected candidates',
      () {
        final pathSong = Song()
          ..path = '/music/Shared Track.flac'
          ..title = 'Shared Track'
          ..artist = 'Artist'
          ..dateAdded = DateTime(2026);
        final matcher = M3uSongMatcher([pathSong]);
        final fileUriEntry = M3uParser.parse(
          '#EXTM3U\n#EXTINF:180,Artist - Shared Track\n'
          'file:///music/Shared%20Track.flac',
        ).single;
        expect(
          matcher.matchWithDiagnostics(fileUriEntry).kind,
          M3uSongMatchKind.path,
        );

        final indexedWrongArtist = matcher.matchWithDiagnostics(
          const M3uEntry(
            path: '',
            title: 'Shared Track',
            artist: 'Someone Else',
          ),
        );
        expect(indexedWrongArtist.song, isNull);
        expect(indexedWrongArtist.hadIndexedCandidates, isTrue);
        expect(indexedWrongArtist.rejection, contains('artist'));

        final absent = M3uSongMatcher(const []).matchWithDiagnostics(
          const M3uEntry(path: '', title: 'Not Indexed', artist: 'Artist'),
        );
        expect(absent.song, isNull);
        expect(absent.hadIndexedCandidates, isFalse);
        expect(absent.rejection, contains('not present'));
      },
    );

    test('unindexed local miss remains eligible for online fallback', () async {
      final entry = M3uEntry(
        path: '',
        title: 'Uyir Uruvaatha',
        artist: 'Sam C.S.;Sathyaprakash;Chinmayi',
        durationMs: 190000,
      );
      final local = M3uSongMatcher(const []).matchWithDiagnostics(entry);
      expect(local.song, isNull);
      expect(local.hadIndexedCandidates, isFalse);

      final online =
          await PlaylistOnlineResolver(requestInterval: Duration.zero).resolve(
            [entry],
            search: (_) async => [
              _onlineSong(
                id: 'uyir-online',
                title: 'Uyir Uruvaatha',
                artist: null,
                duration: 191000,
              ),
            ],
            isCancelled: () => false,
          );
      expect(online.matches[0]?.videoId, 'uyir-online');
    });
  });

  group('online playlist matching', () {
    test(
      'requires matching normalized title and artist, then ranks duration',
      () {
        final entry = M3uEntry(
          path: '',
          title: 'The Song (Official Audio)',
          artist: 'A. Performer',
          durationMs: 180000,
        );
        final wrongDuration = _onlineSong(
          id: 'wrong-duration',
          title: 'The Song',
          artist: 'A. Performer',
          duration: 200000,
        );
        final right = _onlineSong(
          id: 'right',
          title: 'The Song',
          artist: 'A. Performer',
          duration: 181000,
        );
        final wrongArtist = _onlineSong(
          id: 'wrong-artist',
          title: 'The Song',
          artist: 'Other Performer',
          duration: 180000,
        );

        expect(
          PlaylistOnlineMatcher.bestMatch(entry, [
            wrongDuration,
            wrongArtist,
            right,
          ])?.videoId,
          'right',
        );
      },
    );

    test(
      'strips export noise and folds diacritics, quotes, and ampersands',
      () {
        for (final noisy in [
          'A Song (feat. Guest Artist)',
          'A Song [feat. Guest Artist]',
          'A Song ft. Guest Artist',
          'A Song (Official Video)',
          'A Song (Lyric Video)',
          'A Song (Official Audio)',
          'A Song (Audio)',
          'A Song (Remastered 2020)',
          'A Song (From "An Album")',
        ]) {
          expect(
            PlaylistOnlineMatcher.normalize(noisy),
            'a song',
            reason: noisy,
          );
        }

        expect(
          PlaylistOnlineMatcher.normalize('Beyoncé & O’Connor'),
          PlaylistOnlineMatcher.normalize('Beyonce and OConnor'),
        );
      },
    );

    test('normalizes part labels and enforces explicit recording versions', () {
      expect(
        PlaylistOnlineMatcher.normalize('Dekha Ek Khwab, Pt. 1'),
        'dekha ek khwab',
      );
      final partOne = M3uEntry(
        path: '',
        title: 'Dekha Ek Khwab, Pt. 1',
        artist: 'Kishore Kumar',
      );
      expect(
        PlaylistOnlineMatcher.bestMatch(partOne, [
          _onlineSong(
            id: 'without-part-tag',
            title: 'Dekha Ek Khwab',
            artist: 'Kishore Kumar',
          ),
        ])?.videoId,
        'without-part-tag',
      );
      expect(
        PlaylistOnlineMatcher.evaluate(partOne, [
          _onlineSong(
            id: 'different-part',
            title: 'Dekha Ek Khwab, Pt. 2',
            artist: 'Kishore Kumar',
          ),
        ]).rejection,
        'part mismatch',
      );

      final solo = M3uEntry(
        path: '',
        title: 'A Song (Solo Version)',
        artist: 'Artist A',
      );
      expect(
        PlaylistOnlineMatcher.bestMatch(solo, [
          _onlineSong(
            id: 'same-version',
            title: 'A Song Solo Version',
            artist: 'Artist A',
          ),
        ])?.videoId,
        'same-version',
      );
      expect(
        PlaylistOnlineMatcher.evaluate(solo, [
          _onlineSong(id: 'original', title: 'A Song', artist: 'Artist A'),
        ]).rejection,
        contains('modifier mismatch'),
      );
      expect(
        PlaylistOnlineMatcher.bestMatch(
          M3uEntry(
            path: '',
            title: 'A Song Female Version',
            artist: 'Artist A',
          ),
          [
            _onlineSong(
              id: 'solo-version',
              title: 'A Song Solo Version',
              artist: 'Artist A',
            ),
          ],
        ),
        isNull,
      );
    });

    test(
      'matches dotted initials and one-character long-title spelling drift',
      () {
        final initialEntry = M3uEntry(
          path: '',
          title: 'Ganesha Pancharathnam',
          artist: 'M.S. Subbulakshmi; Radha Vishwanathan',
        );
        expect(
          PlaylistOnlineMatcher.bestMatch(initialEntry, [
            _onlineSong(
              id: 'dotted-initials',
              title: 'Ganesha Pancharathnam',
              artist: 'M.s. Subbulakshmi, Radha Vishwanathan',
            ),
          ])?.videoId,
          'dotted-initials',
        );

        final spellingEntry = M3uEntry(
          path: '',
          title: 'Naan Erikkarai',
          artist: 'Ilaiyaraaja',
        );
        expect(
          PlaylistOnlineMatcher.bestMatch(spellingEntry, [
            _onlineSong(
              id: 'spelling-drift',
              title: 'Naan Erikkarri',
              artist: 'Ilaiyaraaja',
            ),
          ])?.videoId,
          'spelling-drift',
        );
        expect(
          PlaylistOnlineMatcher.bestMatch(spellingEntry, [
            _onlineSong(
              id: 'wrong-title',
              title: 'Naan Oru Sindhu',
              artist: 'Ilaiyaraaja',
            ),
          ]),
          isNull,
        );
      },
    );

    test('matches primary artist and strong overlap across artist lists', () {
      final primaryEntry = M3uEntry(
        path: '',
        title: 'A Song',
        artist: 'Artist A, Artist B',
      );
      expect(
        PlaylistOnlineMatcher.bestMatch(primaryEntry, [
          _onlineSong(id: 'primary', title: 'A Song', artist: 'Artist A'),
        ])?.videoId,
        'primary',
      );

      final reorderedEntry = M3uEntry(
        path: '',
        title: 'A Song',
        artist: 'Artist A; Artist B',
      );
      expect(
        PlaylistOnlineMatcher.bestMatch(reorderedEntry, [
          _onlineSong(
            id: 'collaboration',
            title: 'A Song',
            artist: 'Artist B & Artist A',
          ),
        ])?.videoId,
        'collaboration',
      );
    });

    test('splits pipe and semicolon artist lists and accepts exact overlap', () {
      final semicolonEntry = M3uEntry(
        path: '',
        title: 'Aaj Se Teri',
        artist: 'Amit Trivedi;Arijit Singh',
      );
      expect(
        PlaylistOnlineMatcher.bestMatch(semicolonEntry, [
          _onlineSong(
            id: 'arijit',
            title: 'Aaj Se Teri',
            artist: 'Arijit Singh',
          ),
        ])?.videoId,
        'arijit',
      );
      expect(
        PlaylistOnlineMatcher.primaryArtist(semicolonEntry.artist),
        'Amit Trivedi',
      );
      expect(
        PlaylistOnlineMatcher.primaryArtist('Artist A x Artist B'),
        'Artist A',
      );

      final pipeEntry = M3uEntry(
        path: '',
        title: 'Dagabaaz Re',
        artist:
            'Rahat Fateh Ali Khan | Shreya Ghoshal | Back Up Vocal : Shadab Faridi',
      );
      expect(
        PlaylistOnlineMatcher.bestMatch(pipeEntry, [
          _onlineSong(
            id: 'shreya',
            title: 'Dagabaaz Re',
            artist: 'Shreya Ghoshal',
          ),
        ])?.videoId,
        'shreya',
      );
      expect(
        PlaylistOnlineMatcher.bestMatch(pipeEntry, [
          _onlineSong(
            id: 'backup-vocal',
            title: 'Dagabaaz Re',
            artist: 'Shadab Faridi',
          ),
        ])?.videoId,
        'backup-vocal',
      );
    });

    test('normalizes soundtrack From tags and still rejects wrong artists', () {
      final entry = M3uEntry(
        path: '',
        title: 'Radhimaa - From "Think Indie"',
        artist: 'Sathyaprakash',
      );
      expect(PlaylistOnlineMatcher.normalize(entry.title!), 'radhimaa');
      expect(
        PlaylistOnlineMatcher.normalize(
          'Radhimaa [From "Think Indie"] (feat. Sai Smriti)',
        ),
        'radhimaa',
      );
      expect(
        PlaylistOnlineMatcher.bestMatch(entry, [
          _onlineSong(
            id: 'wrong-artist',
            title: 'Radhimaa [From "Think Indie"] (feat. Sai Smriti)',
            artist: 'Someone Else',
          ),
        ]),
        isNull,
      );
      expect(
        PlaylistOnlineMatcher.bestMatch(entry, [
          _onlineSong(
            id: 'same-title',
            title: 'Radhimaa [From "Think Indie"] (feat. Sai Smriti)',
            artist: 'Sathyaprakash',
          ),
        ])?.videoId,
        'same-title',
      );
    });

    test('uses one cleaned-title primary-artist fallback query', () async {
      final entry = M3uEntry(
        path: '',
        title: 'A Song (Official Audio) (Album Version)',
        artist: 'Artist A, Artist B',
      );
      final queries = <String>[];
      final result =
          await PlaylistOnlineResolver(requestInterval: Duration.zero).resolve(
            [entry],
            search: (query) async {
              queries.add(query);
              if (queries.length == 1) {
                return [
                  _onlineSong(
                    id: 'wrong-artist',
                    title: 'A Song',
                    artist: 'Someone Else',
                  ),
                ];
              }
              return [
                _onlineSong(
                  id: 'fallback-match',
                  title: 'A Song',
                  artist: 'Artist A',
                ),
              ];
            },
            isCancelled: () => false,
          );

      expect(queries, [
        'A Song (Official Audio) (Album Version) Artist A, Artist B',
        'A Song Artist A',
      ]);
      expect(result.matches[0]?.videoId, 'fallback-match');

      final strictFallback =
          await PlaylistOnlineResolver(requestInterval: Duration.zero).resolve(
            [entry],
            search: (query) async => [
              _onlineSong(
                id: 'wrong-artist',
                title: 'A Song',
                artist: 'Someone Else',
              ),
            ],
            isCancelled: () => false,
          );
      expect(strictFallback.matches, isEmpty);
    });

    test('rejects remix and cover results for an unmodified original', () {
      final original = M3uEntry(path: '', title: 'A Song', artist: 'Artist A');
      expect(
        PlaylistOnlineMatcher.evaluate(original, [
          _onlineSong(id: 'remix', title: 'A Song Remix', artist: 'Artist A'),
        ]).rejection,
        contains('modifier mismatch'),
      );
      expect(
        PlaylistOnlineMatcher.bestMatch(original, [
          _onlineSong(id: 'cover', title: 'A Song Cover', artist: 'Artist A'),
        ]),
        isNull,
      );
      expect(
        PlaylistOnlineMatcher.bestMatch(
          M3uEntry(path: '', title: 'A Song Remix', artist: 'Artist A'),
          [
            _onlineSong(
              id: 'matching-remix',
              title: 'A Song Remix',
              artist: 'Artist A',
            ),
          ],
        )?.videoId,
        'matching-remix',
      );
    });

    test(
      'allows up to 18 seconds duration difference for exact title and artist',
      () {
        final entry = M3uEntry(
          path: '',
          title: 'A Song',
          artist: 'Artist A',
          durationMs: 180000,
        );
        expect(
          PlaylistOnlineMatcher.bestMatch(entry, [
            _onlineSong(
              id: 'within-tolerance',
              title: 'A Song',
              artist: 'Artist A',
              duration: 197000,
            ),
          ])?.videoId,
          'within-tolerance',
        );
        expect(
          PlaylistOnlineMatcher.bestMatch(entry, [
            _onlineSong(
              id: 'too-long',
              title: 'A Song',
              artist: 'Artist A',
              duration: 199000,
            ),
          ]),
          isNull,
        );
      },
    );

    test(
      'canonicalizes dotted and merged artist initials and repeated titles',
      () {
        final entry = M3uEntry(
          path: '',
          title: 'Vasudeva Vasudeva',
          artist: 'M. S. Subbulakshmi',
          durationMs: 180000,
        );
        expect(PlaylistOnlineMatcher.normalize(entry.title!), 'vasudeva');
        expect(
          PlaylistOnlineMatcher.bestMatch(entry, [
            _onlineSong(
              id: 'merged-initials',
              title: 'Vasudeva Mssubbulakshmi',
              artist: 'M S Subbulakshmi',
              duration: 182000,
            ),
          ])?.videoId,
          'merged-initials',
        );
        expect(
          PlaylistOnlineMatcher.bestMatch(
            M3uEntry(
              path: '',
              title: 'Rasaali',
              artist: 'C. S.',
              durationMs: 180000,
            ),
            [
              _onlineSong(
                id: 'compact-initials',
                title: 'Rasaali',
                artist: 'CS',
                duration: 180000,
              ),
            ],
          )?.videoId,
          'compact-initials',
        );
        expect(
          PlaylistOnlineMatcher.normalize('Uyir Uruvaatha Uyir Uruvaatha'),
          'uyir uruvaatha',
        );
      },
    );

    test(
      'online fallback query collapses repeated soundtrack titles',
      () async {
        final entry = M3uEntry(
          path: '',
          title: 'Vasudeva Vasudeva',
          artist: 'M. S. Subbulakshmi',
          durationMs: 180000,
        );
        final queries = <String>[];
        final result =
            await PlaylistOnlineResolver(
              requestInterval: Duration.zero,
            ).resolve(
              [entry],
              search: (query) async {
                queries.add(query);
                if (queries.length == 1) return const [];
                return [
                  _onlineSong(
                    id: 'vasudeva',
                    title: 'Vasudeva Mssubbulakshmi',
                    artist: null,
                    duration: 181000,
                  ),
                ];
              },
              isCancelled: () => false,
            );
        expect(queries.last, 'Vasudeva M. S. Subbulakshmi');
        expect(result.matches[0]?.videoId, 'vasudeva');
      },
    );

    test(
      'allows missing or truncated candidate artist only with duration guard',
      () {
        final entry = M3uEntry(
          path: '',
          title: 'Vasudeva Vasudeva',
          artist: 'M. S. Subbulakshmi',
          durationMs: 180000,
        );
        final missingArtist = _onlineSong(
          id: 'missing-artist',
          title: 'Vasudeva Mssubbulakshmi',
          artist: null,
          duration: 180000,
        );
        expect(
          PlaylistOnlineMatcher.bestMatch(entry, [missingArtist])?.videoId,
          'missing-artist',
        );
        expect(
          PlaylistOnlineMatcher.bestMatch(entry, [
            _onlineSong(
              id: 'wrong-duration',
              title: 'Vasudeva Mssubbulakshmi',
              artist: null,
              duration: 205000,
            ),
          ]),
          isNull,
        );
        expect(
          PlaylistOnlineMatcher.bestMatch(entry, [
            _onlineSong(
              id: 'truncated-artist',
              title: 'Vasudeva',
              artist: 'M S Subbu',
              duration: 181000,
            ),
          ])?.videoId,
          'truncated-artist',
        );
        expect(
          PlaylistOnlineMatcher.bestMatch(entry, [
            _onlineSong(
              id: 'truncated-wrong-duration',
              title: 'Vasudeva',
              artist: 'M S Subbu',
              duration: 205000,
            ),
          ]),
          isNull,
        );
      },
    );

    test(
      'accepts a listed secondary artist but rejects a common-title impostor',
      () {
        final entry = M3uEntry(
          path: '',
          title: 'Rasaali',
          artist: 'Sathyaprakash;Sashaa Thirupati',
          durationMs: 200000,
        );
        expect(
          PlaylistOnlineMatcher.bestMatch(entry, [
            _onlineSong(
              id: 'secondary-credit',
              title: 'Rasaali',
              artist: 'Sashaa Thirupati',
              duration: 201000,
            ),
          ])?.videoId,
          'secondary-credit',
        );
        expect(
          PlaylistOnlineMatcher.bestMatch(entry, [
            _onlineSong(
              id: 'missing-provider-artist',
              title: 'Rasaali',
              artist: null,
              duration: 201000,
            ),
          ])?.videoId,
          'missing-provider-artist',
        );

        expect(
          PlaylistOnlineMatcher.bestMatch(
            M3uEntry(
              path: '',
              title: 'Home',
              artist: 'The Artist',
              durationMs: 200000,
            ),
            [
              _onlineSong(
                id: 'wrong-artist',
                title: 'Home',
                artist: 'Someone Else',
                duration: 200000,
              ),
            ],
          ),
          isNull,
        );

        expect(
          PlaylistOnlineMatcher.bestMatch(
            M3uEntry(
              path: '',
              title: 'Home',
              artist: 'The Artist;Second Artist',
              durationMs: 200000,
            ),
            [
              _onlineSong(
                id: 'foreign-secondary',
                title: 'Home',
                artist: 'The Artist;Someone Else',
                duration: 200000,
              ),
            ],
          ),
          isNull,
        );
      },
    );

    test('does not accept a title-only fuzzy or wrong-title result', () {
      final entry = M3uEntry(path: '', title: 'A Song', artist: 'An Artist');
      expect(
        PlaylistOnlineMatcher.bestMatch(entry, [
          _onlineSong(id: 'fuzzy', title: 'A Song Live', artist: 'An Artist'),
          _onlineSong(id: 'wrong', title: 'A Song', artist: 'Someone Else'),
        ]),
        isNull,
      );
      expect(
        PlaylistOnlineMatcher.bestMatch(
          M3uEntry(
            path: '',
            title: 'Beautiful Erikkarai',
            artist: 'Ilaiyaraaja',
          ),
          [
            _onlineSong(
              id: 'multiple-title-errors',
              title: 'Beautifal Erikkarri',
              artist: 'Ilaiyaraaja',
            ),
          ],
        ),
        isNull,
      );
    });

    test('rejects ambiguous title-only results without artist or duration', () {
      final entry = M3uEntry(path: '', title: 'A Song');
      expect(
        PlaylistOnlineMatcher.bestMatch(entry, [
          _onlineSong(id: 'version-a', title: 'A Song', artist: 'Artist A'),
          _onlineSong(id: 'version-b', title: 'A Song', artist: 'Artist B'),
        ]),
        isNull,
      );
    });

    test(
      'paces work sequentially, caches duplicate queries and can cancel',
      () async {
        final resolver = PlaylistOnlineResolver(requestInterval: Duration.zero);
        final entries = [
          M3uEntry(path: '', title: 'Song', artist: 'Artist'),
          M3uEntry(path: '', title: 'Song', artist: 'Artist'),
          M3uEntry(path: '', title: 'Another Song', artist: 'Artist'),
        ];
        var requests = 0;
        var cancelled = false;

        final result = await resolver.resolve(
          entries,
          search: (query) async {
            requests++;
            return [
              _onlineSong(
                id: query.startsWith('Song ') ? 'song' : 'another',
                title: query.startsWith('Song ') ? 'Song' : 'Another Song',
                artist: 'Artist',
              ),
            ];
          },
          isCancelled: () => cancelled,
          onProgress: (completed, _) {
            if (completed == 2) cancelled = true;
          },
        );

        expect(requests, 1);
        expect(result.matches.keys, [0, 1]);
        expect(result.failures, 0);
      },
    );
  });
}

OnlineSong _onlineSong({
  required String id,
  required String title,
  required String? artist,
  int? duration,
}) =>
    OnlineSong(videoId: id, title: title, artist: artist, durationMs: duration);

/// Keep these tests independent of the playlist files' file-system encoding.
Uint8List _bytes(String value) => Uint8List.fromList(utf8.encode(value));
