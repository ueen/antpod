// lib/episode_tile.dart
import 'dart:math' as math;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'app_database.dart';
import 'cover_image.dart';
import 'download_provider.dart';
import 'download_service.dart';
import 'l10n/app_localizations.dart';
import 'player_provider.dart';
import 'share_utils.dart';
import 'network.dart';

// ─── WiFi download helper ─────────────────────────────────────────────────────

/// Check connectivity and either download immediately (WiFi/ethernet) or show
/// a bottom sheet asking the user whether to download now or queue for WiFi.
Future<void> triggerDownload({
  required BuildContext context,
  required Episode episode,
  required AppDatabase db,
  required DownloadProvider downloads,
}) async {
  final result = await Connectivity().checkConnectivity();
  final isWifi = result.isUnmetered;
  final hasConnection = !result.isOffline;

  if (!context.mounted) return;

  if (isWifi) {
    final taskId = await DownloadService.downloadEpisode(
      episodeId: episode.id, audioUrl: episode.audioUrl,
      episodeTitle: episode.title, db: db,
    );
    if (taskId != null) downloads.trackDownload(taskId, episodeId: episode.id, title: episode.title);
    return;
  }

  // No connection at all — only offer WiFi queue
  if (!hasConnection) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _NoConnectionSheet(
        onSaveForWifi: () {
          Navigator.pop(ctx);
          db.markForDownload(episode.id);
        },
        onCancel: () => Navigator.pop(ctx),
      ),
    );
    return;
  }

  // Mobile data — ask the user
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _WifiDownloadSheet(
      onDownloadNow: () async {
        Navigator.pop(ctx);
        final taskId = await DownloadService.downloadEpisode(
          episodeId: episode.id, audioUrl: episode.audioUrl,
          episodeTitle: episode.title, db: db,
        );
        if (taskId != null) downloads.trackDownload(taskId, episodeId: episode.id, title: episode.title);
      },
      onSaveForWifi: () {
        Navigator.pop(ctx);
        db.markForDownload(episode.id);
      },
      onCancel: () => Navigator.pop(ctx),
    ),
  );
}

// ─── WiFi download bottom sheet ───────────────────────────────────────────────

class _WifiDownloadSheet extends StatelessWidget {
  final VoidCallback onDownloadNow;
  final VoidCallback onSaveForWifi;
  final VoidCallback onCancel;

  const _WifiDownloadSheet({
    required this.onDownloadNow,
    required this.onSaveForWifi,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      padding: EdgeInsets.fromLTRB(
          24, 16, 24, MediaQuery.of(context).padding.bottom + 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 36, height: 4, margin: const EdgeInsets.only(bottom: 20),
            decoration: BoxDecoration(
                color: cs.outlineVariant,
                borderRadius: BorderRadius.circular(2)),
          ),
          Icon(Icons.wifi_off_rounded, size: 40, color: cs.onSurfaceVariant),
          const SizedBox(height: 10),
          Text(l10n.noWifi,
              style: TextStyle(
                  fontSize: 17, fontWeight: FontWeight.w700,
                  color: cs.onSurface)),
          const SizedBox(height: 4),
          Text(l10n.onMobileData,
              style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant)),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: onSaveForWifi,
              child: Text(l10n.saveForWifi),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: onDownloadNow,
              child: Text(l10n.downloadNow),
            ),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: onCancel,
            child: Text(l10n.cancel),
          ),
        ],
      ),
    );
  }
}

class _NoConnectionSheet extends StatelessWidget {
  final VoidCallback onSaveForWifi;
  final VoidCallback onCancel;

  const _NoConnectionSheet({required this.onSaveForWifi, required this.onCancel});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      padding: EdgeInsets.fromLTRB(
          24, 16, 24, MediaQuery.of(context).padding.bottom + 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 36, height: 4, margin: const EdgeInsets.only(bottom: 20),
            decoration: BoxDecoration(
                color: cs.outlineVariant, borderRadius: BorderRadius.circular(2)),
          ),
          Icon(Icons.signal_wifi_off_rounded, size: 40, color: cs.onSurfaceVariant),
          const SizedBox(height: 10),
          Text(l10n.noConnection,
              style: TextStyle(
                  fontSize: 17, fontWeight: FontWeight.w700, color: cs.onSurface)),
          const SizedBox(height: 4),
          Text(l10n.offlineSub,
              style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant)),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: onSaveForWifi,
              child: Text(l10n.saveForWifi),
            ),
          ),
          const SizedBox(height: 4),
          TextButton(onPressed: onCancel, child: Text(l10n.cancel)),
        ],
      ),
    );
  }
}

const _kFinishedOpacity = 0.45;

class EpisodeTile extends StatelessWidget {
  final Episode episode;
  final VoidCallback onCoverTap;
  final bool isSubscribedContext;

