import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:live_player/live_player.dart';
import 'package:live_ui/live_ui.dart';
import 'package:live_vod/live_vod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pure_live/features/live_play/logic/room_controller.dart';
import 'package:pure_live/features/live_play/replay/replay_scrub.dart';
import 'package:pure_live/features/live_play/replay/replay_seek_preview.dart';
import 'package:pure_live/i18n/i18n.dart';
import 'package:pure_live/shared/rooms/archive/archive_rate_dialog.dart';
import 'package:pure_live/shared/rooms/archive/archive_recording.dart';
import 'package:pure_live/shared/rooms/archive/archive_time.dart';
import 'package:pure_live/shared/rooms/archive/bilibili_archive_controller.dart';
import 'package:pure_live/shared/rooms/room_texts.dart';
import 'package:pure_live/tv/tv_theme.dart';
import 'package:pure_live/tv/widgets/tv_button.dart';
import 'package:pure_live/tv/widgets/tv_dialogs.dart';
import 'package:pure_live/tv/widgets/tv_focus_region.dart';
import 'package:pure_live/tv/widgets/tv_focusable.dart';

/// Picks an on-demand playback speed (`0.25×`–`4.0×`) in a TV choice dialog.
Future<double?> showTvArchiveRateChoice(BuildContext context, {required double current}) {
  final rates = archiveRates.contains(current) ? archiveRates : ([...archiveRates, current]..sort());
  return showTvChoice<double>(
    context,
    title: i18n('archive_rate_title'),
    subtitle: i18n('archive_rate_current', args: {'rate': archiveRateLabel(current)}),
    current: current,
    options: [for (final rate in rates) TvChoice(value: rate, label: archiveRateLabel(rate))],
  );
}

/// Translucent floating seek preview shown over the video while holding `←/→`
/// with the full replay control bar hidden. Never paints an opaque ground fill,
/// so the native Android `SurfaceView` underlay remains visible.
class TvReplaySeekOverlay extends StatelessWidget {
  /// Creates the floating seek preview for [scrub].
  const new({required this.scrub, super.key});

