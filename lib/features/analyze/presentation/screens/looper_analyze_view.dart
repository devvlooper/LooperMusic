import 'package:looper_player/core/motion/looper_scroll_physics.dart';
import 'package:looper_player/core/utils/ui_utils.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:looper_player/core/theme/app_fonts.dart';
import 'package:looper_player/core/providers/navigation_provider.dart';
import 'package:looper_player/features/analyze/domain/analyze_models.dart';
import 'package:looper_player/features/analyze/presentation/providers/analyze_notifier.dart';
import 'package:looper_player/features/analyze/presentation/widgets/analyze_activity_heatmap.dart';
import 'package:looper_player/features/analyze/presentation/widgets/analyze_share_sheet.dart';
import 'package:looper_player/features/analyze/presentation/widgets/analyze_common.dart';
import 'package:looper_player/features/analyze/presentation/widgets/analyze_genre_donut.dart';
import 'package:looper_player/features/analyze/presentation/widgets/analyze_hero_card.dart';
import 'package:looper_player/features/analyze/presentation/widgets/analyze_highlights.dart';
import 'package:looper_player/features/analyze/presentation/widgets/analyze_overview.dart';
import 'package:looper_player/features/analyze/presentation/widgets/analyze_top_albums_section.dart';
import 'package:looper_player/features/analyze/presentation/widgets/analyze_top_artists_section.dart';
import 'package:looper_player/features/analyze/presentation/widgets/analyze_top_songs_section.dart';
import 'package:looper_player/features/analyze/presentation/widgets/analyze_trend_chart.dart';
import 'package:looper_player/features/analyze/presentation/widgets/staggered_reveal.dart';
import 'package:looper_player/features/playback/presentation/providers/playback/playback_notifier.dart';
import 'package:looper_player/features/settings/presentation/widgets/style_sheet_controls.dart';
import 'package:looper_player/ui/android/widgets/premium_section.dart';
import 'package:looper_player/ui/widgets/common/empty_state_card.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:looper_player/core/utils/l10n.dart';
import 'package:looper_player/core/services/haptics/app_haptics.dart';

import 'package:looper_player/core/theme/app_tokens.dart';