  /// A subscribed podcast's episode that its feed no longer lists (taken
  /// out, or replaced by a new version), kept while it's in use.
  final bool offFeed;

  const EpisodeTile({
    super.key,
    required this.episode,
    required this.onCoverTap,
    this.isSubscribedContext = true,
    this.offFeed = false,
  });

  String _fmt(int s) {
    if (s <= 0) return '';
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    if (h > 0) return '${h}h ${m}min';
    if (m > 0) return '${m}min';
    return '${s % 60}s';
  }

  void _showContextMenu(BuildContext context, AppDatabase db, AppLocalizations l10n,
      {required bool isDownloading, required DownloadProvider downloads,
       required bool isCurrent}) {
    final cs = Theme.of(context).colorScheme;
    final isMarked = episode.markedForDownload;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _EpisodeContextMenu(
        episode: episode,
        cs: cs,
        l10n: l10n,
        onMarkPlayed: !episode.isFinished || isCurrent
            ? () async {
                final player = context.read<PlayerProvider>();
                Navigator.pop(context);
                // A temp episode is deleted: its download stops first.
                if (!episode.isSubscribed && isDownloading) {
                  await downloads.cancelDownload(episode.id, episode.downloadTaskId);
                }
                await player.setPlayed(episode.id, true);
              }
            : null,
        // isCurrent: the list doesn't follow the playing episode's position
        // (see build), so its lastPositionMs can still read 0.
        onMarkUnplayed: (episode.isFinished || episode.lastPositionMs > 0 || isCurrent)
            ? () {
                context.read<PlayerProvider>().setPlayed(episode.id, false);
                Navigator.pop(context);
              }
            : null,
        onDownload: (!episode.isDownloaded && !isDownloading && !isMarked)
            ? () async {
                Navigator.pop(context);
                await triggerDownload(
                  context: context, episode: episode, db: db, downloads: downloads);
              }
            : null,
        onCancelWifiQueue: isMarked
            ? () { Navigator.pop(context); db.clearMarkedForDownload(episode.id); }
            : null,
        onToggleFavorite: () {
          Navigator.pop(context);
          db.setFavorite(episode.id, !episode.isFavorite);
        },
        onShare: episode.isLocal
            ? null
            : () {
                Navigator.pop(context);
                ShareUtils.shareEpisode(episode);
              },
        onExportFile: episode.isDownloaded && episode.localPath != null
            ? () {
                Navigator.pop(context);
                SharePlus.instance.share(ShareParams(
                  files: [XFile(episode.localPath!)],
                  subject: episode.title,
                ));
              }
            : null,
        onDeleteDownload: episode.isDownloaded
            ? () { Navigator.pop(context); db.deleteDownload(episode.id); }
            : null,
        onRemoveEpisode: !episode.isSubscribed &&
                (isCurrent || isDownloading || isMarked || episode.isDownloaded ||
                    episode.isFinished || episode.lastPositionMs > 0)
            ? () {
                Navigator.pop(context);
                _removeTemp(context, isDownloading: isDownloading);
              }
            : null,
      ),
    );
  }

  /// A temp episode is reset rather than deleted: it leaves the home feed
  /// but stays in its podcast's list, unplayed, like before it was touched.
  Future<void> _removeTemp(BuildContext context, {required bool isDownloading}) async {
    final player = context.read<PlayerProvider>();
    if (isDownloading) {
      await context.read<DownloadProvider>()
          .cancelDownload(episode.id, episode.downloadTaskId);
    }
    await player.resetTemp(episode.id);
  }

  @override
  Widget build(BuildContext context) {
    // select() instead of watch(): tiles only rebuild on episode/playing state changes,
    // never on position ticks. Only the current tile's progress bar follows the
    // player (_LiveProgressBar); the others read episode.lastPositionMs.
    final isCurrent = context.select<PlayerProvider, bool>(
        (p) => p.currentEpisode?.id == episode.id);
    final isPlaying = context.select<PlayerProvider, bool>(
        (p) => p.currentEpisode?.id == episode.id && p.isPlaying);
    final isLoading = context.select<PlayerProvider, bool>(
        (p) => p.currentEpisode?.id == episode.id && p.isLoading && episode.localPath == null);
    final isOffline = context.select<PlayerProvider, bool>((p) => p.isOffline);

    // select() instead of watch(): only rebuilds when THIS episode's download progress changes,
    // not on every progress tick from any other episode's download.
    final dlProgress = context.select<DownloadProvider, double?>(
        (d) => d.progressForEpisode(episode.id));
    final db = context.read<AppDatabase>();
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    // A played episode playing again counts as unplayed: the DB keeps
    // isFinished until its first position save.
    final finished = episode.isFinished && !isCurrent;
    final dimmed = finished;
    final opacity = dimmed ? _kFinishedOpacity : 1.0;

    final ringProgress = episode.isDownloaded ? 1.0 : dlProgress;
    final isDownloading = dlProgress != null && !episode.isDownloaded;
    final isMarked = episode.markedForDownload;

    return _StickySwipeable(
      startBackground: _PlayedSwipeBackground(
          episode: episode, finished: finished, cs: cs, l10n: l10n),
      endBackground: _DownloadSwipeBackground(
          episode: episode, cs: cs, l10n: l10n,
          isDownloading: isDownloading, isMarked: isMarked),
      onSwipeStart: () async {
        if (!episode.isSubscribed) {
          await _removeTemp(context, isDownloading: isDownloading);
        } else {
          await context.read<PlayerProvider>()
              .setPlayed(episode.id, !finished);
        }
      },
      onSwipeEnd: () async {
        final downloads = context.read<DownloadProvider>();
        if (isDownloading) {
          await downloads.cancelDownload(episode.id, episode.downloadTaskId);
        } else if (episode.isDownloaded) {
          await db.deleteDownload(episode.id);
        } else if (isMarked) {
          await db.clearMarkedForDownload(episode.id);
        } else {
          await triggerDownload(
            context: context, episode: episode, db: db, downloads: downloads);
        }
      },
      child: GestureDetector(
        onLongPress: () => _showContextMenu(context, db, l10n,
            isDownloading: isDownloading, downloads: context.read<DownloadProvider>(),
            isCurrent: isCurrent),
        child: InkWell(
          onTap: () => context.read<PlayerProvider>().play(episode),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            color: isCurrent
                ? Color.alphaBlend(cs.primary.withValues(alpha: 0.07), cs.surface)
                : cs.surface,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                // SizedBox height 68 forces the Row (and thus the metadata
                // column) to 68px — enough room for 2-line title + progress bar.
                SizedBox(
                  width: 60, height: 68,
                  child: Center(
                    child: AnimatedOpacity(
                      opacity: opacity,
                      duration: const Duration(milliseconds: 200),
                      child: GestureDetector(
                        onTap: onCoverTap,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: CoverImage(
                            url: episode.coverUrl,
                            fallbackUrl: episode.podcastImageUrl,
                            size: 60,
                            placeholder: episode.isLocal
                                ? const LocalCover(size: 60)
                                : _CoverPlaceholder(cs: cs),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: AnimatedOpacity(
                    opacity: opacity,
                    duration: const Duration(milliseconds: 200),
                    child: _EpisodeMetadata(
                      episode: episode,
                      isCurrent: isCurrent,
                      offFeed: offFeed,
                      cs: cs,
                      formatDuration: _fmt,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                _ActionArea(
                  episode: episode,
                  isCurrent: isCurrent,
                  isPlaying: isPlaying,
                  isLoading: isLoading,
                  ringProgress: ringProgress,
                  isMarked: isMarked,
                  dimmed: dimmed,
                  cs: cs,
                  isOffline: isOffline,
                  onPlayTap: () {
                    if (isOffline && !episode.isDownloaded) return;
                    final p = context.read<PlayerProvider>();
                    if (isCurrent) {
                      p.togglePlayPause();
                    } else {
                      p.play(episode);
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─── Sticky swipe wrapper ─────────────────────────────────────────────────────

class _StickySwipeable extends StatefulWidget {
  final Widget child;
  final Widget startBackground;
  final Widget endBackground;
  final Future<void> Function() onSwipeStart;
  final Future<void> Function() onSwipeEnd;

  const _StickySwipeable({
    required this.child,
    required this.startBackground,
    required this.endBackground,
    required this.onSwipeStart,
    required this.onSwipeEnd,
  });

  @override
  State<_StickySwipeable> createState() => _StickySwipeableState();
}

class _StickySwipeableState extends State<_StickySwipeable>
    with SingleTickerProviderStateMixin {
  late AnimationController _snapCtrl;

  double _dx = 0;

  static const _maxFraction = 0.40;
  static const _triggerFraction = 0.40;

  @override
  void initState() {
    super.initState();
    _snapCtrl = AnimationController(
      vsync: this,
      lowerBound: -500,
      upperBound: 500,
      value: 0.0,
    )..addListener(_onSnapTick);
  }

  @override
  void dispose() {
    _snapCtrl.dispose();
    super.dispose();
  }

  void _onSnapTick() {
    if (mounted) setState(() => _dx = _snapCtrl.value);
  }

  void _onUpdate(DragUpdateDetails d) {
    _snapCtrl.stop();
    final max = MediaQuery.of(context).size.width * _maxFraction;
    setState(() => _dx = (_dx + d.delta.dx).clamp(-max, max));
  }

  void _onEnd(DragEndDetails _) {
    final trigger = MediaQuery.of(context).size.width * _triggerFraction;
    final didStart = _dx >= trigger;
    final didEnd = _dx <= -trigger;
    _snapCtrl.value = _dx; // sync controller with current drag position
    _snapCtrl.animateTo(
      0.0,
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeIn,
    ).then((_) {
      if (mounted && didStart) widget.onSwipeStart();
      if (mounted && didEnd) widget.onSwipeEnd();
    });
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onHorizontalDragUpdate: _onUpdate,
      onHorizontalDragEnd: _onEnd,
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          if (_dx > 4) Positioned.fill(child: widget.startBackground),
          if (_dx < -4) Positioned.fill(child: widget.endBackground),
          Transform.translate(
            offset: Offset(_dx, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

// ─── Swipe backgrounds ────────────────────────────────────────────────────────

class _PlayedSwipeBackground extends StatelessWidget {
  final Episode episode;
  final bool finished;
  final ColorScheme cs;
  final AppLocalizations l10n;
  const _PlayedSwipeBackground({required this.episode, required this.finished,
      required this.cs, required this.l10n});

  @override
  Widget build(BuildContext context) {
    if (!episode.isSubscribed) {
      return Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 24),
        color: cs.errorContainer,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.close_rounded, color: cs.onErrorContainer, size: 28),
            const SizedBox(height: 4),
            Text(l10n.removeEpisode,
                style: TextStyle(
                    color: cs.onErrorContainer,
                    fontSize: 11, fontWeight: FontWeight.w600)),
          ],
        ),
      );
    }
    return Container(
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.only(left: 24),
      color: finished ? cs.secondaryContainer : cs.tertiaryContainer,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            finished ? Icons.mark_email_unread_outlined : Icons.check_circle_outline,
            color: finished ? cs.onSecondaryContainer : cs.onTertiaryContainer,
            size: 28,
          ),
          const SizedBox(height: 4),
          Text(
            finished ? l10n.markUnplayed : l10n.markPlayed,
            style: TextStyle(
              color: finished ? cs.onSecondaryContainer : cs.onTertiaryContainer,
              fontSize: 11, fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _DownloadSwipeBackground extends StatelessWidget {
  final Episode episode;
  final ColorScheme cs;
  final AppLocalizations l10n;
  final bool isDownloading;
  final bool isMarked;
  const _DownloadSwipeBackground({
    required this.episode, required this.cs, required this.l10n,
    required this.isDownloading, required this.isMarked,
  });

  @override
  Widget build(BuildContext context) {
    final isDelete = episode.isDownloaded || isDownloading || isMarked;
    final bg = isDelete ? cs.error : cs.primary;
    final fg = isDelete ? cs.onError : cs.onPrimary;
    final icon = (isDownloading || isMarked)
        ? Icons.cancel_rounded
        : (episode.isDownloaded ? Icons.delete_rounded : Icons.download_rounded);
    final label = (isDownloading || isMarked)
        ? l10n.cancel
        : (episode.isDownloaded ? l10n.deleteDownload : l10n.downloading);

    return Container(
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.only(right: 24),
      color: bg,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: fg, size: 28),
          const SizedBox(height: 4),
          Text(label, style: TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

// ─── Cover placeholder ────────────────────────────────────────────────────────

class _CoverPlaceholder extends StatelessWidget {
  final ColorScheme cs;
  const _CoverPlaceholder({required this.cs});
  @override
  Widget build(BuildContext context) => Container(
    width: 60, height: 60, color: cs.surfaceContainerHighest,
    child: const Icon(Icons.podcasts_rounded, size: 28));
}

// ─── Episode metadata ─────────────────────────────────────────────────────────

class _EpisodeMetadata extends StatelessWidget {
  final Episode episode;
  final bool isCurrent;
  final bool offFeed;
  final ColorScheme cs;
  final String Function(int) formatDuration;

  const _EpisodeMetadata({
    required this.episode, required this.isCurrent, required this.offFeed,
    required this.cs, required this.formatDuration,
  });

  Widget _statusIcon(String key, IconData icon, Color color) => Padding(
        key: ValueKey(key),
        padding: const EdgeInsets.only(right: 4),
        child: Icon(icon, size: 12, color: color),
      );

  @override
  Widget build(BuildContext context) {
    // The current episode's bar runs on the player's duration (see
    // _LiveProgressBar), so a feed without durations still gets one. A
    // played one heard again too: its row says played until the first save.
    final showProgress = isCurrent ||
        (!episode.isFinished &&
            episode.durationSeconds > 0 &&
            episode.lastPositionMs > 0);

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          episode.title,
          maxLines: 2, overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: FontWeight.w600, fontSize: 14,
            color: isCurrent ? cs.primary : cs.onSurface,
          ),
        ),
        const SizedBox(height: 3),
        Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  // Fades between states; the date slides aside when one appears.
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOut,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: episode.isFinished && !isCurrent
                          ? _statusIcon('played', Icons.check_circle_rounded,
                              cs.onSurfaceVariant)
                          : episode.isDownloaded
                              ? _statusIcon('downloaded', Icons.download_done_rounded,
                                  cs.primary)
                              : episode.markedForDownload
                                  ? _statusIcon('marked', Icons.download_rounded,
                                      cs.primary)
                                  : const SizedBox.shrink(key: ValueKey('none')),
                    ),
                  ),
                  if (offFeed) ...[
                    _statusIcon('offFeed', Icons.link_off_rounded, cs.onSurfaceVariant),
                    Text(
                      '${AppLocalizations.of(context)!.offFeed}  ·  ',
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                  ],
                  Text(
                    DateFormat('d. MMM yyyy',
                            Localizations.localeOf(context).toString())
                        .format(episode.publishDate),
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                  if (episode.durationSeconds > 0)
                    Flexible(
                      child: Text(
                        '  ·  ${formatDuration(episode.durationSeconds)}',
                        maxLines: 1, softWrap: false, overflow: TextOverflow.fade,
                        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                      ),
                    ),
                ],
              ),
            ),
            // At the end of the line, apart from the playback states.
            if (episode.isFavorite)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Icon(Icons.favorite_rounded, size: 12, color: cs.tertiary),
              ),
          ],
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: showProgress
              ? Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: isCurrent
                      ? _LiveProgressBar(episode: episode, cs: cs)
                      : _ProgressBar(
                          value: episode.lastPositionMs /
                              (episode.durationSeconds * 1000),
                          color: cs.primary),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _ProgressBar extends StatelessWidget {
  final double value;
  final Color color;
  const _ProgressBar({required this.value, required this.color});

  /// The play ring's and the spinner's stroke.
  static const height = 3.0;
  static const _round = BorderRadius.all(Radius.circular(height / 2));

  // Rounded at both ends, the played part too.
  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15), borderRadius: _round),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: FractionallySizedBox(
              widthFactor: value.isFinite ? value.clamp(0.0, 1.0) : 0.0,
              heightFactor: 1,
              child: DecoratedBox(
                  decoration:
                      BoxDecoration(color: color, borderRadius: _round)),
            ),
          ),
        ),
      );
}

/// The current episode's bar, in step with the mini player: it follows the
/// player position, not the DB value, which is only saved now and then.
/// Own widget so the position ticks rebuild only this.
class _LiveProgressBar extends StatelessWidget {
  final Episode episode;
  final ColorScheme cs;
  const _LiveProgressBar({required this.episode, required this.cs});

  @override
  Widget build(BuildContext context) {
    final player = context.read<PlayerProvider>();
    final durMs = context.select<PlayerProvider, int>(
        (p) => p.duration.inMilliseconds);
    final total = durMs > 0 ? durMs : episode.durationSeconds * 1000;
    return ValueListenableBuilder<Duration>(
      valueListenable: player.positionListenable,
      // In the accent, like the mini player's bar.
      builder: (_, pos, __) => _ProgressBar(
          value: total > 0 ? pos.inMilliseconds / total : 0.0,
          color: cs.tertiary),
    );
  }
}

// ─── Action area ──────────────────────────────────────────────────────────────

class _ActionArea extends StatefulWidget {
  final Episode episode;
  final bool isCurrent, isPlaying, isLoading, dimmed, isMarked, isOffline;
  final double? ringProgress;
  final ColorScheme cs;
  final VoidCallback onPlayTap;

  const _ActionArea({
    required this.episode, required this.isCurrent, required this.isPlaying,
    required this.isLoading, required this.ringProgress, required this.isMarked,
    required this.dimmed, required this.cs, required this.onPlayTap,
    this.isOffline = false,
  });

  @override
  State<_ActionArea> createState() => _ActionAreaState();
}

class _ActionAreaState extends State<_ActionArea>
    with TickerProviderStateMixin {
  late AnimationController _drainCtrl;
  late AnimationController _dotsCtrl;
  double _drainFrom = 1.0;
  double? _lastRealProgress;
  bool _dotsBuiltUp = false;

  bool get _isPending =>
      widget.ringProgress != null &&
      !widget.episode.isDownloaded &&
      widget.ringProgress! < 0.10;

  void _onFirstDotsComplete(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _dotsCtrl.removeStatusListener(_onFirstDotsComplete);
      _dotsBuiltUp = true; // AnimatedBuilder repaints each tick — no setState needed
      _dotsCtrl.repeat();
    }
  }

  void _startDots() {
    _dotsBuiltUp = false;
    _dotsCtrl.addStatusListener(_onFirstDotsComplete);
    _dotsCtrl.forward(from: 0.0);
  }

  @override
  void initState() {
    super.initState();
    _drainCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
    _dotsCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );
    if (_isPending) _startDots();
  }

  @override
  void didUpdateWidget(_ActionArea old) {
    super.didUpdateWidget(old);
    // Slot was reused for a different episode — don't carry over drain/dots state.
    if (old.episode.id != widget.episode.id) return;
    if (widget.ringProgress != null && !widget.episode.isDownloaded && widget.ringProgress! < 0.99) {
      _lastRealProgress = widget.ringProgress;
    }
    if (widget.ringProgress != null && _drainCtrl.isAnimating) {
      _drainCtrl.stop();
      _drainCtrl.reset();
      return;
    }
    if (old.episode.isDownloaded && !widget.episode.isDownloaded && widget.ringProgress == null) {
      _drainFrom = 1.0;
      _drainCtrl.forward(from: 0.0);
    } else if (old.ringProgress != null && widget.ringProgress == null && !widget.episode.isDownloaded) {
      _drainFrom = _lastRealProgress ?? 0.0;
      _lastRealProgress = null;
      _drainCtrl.forward(from: 0.0);
    }
    if (_isPending && !_dotsCtrl.isAnimating) {
      _startDots();
    } else if (!_isPending && _dotsCtrl.isAnimating) {
      _dotsCtrl.removeStatusListener(_onFirstDotsComplete);
      Future.delayed(const Duration(milliseconds: 250), () {
        if (mounted) { _dotsCtrl.stop(); _dotsCtrl.reset(); _dotsBuiltUp = false; }
      });
    }
  }

  @override
  void dispose() {
    _dotsCtrl.removeStatusListener(_onFirstDotsComplete);
    _drainCtrl.dispose();
    _dotsCtrl.dispose();
    super.dispose();
  }

  // 3 phases per pill (each 1/3 of the cycle), staggered by 1/3:
  //   extend: arc grows 0→full at full opacity
  //   hold:   full arc, full opacity
  //   fade:   full arc, fades to 50%  (starts when next-next pill begins extending)
  // First cycle: pills 2 & 3 hidden until their phase starts.
  (double sweep, double opacity) _dotParams(double t, int index) {
    const third = 1.0 / 3.0;
    if (!_dotsBuiltUp && t < index * third) return (0.0, 0.0);
    final phase = (t - index * third) % 1.0;
    if (phase < third) return (phase / third, 1.0);
    if (phase < 2 * third) return (1.0, 1.0);
    return (1.0, 1.0 - (phase - 2 * third) / third);
  }

  @override
  Widget build(BuildContext context) {
    final isDownloading = widget.ringProgress != null && !widget.episode.isDownloaded;
    final isDraining = _drainCtrl.isAnimating;
    final ringColor = (widget.episode.isDownloaded || isDownloading || isDraining)
        ? widget.cs.primary
        : (widget.isCurrent ? widget.cs.primary : widget.cs.outlineVariant);

    Widget ringPainter;
    if (isDraining) {
      // Drain: full ring animates down to empty
      ringPainter = AnimatedBuilder(
        animation: _drainCtrl,
        builder: (_, __) => CustomPaint(
          size: const Size(44, 44),
          painter: _RingPainter(
            progress: _drainFrom * (1.0 - CurvedAnimation(
                parent: _drainCtrl, curve: Curves.easeIn).value),
            color: widget.cs.primary,
            trackColor: widget.cs.outlineVariant,
          ),
        ),
      );
    } else if (widget.episode.isDownloaded) {
      ringPainter = CustomPaint(
        size: const Size(44, 44),
        painter: _RingPainter(
          progress: 1.0,
          color: ringColor,
          trackColor: widget.cs.outlineVariant,
        ),
      );
    } else if (isDownloading) {
      // Active download only: smooth fill as progress increases.
      // Isolated to this branch so non-download updates never trigger animation.
      final effectiveProgress = widget.ringProgress!;
      final showProgress = effectiveProgress >= 0.10;
      ringPainter = TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0.0, end: showProgress ? effectiveProgress : 0.0),
        duration: const Duration(milliseconds: 900),
        curve: Curves.easeOut,
        builder: (_, animValue, __) => CustomPaint(
          size: const Size(44, 44),
          painter: _RingPainter(
            progress: showProgress ? animValue : null,
            color: ringColor,
            trackColor: widget.cs.outlineVariant,
          ),
        ),
      );
    } else {
      // Not downloading, not downloaded, not draining: static empty ring, no animation.
      ringPainter = CustomPaint(
        size: const Size(44, 44),
        painter: _RingPainter(
          progress: null,
          color: ringColor,
          trackColor: widget.cs.outlineVariant,
        ),
      );
    }

    return AnimatedOpacity(
      opacity: widget.dimmed ? _kFinishedOpacity : 1.0,
      duration: const Duration(milliseconds: 200),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: widget.onPlayTap,
            child: SizedBox(
              width: 44, height: 44,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // The filter chips' fill, out to the ring's centre line so
                  // the ring draws over its edge like the chips' border.
                  Container(
                    width: 41, height: 41,
                    decoration: BoxDecoration(
                      color: widget.cs.surfaceContainerHighest.withValues(alpha: 0.7),
                      shape: BoxShape.circle,
                    ),
                  ),
                  ringPainter,
                  AnimatedOpacity(
                    opacity: _isPending ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 250),
                    child: AnimatedBuilder(
                      animation: _dotsCtrl,
                      builder: (_, __) => CustomPaint(
                        size: const Size(44, 44),
                        painter: _RingDotsPainter(
                          color: widget.cs.primary,
                          dots: [
                            _dotParams(_dotsCtrl.value, 0),
                            _dotParams(_dotsCtrl.value, 1),
                            _dotParams(_dotsCtrl.value, 2),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // Play, pause and loading cross-fade, as in the player.
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 160),
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: ScaleTransition(
                          scale: Tween(begin: 0.7, end: 1.0).animate(anim),
                          child: child),
                    ),
                    child: widget.isLoading
                        ? Padding(
                            key: const ValueKey('loading'),
                            padding: const EdgeInsets.all(12),
                            child: CircularProgressIndicator(
                                strokeWidth: 3, strokeCap: StrokeCap.round,
                                color: widget.cs.tertiary))
                        : widget.isOffline && !widget.episode.isDownloaded
                            ? Icon(Icons.wifi_off_rounded,
                                key: const ValueKey('offline'),
                                size: 18,
                                color: widget.cs.onSurfaceVariant
                                    .withValues(alpha: 0.5))
                            : Icon(
                                widget.isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                key: ValueKey(widget.isPlaying),
                                size: 22,
                                // The playing episode's in the accent, as
                                // in the mini player.
                                color: widget.isCurrent
                                    ? widget.cs.tertiary
                                    : widget.cs.primary,
                              ),
                  ),
                ],
              ),
            ),
          ),
          // Underline bar for downloaded; dotted bar for marked-for-download.
          // AnimatedSwitcher handles fade + height for all three states.
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
              child: SizeTransition(
                sizeFactor: CurvedAnimation(parent: animation, curve: Curves.easeOut),
                axisAlignment: -1.0,
                child: child,
              ),
            ),
            child: widget.episode.isDownloaded
                ? Container(
                    key: const ValueKey('dl'),
                    margin: const EdgeInsets.only(top: 3),
                    // The downloaded ring's stroke.
                    width: 20, height: 3,
                    decoration: BoxDecoration(
                      color: widget.cs.primary,
                      borderRadius: BorderRadius.circular(1.5),
                    ),
                  )
                : widget.isMarked
                    ? Padding(
                        key: const ValueKey('marked'),
                        padding: const EdgeInsets.only(top: 3),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: List.generate(4, (i) => Container(
                            margin: EdgeInsets.only(left: i == 0 ? 0 : 1.5),
                            width: 4, height: 3,
                            decoration: BoxDecoration(
                              color: widget.cs.primary,
                              borderRadius: BorderRadius.circular(1.5),
                            ),
                          )),
                        ),
                      )
                    : const SizedBox(key: ValueKey('empty')),
          ),
        ],
      ),
    );
  }
}