  /// Active replay scrub controller.
  final ReplayScrubController scrub;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: scrub,
    builder: (context, _) {
      final preview = scrub.preview;
      if (preview == null) return const SizedBox.shrink();
      final scale = TvScale.of(context);
      final palette = TvTheme.of(context);
      final fraction = preview.duration > Duration.zero
          ? (preview.target.inMilliseconds / preview.duration.inMilliseconds).clamp(0.0, 1.0)
          : 0.0;
      final clockStyle = scale.font(TvTextSize.small, color: OnVideoColors.foreground).tabular;
      return IgnorePointer(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            scale.px(TvOverscan.horizontal),
            0,
            scale.px(TvOverscan.horizontal),
            scale.px(TvOverscan.vertical + 12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ReplaySeekPreview(preview: preview, maxHeight: scale.px(120)),
              SizedBox(height: scale.px(10)),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: scale.px(560)),
                child: DecoratedBox(
                  key: const ValueKey('tv-replay-seek-overlay'),
                  decoration: BoxDecoration(
                    color: OnVideoColors.panel,
                    borderRadius: BorderRadius.circular(scale.px(TvRadius.card)),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: scale.px(16), vertical: scale.px(10)),
                    child: Row(
                      children: [
                        Text(vodTime(preview.target), style: clockStyle),
                        SizedBox(width: scale.px(12)),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(scale.px(4)),
                            child: SizedBox(
                              height: scale.px(6),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  const ColoredBox(color: OnVideoColors.scrimMid),
                                  FractionallySizedBox(
                                    alignment: Alignment.centerLeft,
                                    widthFactor: fraction,
                                    child: ColoredBox(color: palette.accent),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        SizedBox(width: scale.px(12)),
                        Text(vodTime(preview.duration), style: clockStyle),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Native 10-foot TV replay control overlay over the bottom of the video.
///
/// Uses translucent dark gradients (`OnVideoColors.shade`) with zero opaque
/// `OnVideoColors.ground` fills so the Android `SurfaceView` video plane shines
/// through cleanly. Supports D-pad Up/Down between the scrub progress bar and
/// the horizontal action bar.
class TvReplayControls extends StatefulWidget {
  /// Creates the TV replay control bar for [controller].
  const new({
    required this.controller,
    required this.scrub,
    required this.danmakuOn,
    required this.onTogglePlay,
    required this.onRewind,
    required this.onForward,
    required this.onSeekStep,
    required this.onRate,
    required this.onQuality,
    required this.onEpisodes,
    required this.onDanmaku,
    required this.onPickReplay,
    this.onSeekCommit,
    this.onLeaveArchive,
    this.onSettings,
    this.onInteract,
    this.controlsFocus,
    this.firstButton,
    super.key,
  });

  /// Active room controller in archive mode.
  final LiveRoomController controller;

  /// Shared scrub controller for uncommitted remote seek previews.
  final ReplayScrubController scrub;

  /// Whether flying danmaku are visible.
  final bool danmakuOn;

  /// Toggles play/pause (or restarts a completed recording).
  final VoidCallback onTogglePlay;

  /// Seeks backwards by 10 seconds.
  final VoidCallback onRewind;

  /// Seeks forwards by 10 seconds.
  final VoidCallback onForward;

  /// Accumulates a bounded remote seek step (`-1` or `+1`) from the progress bar.
  final ValueChanged<int> onSeekStep;

  /// Commits a pending remote seek when `←/→` is released on the progress bar.
  final VoidCallback? onSeekCommit;

  /// Opens the TV playback speed choice dialog.
  final VoidCallback onRate;

  /// Opens the TV quality choice dialog.
  final VoidCallback onQuality;

  /// Opens the TV episodes/parts and creator replays side drawer.
  final VoidCallback onEpisodes;

  /// Toggles danmaku visibility.
  final VoidCallback onDanmaku;

  /// Opens the replay catalog picker to switch to another recording.
  final VoidCallback onPickReplay;

  /// Returns to live playback when the invoking room is a real live room.
  final VoidCallback? onLeaveArchive;

  /// Opens the TV room settings drawer.
  final VoidCallback? onSettings;

  /// Resets the controls auto-hide timer on interaction.
  final VoidCallback? onInteract;

  /// Optional non-focusable container node for deterministic `tvFocusFirst`.
  final FocusNode? controlsFocus;

  /// Optional focus node attached to the Play/Pause button.
  final FocusNode? firstButton;

  @override
  State<TvReplayControls> createState() => _TvReplayControlsState();
}

class _TvReplayControlsState extends State<TvReplayControls> {
  final FocusNode _progressFocus = FocusNode(debugLabel: 'tv replay progress');
  final FocusNode _buttonsFocus = FocusNode(debugLabel: 'tv replay buttons');

  @override
  void dispose() {
    _progressFocus.dispose();
    _buttonsFocus.dispose();
    super.dispose();
  }

  void _focusButtons() {
    final first = widget.firstButton;
    if (first != null && first.context != null && first.canRequestFocus) {
      first.requestFocus();
      return;
    }
    tvFocusFirst(_buttonsFocus);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.controller, widget.scrub]),
    builder: (context, _) => StreamBuilder<PlaybackState>(
      stream: widget.controller.session.states,
      initialData: widget.controller.session.state,
      builder: (context, snapshot) => _contents(context, snapshot.data ?? widget.controller.session.state),
    ),
  );

  Widget _contents(BuildContext context, PlaybackState playback) {
    final scale = TvScale.of(context);
    final palette = TvTheme.of(context);
    final controller = widget.controller;
    final archive = controller.archive;
    final selection = controller.archiveSelection;
    final room = controller.room;
    final preview = widget.scrub.preview;
    final duration = archive?.duration ?? playback.duration;
    final position = preview?.target ?? (controller.isArchive ? controller.archivePosition : playback.position);
    final busy = archive == null || archive.busy;
    final playing = playback.status == PlaybackStatus.playing;
    final qualities = controller.qualities;
    final quality = qualities.isEmpty ? null : qualities[controller.qualityIndex.clamp(0, qualities.length - 1)];
    final rate = archive?.rate ?? 1;
    final recording = selection?.recording;
    final date = recording?.date;
    final subtitleParts = [
      room.displayNick(platformName(room.platform)),
      platformName(room.platform),
      if (date != null) '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
      if (duration > Duration.zero) vodTime(duration),
    ];
    final title = controller.archiveTitle.trim();
    return Focus(
      focusNode: widget.controlsFocus,
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (focused) widget.onInteract?.call();
      },
      child: Container(
        key: const ValueKey('tv-replay-controls'),
        padding: EdgeInsets.fromLTRB(
          scale.px(TvOverscan.horizontal),
          scale.px(36),
          scale.px(TvOverscan.horizontal),
          scale.px(TvOverscan.vertical),
        ),
        decoration: BoxDecoration(gradient: OnVideoColors.shade(edge: VerticalDirection.down)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (preview != null) ...[
              ReplaySeekPreview(preview: preview, maxHeight: scale.px(110)),
              SizedBox(height: scale.px(8)),
            ],
            Row(
              children: [
                CommonAvatar(avatarUrl: room.avatar, fallbackName: room.nick, radius: scale.px(20)),
                SizedBox(width: scale.px(12)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: EdgeInsets.symmetric(horizontal: scale.px(8), vertical: scale.px(2)),
                            decoration: BoxDecoration(
                              color: palette.selected,
                              borderRadius: BorderRadius.circular(scale.px(6)),
                            ),
                            child: Text(
                              i18n('archive_tab_label'),
                              style: scale.font(TvTextSize.small, weight: FontWeight.w600, color: palette.onSelected),
                            ),
                          ),
                          SizedBox(width: scale.px(8)),
                          Expanded(
                            child: Text(
                              title.isEmpty ? i18n('replay_title') : title,
                              key: const ValueKey('tv-replay-title'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: scale.font(
                                TvTextSize.heading,
                                weight: FontWeight.w600,
                                color: OnVideoColors.foreground,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        subtitleParts.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: scale.font(TvTextSize.small, weight: FontWeight.w600, color: OnVideoColors.secondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            SizedBox(height: scale.px(12)),
            _TvReplayProgressBar(
              focusNode: _progressFocus,
              position: position,
              duration: duration,
              enabled: !busy && duration > Duration.zero,
              onSeekStep: (direction) {
                widget.onInteract?.call();
                widget.onSeekStep(direction);
              },
              onSeekCommit: widget.onSeekCommit,
              onConfirm: () {
                widget.onInteract?.call();
                widget.onTogglePlay();
              },
              onDown: () {
                widget.onInteract?.call();
                _focusButtons();
              },
            ),
            SizedBox(height: scale.px(12)),
            Focus(
              focusNode: _buttonsFocus,
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: (_, event) {
                if (event is KeyUpEvent) return KeyEventResult.ignored;
                if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                    _progressFocus.context != null &&
                    _progressFocus.canRequestFocus) {
                  widget.onInteract?.call();
                  _progressFocus.requestFocus();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: FocusTraversalGroup(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.symmetric(vertical: scale.px(TvOverscan.focusOutset)),
                  clipBehavior: Clip.none,
                  child: Row(
                    children: [
                      _gap(
                        scale,
                        TvButton(
                          key: const ValueKey('tv-replay-play'),
                          focusNode: widget.firstButton,
                          icon: playing ? AppIcons.pause : AppIcons.play,
                          label: i18n(playing ? 'tv_video_pause' : 'tv_video_play'),
                          onTap: () {
                            widget.onInteract?.call();
                            widget.onTogglePlay();
                          },
                        ),
                      ),
                      _gap(
                        scale,
                        TvButton(
                          key: const ValueKey('tv-replay-rewind'),
                          small: true,
                          icon: AppIcons.vodRewind,
                          label: i18n('archive_rewind'),
                          onTap: busy
                              ? null
                              : () {
                                  widget.onInteract?.call();
                                  widget.onRewind();
                                },
                        ),
                      ),
                      _gap(
                        scale,
                        TvButton(
                          key: const ValueKey('tv-replay-forward'),
                          small: true,
                          icon: AppIcons.vodForward,
                          label: i18n('archive_forward'),
                          onTap: busy
                              ? null
                              : () {
                                  widget.onInteract?.call();
                                  widget.onForward();
                                },
                        ),
                      ),
                      _gap(
                        scale,
                        TvButton(
                          key: const ValueKey('tv-replay-rate'),
                          small: true,
                          label: '${i18n('archive_rate_short')} ${archiveRateLabel(rate)}',
                          onTap: busy ? null : widget.onRate,
                        ),
                      ),
                      _gap(
                        scale,
                        TvButton(
                          key: const ValueKey('tv-replay-quality'),
                          small: true,
                          icon: TvIcons.quality,
                          label: quality == null ? i18n('tv_quality') : '${i18n('tv_quality')} ${quality.quality}',
                          onTap: qualities.isNotEmpty && !busy ? widget.onQuality : null,
                        ),
                      ),
                      _gap(
                        scale,
                        TvButton(
                          key: const ValueKey('tv-replay-episodes'),
                          small: true,
                          icon: TvIcons.roomList,
                          label: i18n('archive_scenes'),
                          onTap: widget.onEpisodes,
                        ),
                      ),
                      _gap(
                        scale,
                        TvButton(
                          key: const ValueKey('tv-replay-danmaku'),
                          small: true,
                          icon: widget.danmakuOn ? TvIcons.danmakuOn : TvIcons.danmakuOff,
                          label: i18n(widget.danmakuOn ? 'tv_danmaku_on' : 'tv_danmaku_off'),
                          selected: widget.danmakuOn,
                          onTap: () {
                            widget.onInteract?.call();
                            widget.onDanmaku();
                          },
                        ),
                      ),
                      _gap(
                        scale,
                        TvButton(
                          key: const ValueKey('tv-replay-switch'),
                          small: true,
                          icon: AppIcons.vodCatalog,
                          label: i18nOr('tv_replay_switch', i18nChinese ? '切换回放' : 'Switch replay'),
                          onTap: widget.onPickReplay,
                        ),
                      ),
                      if (controller.canReturnToLive && widget.onLeaveArchive != null)
                        _gap(
                          scale,
                          TvButton(
                            key: const ValueKey('tv-replay-return-live'),
                            small: true,
                            icon: TvIcons.modeLive,
                            kind: TvButtonKind.primary,
                            label: i18n('archive_return_live'),
                            onTap: busy ? null : widget.onLeaveArchive,
                          ),
                        ),
                      if (widget.onSettings != null)
                        TvButton(
                          key: const ValueKey('tv-replay-more'),
                          small: true,
                          icon: TvIcons.menuSettings,
                          label: i18n('tv_room_more_settings'),
                          onTap: widget.onSettings,
                        ),
                    ],
                  ),
                ),
              ),
            ),
            SizedBox(height: scale.px(6)),
            Text(
              i18nOr(
                'tv_replay_keys_hint',
                i18nChinese
                    ? '← → 调节进度 · 确认键 暂停/控制 · ↑ ↓ 选场次 · 菜单键 设置 · 返回键 退出'
                    : 'Left/Right seek · OK pause/controls · Up/Down episodes · Menu settings · Back exit',
              ),
              style: scale.font(TvTextSize.small, color: OnVideoColors.secondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _gap(TvScale scale, Widget child) => Padding(
    padding: EdgeInsets.only(right: scale.px(10)),
    child: child,
  );
}

/// Focusable TV progress bar: `←/→` seek, `OK` toggles playback, `↓` returns to
/// the button row.
class _TvReplayProgressBar extends StatelessWidget {
  const new({
    required this.focusNode,
    required this.position,
    required this.duration,
    required this.enabled,
    required this.onSeekStep,
    required this.onConfirm,
    required this.onDown,
    this.onSeekCommit,
  });

  final FocusNode focusNode;
  final Duration position;
  final Duration duration;
  final bool enabled;
  final ValueChanged<int> onSeekStep;
  final VoidCallback? onSeekCommit;
  final VoidCallback onConfirm;
  final VoidCallback onDown;

  @override
  Widget build(BuildContext context) {
    final palette = TvTheme.of(context);
    final scale = TvScale.of(context);
    final fraction = duration > Duration.zero
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    final time = scale.font(TvTextSize.small, color: OnVideoColors.foreground).tabular;
    return TvFocusable(
      key: const ValueKey('tv-replay-progress-bar'),
      focusNode: focusNode,
      enabled: enabled,
      ring: false,
      zoom: false,
      onKey: (_, event) {
        final key = event.logicalKey;
        final horizontal = key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight;
        if (horizontal && event is KeyUpEvent) {
          onSeekCommit?.call();
          return KeyEventResult.handled;
        }
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
        if (horizontal) {
          onSeekStep(key == LogicalKeyboardKey.arrowRight ? 1 : -1);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowDown) {
          onDown();
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent && isTvConfirmKey(key)) {
          onConfirm();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      builder: (context, focused) => Row(
        children: [
          Text(vodTime(position), key: const ValueKey('tv-replay-clock'), style: time),
          SizedBox(width: scale.px(14)),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth.isFinite ? constraints.maxWidth : 0.0;
                final knob = scale.px(focused ? 16 : 10);
                final left = (width * fraction - knob / 2).clamp(0.0, width > knob ? width - knob : 0.0);
                return SizedBox(
                  height: scale.px(22),
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(scale.px(4)),
                        child: SizedBox(
                          height: scale.px(focused ? 8 : 5),
                          width: width,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              const ColoredBox(color: OnVideoColors.scrimMid),
                              FractionallySizedBox(
                                alignment: Alignment.centerLeft,
                                widthFactor: fraction,
                                child: ColoredBox(color: focused ? palette.focusRing : palette.accent),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        left: left,
                        child: Container(
                          width: knob,
                          height: knob,
                          decoration: BoxDecoration(
                            color: focused ? palette.focusRing : palette.accent,
                            shape: BoxShape.circle,
                            border: focused ? Border.all(color: palette.accent, width: scale.px(2)) : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          SizedBox(width: scale.px(14)),
          Text(vodTime(duration), key: const ValueKey('tv-replay-duration'), style: time),
        ],
      ),
    );
  }
}

/// Native forced-dark TV side drawer listing multi-part replay segments, loaded
/// creator recordings, and a `"更多回放"` catalog picker trigger.
class TvReplayEpisodesPanel extends StatefulWidget {
  /// Creates the episodes drawer for [controller].
  const new({
    required this.controller,
    required this.onSelectPart,
    required this.onSelectRecording,
    required this.onPickReplay,
    required this.onClose,
    this.onLeaveArchive,
    super.key,
  });

  /// Active room controller in archive mode.
  final LiveRoomController controller;

  /// Switches to a multi-part segment within the active recording.
  final ValueChanged<ArchiveVideo> onSelectPart;

  /// Switches to another loaded recording by the same creator.
  final ValueChanged<ArchiveRecording> onSelectRecording;

  /// Opens the replay catalog picker to choose another recording or presenter.
  final VoidCallback onPickReplay;

  /// Closes the drawer and returns focus to the player surface.
  final VoidCallback onClose;

  /// Returns to the original live room when available.
  final VoidCallback? onLeaveArchive;

  /// Standardized TV replay drawer width on the 960×540 canvas.
  static const double width = 400;

  @override
  State<TvReplayEpisodesPanel> createState() => _TvReplayEpisodesPanelState();
}

class _TvReplayEpisodesPanelState extends State<TvReplayEpisodesPanel> {
  final FocusNode _initialFocus = FocusNode(debugLabel: 'tv replay episodes initial');
  final FocusNode _listFocus = FocusNode(debugLabel: 'tv replay episodes list');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_initialFocus.context != null && _initialFocus.canRequestFocus) {
        _initialFocus.requestFocus();
        return;
      }
      tvFocusFirst(_listFocus);
    });
  }

  @override
  void dispose() {
    _initialFocus.dispose();
    _listFocus.dispose();
    super.dispose();
  }

  String _recordingSubtitle(ArchiveRecording item) {
    final date = item.date;
    return [
      if (date != null) '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
      if (item.duration > Duration.zero) vodTime(item.duration),
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final palette = TvTheme.of(context);
    final scale = TvScale.of(context);
    final drawerWidth = math.min(scale.px(TvReplayEpisodesPanel.width), MediaQuery.sizeOf(context).width * 0.46);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is KeyUpEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.escape ||
            key == LogicalKeyboardKey.goBack ||
            key == LogicalKeyboardKey.browserBack ||
            key == LogicalKeyboardKey.arrowLeft) {
          widget.onClose();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: FocusTraversalGroup(
        child: Container(
          key: const ValueKey('tv-replay-episodes-panel'),
          width: drawerWidth,
          color: palette.drawerSurface,
          padding: EdgeInsets.fromLTRB(
            scale.px(20),
            scale.px(TvOverscan.vertical),
            scale.px(20),
            scale.px(TvOverscan.vertical),
          ),
          child: ListenableBuilder(
            listenable: widget.controller,
            builder: (context, _) {
              final controller = widget.controller;
              final archive = controller.archive;
              final selection = controller.archiveSelection;
              final busy = archive?.busy ?? false;
              final parts = archive?.segments ?? const <ArchiveVideo>[];
              final recordings = selection == null
                  ? const <ArchiveRecording>[]
                  : selection.recordings.isEmpty
                  ? [selection.recording]
                  : selection.recordings;
              final activePartIndex = parts.indexWhere((part) => part.id == archive?.video?.id);
              final focusPartIndex = activePartIndex >= 0 ? activePartIndex : 0;
              final activeRecIndex = selection == null
                  ? -1
                  : recordings.indexWhere((item) => item.id == selection.recording.id);
              final focusRecIndex = activeRecIndex >= 0 ? activeRecIndex : 0;
              final focusMore = parts.length <= 1 && recordings.length <= 1;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    i18n('archive_scenes'),
                    style: scale.font(TvTextSize.title, weight: FontWeight.w600, color: palette.text),
                  ),
                  if (controller.archiveTitle.trim().isNotEmpty) ...[
                    SizedBox(height: scale.px(4)),
                    Text(
                      controller.archiveTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: scale.font(TvTextSize.small, color: palette.textSecondary),
                    ),
                  ],
                  SizedBox(height: scale.px(12)),
                  Expanded(
                    child: Focus(
                      focusNode: _listFocus,
                      canRequestFocus: false,
                      skipTraversal: true,
                      child: ListView(
                        padding: EdgeInsets.only(bottom: scale.px(12)),
                        children: [
                          if (parts.length > 1) ...[
                            Padding(
                              padding: EdgeInsets.only(bottom: scale.px(6)),
                              child: Text(
                                i18n('archive_parts', args: {'count': '${parts.length}'}),
                                style: scale.font(
                                  TvTextSize.small,
                                  weight: FontWeight.w600,
                                  color: palette.textSecondary,
                                ),
                              ),
                            ),
                            for (final (index, part) in parts.indexed)
                              TvOptionRow(
                                key: ValueKey('tv-replay-part-${part.id}'),
                                focusNode: index == focusPartIndex ? _initialFocus : null,
                                label:
                                    '${(index + 1).toString().padLeft(2, '0')}  '
                                    '${part is BilibiliArchivePart ? part.part.title : part.title}',
                                description: part.duration > Duration.zero ? vodTime(part.duration) : null,
                                current: part.id == archive?.video?.id,
                                onTap: busy || part.id == archive?.video?.id ? null : () => widget.onSelectPart(part),
                              ),
                            SizedBox(height: scale.px(14)),
                          ],
                          if (recordings.isNotEmpty) ...[
                            Padding(
                              padding: EdgeInsets.only(bottom: scale.px(6)),
                              child: Text(
                                i18n('archive_creator_replays'),
                                style: scale.font(
                                  TvTextSize.small,
                                  weight: FontWeight.w600,
                                  color: palette.textSecondary,
                                ),
                              ),
                            ),
                            for (final (index, item) in recordings.indexed)
                              TvOptionRow(
                                key: ValueKey('tv-replay-recording-${item.id}'),
                                focusNode: !focusMore && parts.length <= 1 && index == focusRecIndex
                                    ? _initialFocus
                                    : null,
                                label: archiveDisplayTitle(item.title, author: item.author),
                                description: _recordingSubtitle(item),
                                current: item.id == selection?.recording.id,
                                onTap: busy || item.id == selection?.recording.id
                                    ? null
                                    : () => widget.onSelectRecording(item),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  Divider(height: scale.px(1), thickness: scale.px(1), color: palette.divider),
                  Padding(
                    padding: EdgeInsets.only(top: scale.px(12)),
                    child: Wrap(
                      spacing: scale.px(10),
                      runSpacing: scale.px(10),
                      children: [
                        TvButton(
                          key: const ValueKey('tv-replay-episodes-more'),
                          focusNode: focusMore ? _initialFocus : null,
                          small: true,
                          icon: AppIcons.vodCatalog,
                          label: i18nOr('tv_replay_more', i18nChinese ? '更多回放' : 'More replays'),
                          onTap: widget.onPickReplay,
                        ),
                        if (controller.canReturnToLive && widget.onLeaveArchive != null)
                          TvButton(
                            key: const ValueKey('tv-replay-episodes-return-live'),
                            small: true,
                            icon: TvIcons.modeLive,
                            kind: TvButtonKind.primary,
                            label: i18n('archive_return_live'),
                            onTap: busy ? null : widget.onLeaveArchive,
                          ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