/// Looper Analyze — a personal listening "report card": top played songs,
/// top artists/albums/genres, and time-based insights (trend, streaks,
/// activity pattern) derived from [analyzeSnapshotProvider].
class LooperAnalyzeView extends ConsumerWidget {
  const LooperAnalyzeView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // All time decides whether there is anything to show at all.
    final total = ref.watch(analyzeSnapshotProvider);
    final snapshot = ref.watch(analyzePeriodSnapshotProvider);
    final accent = Theme.of(context).colorScheme.primary;
    final l10n = context.l10n;
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop &&
            ref.read(appNavigationProvider).activeItem == NavItem.analyze) {
          ref.read(appNavigationProvider.notifier).goBack();
        }
      },
      child: Material(
        color: Colors.transparent,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: DefaultTabController(
              length: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Header(snapshot: snapshot),
                  // Nothing while reading, so "no history" never flashes.
                  if (total.isLoading)
                    const Spacer()
                  else if (!total.hasHistory)
                    Expanded(
                      child: EmptyStateCard(
                        icon: LucideIcons.barChart3,
                        title: l10n.noListeningHistoryYet,
                        subtitle: l10n.noListeningHistoryYetDesc,
                        accentColor: accent,
                      ),
                    )
                  else ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.s16,
                      ),
                      child: StyleSegmentedChoice<AnalyzePeriod>(
                        values: AnalyzePeriod.values,
                        selected: ref.watch(analyzePeriodChoiceProvider),
                        label: (period) => analyzePeriodLabel(context, period),
                        accent: accent,
                        onSelected: ref
                            .read(analyzePeriodChoiceProvider.notifier)
                            .set,
                      ),
                    ),
                    TabBar(
                      indicatorColor: accent,
                      labelColor: Colors.white,
                      unselectedLabelColor: Colors.white60,
                      dividerColor: Colors.white10,
                      onTap: (_) => AppHaptics.selection(),
                      tabs: [
                        Tab(text: l10n.analyzeOverview),
                        Tab(text: l10n.analyzeTop),
                        Tab(text: l10n.analyzeHabits),
                      ],
                    ),
                    Expanded(
                      child: snapshot.isLoading
                          ? const SizedBox.shrink()
                          : TabBarView(
                              children: [
                                for (final sections in _tabs(
                                  ref,
                                  snapshot,
                                  accent,
                                ))
                                  snapshot.hasHistory
                                      ? _TabBody(sections: sections)
                                      : EmptyStateCard(
                                          icon: LucideIcons.barChart3,
                                          title: l10n.analyzeNothingInPeriod,
                                          subtitle:
                                              l10n.noListeningHistoryYetDesc,
                                          accentColor: accent,
                                        ),
                              ],
                            ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Overview, Top and Habits, in that order.
  List<List<Widget>> _tabs(
    WidgetRef ref,
    AnalyzeSnapshot snapshot,
    Color accent,
  ) {
    final songs = snapshot.topSongs;
    return [
      [
        if (songs.isNotEmpty)
          AnalyzeHeroCard(
            stat: songs.first,
            accent: accent,
            onPlay: () => ref
                .read(playbackProvider.notifier)
                .setPlaylist(songs.map((s) => s.song).toList()),
          ),
        AnalyzeOverview(snapshot: snapshot, accent: accent),
        AnalyzeHighlights(snapshot: snapshot, accent: accent),
      ],
      [
        if (songs.isNotEmpty)
          AnalyzeTopSongsSection(topSongs: songs, accent: accent),
        if (snapshot.topArtists.isNotEmpty)
          AnalyzeTopArtistsSection(
            topArtists: snapshot.topArtists,
            accent: accent,
          ),
        if (snapshot.topAlbums.isNotEmpty)
          AnalyzeTopAlbumsSection(
            topAlbums: snapshot.topAlbums,
            accent: accent,
          ),
        if (snapshot.topGenres.isNotEmpty)
          AnalyzeGenreDonut(genres: snapshot.topGenres),
      ],
      [
        AnalyzeTrendChart(
          dailyCounts: snapshot.dailyCounts,
          accent: accent,
          period: snapshot.period,
        ),
        AnalyzeActivityHeatmap(grid: snapshot.activityGrid, accent: accent),
      ],
    ];
  }
}

class _TabBody extends StatelessWidget {
  const _TabBody({required this.sections});

  final List<Widget> sections;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.s16,
        AppSpacing.s16,
        AppSpacing.s16,
        160,
      ),
      physics: const LooperScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      // Kept readable on tablets and in landscape.
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < sections.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 26),
                  child: StaggeredReveal(
                    delay: Duration(milliseconds: 60 * i),
                    child: sections[i],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends ConsumerWidget {
  final AnalyzeSnapshot snapshot;
  const _Header({required this.snapshot});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.s16,
        AppSpacing.s16,
        AppSpacing.s16,
        AppSpacing.s12,
      ),
      child: Row(
        children: [
          PremiumSection(
            borderRadius: BorderRadius.circular(AppRadius.xxxl),
            width: 48,
            height: 48,
            useExpanded: false,
            forceNoBlur: true,
            onTap: () {
              AppHaptics.light();
              ref.read(appNavigationProvider.notifier).goBack();
            },
            child: const Icon(
              LucideIcons.arrowLeft,
              color: Colors.white,
              size: 20,
            ),
          ),
          const SizedBox(width: AppSpacing.s14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.l10n.looperAnalyze,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppFonts.jostStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    letterSpacing: -0.5,
                  ),
                ),
                if (snapshot.hasHistory)
                  Text(
                    snapshot.period == AnalyzePeriod.all
                        ? context.l10n.analyzeAllTimeSongs(
                            snapshot.uniqueSongsPlayed,
                          )
                        : context.l10n.analyzePlaysAndSongs(
                            snapshot.totalPlays,
                            snapshot.uniqueSongsPlayed,
                          ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppFonts.jostStyle(
                      color: Colors.white.withValues(alpha: 0.5),
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
          if (snapshot.hasHistory)
            PremiumSection(
              borderRadius: BorderRadius.circular(AppRadius.xxxl),
              width: 48,
              height: 48,
              useExpanded: false,
              forceNoBlur: true,
              onTap: () {
                AppHaptics.light();
                showAnalyzeShareSheet(context, snapshot);
              },
              child: Tooltip(
                message: context.l10n.analyzeShare,
                child: const Icon(
                  LucideIcons.share2,
                  color: Colors.white,
                  size: 20,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