// ─── Context menu bottom sheet ────────────────────────────────────────────────

class _EpisodeContextMenu extends StatelessWidget {
  final Episode episode;
  final ColorScheme cs;
  final AppLocalizations l10n;
  final VoidCallback? onMarkPlayed;
  final VoidCallback? onMarkUnplayed;
  final VoidCallback? onDownload;
  final VoidCallback? onCancelWifiQueue;
  final VoidCallback onToggleFavorite;
  final VoidCallback? onShare;
  final VoidCallback? onExportFile;
  final VoidCallback? onDeleteDownload;
  final VoidCallback? onRemoveEpisode;

  const _EpisodeContextMenu({
    required this.episode, required this.cs, required this.l10n,
    required this.onToggleFavorite, this.onShare,
    this.onMarkPlayed, this.onMarkUnplayed, this.onDownload,
    this.onCancelWifiQueue,
    this.onExportFile, this.onDeleteDownload, this.onRemoveEpisode,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 10, bottom: 4),
            width: 36, height: 4,
            decoration: BoxDecoration(
                color: cs.outlineVariant,
                borderRadius: BorderRadius.circular(2)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Text(
              episode.title,
              maxLines: 2, overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: FontWeight.w700, fontSize: 14,
                color: cs.onSurface),
            ),
          ),
          const Divider(height: 1),
          if (onMarkPlayed != null)
            _MenuItem(icon: Icons.check_circle_outline, label: l10n.markPlayed, cs: cs, onTap: onMarkPlayed!),
          if (onMarkUnplayed != null)
            _MenuItem(icon: Icons.mark_email_unread_outlined, label: l10n.markUnplayed, cs: cs, onTap: onMarkUnplayed!),
          if (onDownload != null)
            _MenuItem(icon: Icons.download_rounded, label: l10n.downloading, cs: cs, onTap: onDownload!),
          if (onCancelWifiQueue != null)
            _MenuItem(icon: Icons.wifi_off_rounded, label: l10n.cancelWifiQueue, cs: cs, color: cs.error, onTap: onCancelWifiQueue!),
          _MenuItem(
              icon: episode.isFavorite
                  ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              label: episode.isFavorite ? l10n.removeFavorite : l10n.addFavorite,
              iconColor: episode.isFavorite ? cs.tertiary : null,
              cs: cs, onTap: onToggleFavorite),
          if (onShare != null)
            _MenuItem(icon: Icons.share_rounded, label: l10n.shareEpisode, cs: cs, onTap: onShare!),
          if (onExportFile != null)
            _MenuItem(icon: Icons.save_alt_outlined, label: l10n.exportFile, cs: cs, onTap: onExportFile!),
          if (onDeleteDownload != null)
            _MenuItem(icon: Icons.delete_rounded, label: l10n.deleteDownload, cs: cs, color: cs.error, onTap: onDeleteDownload!),
          if (onRemoveEpisode != null)
            _MenuItem(icon: Icons.remove_circle_rounded, label: l10n.removeEpisode, cs: cs, color: cs.error, onTap: onRemoveEpisode!),
          SizedBox(height: MediaQuery.of(context).padding.bottom + 12),
        ],
      ),
    );
  }
}

