import 'package:isar_community/isar.dart';
import 'package:looper_player/core/utils/ui_utils.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:looper_player/core/theme/app_assets.dart';
import 'package:looper_player/core/services/storage/db_service.dart';
import 'package:looper_player/core/utils/l10n.dart';
import 'package:looper_player/features/library/presentation/providers/library/library_notifier.dart';
import 'package:looper_player/features/online/presentation/online_providers.dart';
import 'package:looper_player/features/playback/presentation/providers/playback/playback_notifier.dart';

final _favoriteByPathProvider = StreamProvider.autoDispose.family<bool, String>(
  (ref, path) {
    if (Isar.getInstance() == null) return Stream.value(false);
    return DbService.isar.songs
        .filter()
        .pathEqualTo(path)
        .watch(fireImmediately: true)
        .map((matches) => matches.isNotEmpty && matches.first.isFavorite);
  },
);

class SongFavoriteButton extends ConsumerWidget {
  const SongFavoriteButton({super.key, required this.song});

  final Song song;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isCurrent = ref.watch(
      playbackProvider.select((s) => s.currentSong?.path == song.path),
    );
    final currentFav = isCurrent
        ? ref.watch(playbackProvider.select((s) => s.currentSong?.isFavorite))
        : null;
    final onlineFav = song.isOnline && song.videoId != null
        ? (ref.watch(onlineFavoriteVideoIdsProvider).value?.contains(
                song.videoId,
              ) ??
              false)
        : false;
    final favorite =
        currentFav ??
        ((ref.watch(_favoriteByPathProvider(song.path)).value ??
                song.isFavorite) ||
            onlineFav);
    return IconButton(
      tooltip: context.l10n.toggleFavorite,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 32, height: 36),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(
        favorite ? Icons.star_rounded : Icons.star_outline_rounded,
        size: 18,
        color: favorite
            ? Theme.of(context).colorScheme.primary
            : Colors.white.withValues(alpha: 0.5),
      ),
      onPressed: () => _toggle(ref, favorite),
    );
  }

  void _toggle(WidgetRef ref, bool currentFavorite) {
    if (ref.read(playbackProvider).currentSong?.path == song.path) {
      ref.read(playbackProvider.notifier).toggleFavorite();
    } else {
      song.isFavorite = currentFavorite;
      ref.read(libraryProvider.notifier).toggleFavorite(song);
    }
  }
}