class _MenuItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final ColorScheme cs;
  final Color? color;
  final Color? iconColor;
  final VoidCallback onTap;

  const _MenuItem({
    required this.icon, required this.label,
    required this.cs, required this.onTap, this.color, this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    // Icons in the primary color, labels dark brown; a given color (red for
    // delete) takes both, an icon color (the accent) just the icon.
    final iconColor = this.iconColor ?? color ?? cs.primary;
    final labelColor = color ?? cs.onSurface;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Row(
          children: [
            Icon(icon, color: iconColor, size: 22),
            const SizedBox(width: 16),
            Text(label, style: TextStyle(fontSize: 15, color: labelColor)),
          ],
        ),
      ),
    );
  }
}

// ─── Ring painter ─────────────────────────────────────────────────────────────

class _RingDotsPainter extends CustomPainter {
  final Color color;
  final List<(double sweep, double opacity)> dots;
  const _RingDotsPainter({required this.color, required this.dots});

  // StrokeCap.round caps extend each pill by cap ≈ strokeWidth/(2r) ≈ 0.073 rad per end.
  // Target: visual pill:gap = 6:5, arc stops slightly before 3 o'clock (~82° visual).
  // With V = visual pill, visual gap = 5V/6, total visual = 14V/3 → V ≈ 0.318 rad.
  // drawn_pill = V − 2·cap ≈ 0.172 rad (~10°), drawn_gap = 5V/6 + 2·cap ≈ 0.411 rad.
  static const _maxSweep = 0.172; // ~10° drawn pill → ~18° visual (pill slightly larger)
  static const _spacing  = 0.583; // ~33° start-to-start (drawn_pill + drawn_gap)

  @override
  void paint(Canvas canvas, Size size) {
    final r = (size.width - 3) / 2;
    final rect = Rect.fromCircle(center: Offset(size.width / 2, size.height / 2), radius: r);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < dots.length; i++) {
      final (sweepFraction, opacity) = dots[i];
      if (sweepFraction < 0.001 || opacity < 0.01) continue;
      canvas.drawArc(rect, -math.pi / 2 + i * _spacing, _maxSweep * sweepFraction, false,
          paint..color = color.withValues(alpha: opacity));
    }
  }

  @override
  bool shouldRepaint(_RingDotsPainter old) {
    if (old.color != color) return true;
    for (int i = 0; i < dots.length; i++) {
      if (old.dots[i] != dots[i]) return true;
    }
    return false;
  }
}

class _RingPainter extends CustomPainter {
  final double? progress;
  final Color color, trackColor;
  const _RingPainter({required this.progress, required this.color, required this.trackColor});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2, cy = size.height / 2;
    final r = (size.width - 3) / 2;
    canvas.drawCircle(Offset(cx, cy), r,
        Paint()..color = trackColor..style = PaintingStyle.stroke..strokeWidth = 2);
    if (progress == null) return;
    canvas.drawArc(
      Rect.fromCircle(center: Offset(cx, cy), radius: r),
      -math.pi / 2, 2 * math.pi * progress!.clamp(0.0, 1.0), false,
      Paint()..color = color..style = PaintingStyle.stroke
            ..strokeWidth = 3..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress || old.color != color || old.trackColor != trackColor;
}
