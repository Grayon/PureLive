import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:live_core/live_core.dart';
import 'package:live_player/live_player.dart';
import 'package:live_store/live_store.dart';
import 'package:live_ui/live_ui.dart';
import 'package:live_vod/live_vod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pure_live/app/bootstrap.dart';
import 'package:pure_live/app/music_player.dart';
import 'package:pure_live/app/network.dart';
import 'package:pure_live/app/services.dart';
import 'package:pure_live/app/ui_mode.dart';
import 'package:pure_live/app/video_catalog.dart';
import 'package:pure_live/app/vod.dart';
import 'package:pure_live/features/live_play/dialogs/room_dialogs.dart' show sleepTimerMaxMinutes, sleepTimerPresets;
import 'package:pure_live/features/live_play/logic/background_playback.dart';
import 'package:pure_live/features/live_play/logic/predictive_back.dart';
import 'package:pure_live/features/live_play/logic/room_controller.dart';
import 'package:pure_live/features/live_play/player/player_view.dart' show videoFits;
import 'package:pure_live/features/live_play/player/video_frame_export.dart';
import 'package:pure_live/features/live_play/replay/replay_scrub.dart';
import 'package:pure_live/i18n/i18n.dart';
import 'package:pure_live/routes/app_navigator.dart';
import 'package:pure_live/routes/route_args.dart';
import 'package:pure_live/routes/route_observer.dart';
import 'package:pure_live/shared/danmaku/danmaku_settings.dart';
import 'package:pure_live/shared/danmaku/emotes.dart';
import 'package:pure_live/shared/danmaku/styled_danmaku_overlay.dart';
import 'package:pure_live/shared/danmaku/user_marks.dart';
import 'package:pure_live/shared/remote/playback_remote.dart';
import 'package:pure_live/shared/remote/playback_target.dart';
import 'package:pure_live/shared/rooms/archive/archive_public_site.dart';
import 'package:pure_live/shared/rooms/archive/archive_recording.dart';
import 'package:pure_live/shared/rooms/archive/bilibili_archive_controller.dart';
import 'package:pure_live/shared/rooms/archive_navigation.dart';
import 'package:pure_live/shared/rooms/auto_room_switch.dart';
import 'package:pure_live/shared/rooms/playback_hud.dart';
import 'package:pure_live/shared/rooms/playback_interruption.dart';
import 'package:pure_live/shared/rooms/playback_lines.dart';
import 'package:pure_live/shared/rooms/room_area.dart';
import 'package:pure_live/shared/rooms/room_gain.dart';
import 'package:pure_live/shared/rooms/room_menu.dart';
import 'package:pure_live/shared/rooms/room_rotation_dialog.dart';
import 'package:pure_live/shared/rooms/room_texts.dart';
import 'package:pure_live/shared/rooms/timed_room_rotation.dart';
import 'package:pure_live/shared/translate/translation_host.dart';
import 'package:pure_live/shared/translate/translation_widgets.dart';
import 'package:pure_live/shared/translate/tv_translation_dialog.dart';
import 'package:pure_live/tv/room/tv_chat_panel.dart';
import 'package:pure_live/tv/room/tv_danmaku_drawer.dart';
import 'package:pure_live/tv/room/tv_replay_overlays.dart';
import 'package:pure_live/tv/room/tv_room_overlays.dart';
import 'package:pure_live/tv/room/tv_room_settings_panel.dart';
import 'package:pure_live/tv/room/tv_super_chat_panel.dart';
import 'package:pure_live/tv/tv_navigation.dart';
import 'package:pure_live/tv/tv_theme.dart';
import 'package:pure_live/tv/wallpaper/tv_wallpaper_layer.dart';
import 'package:pure_live/tv/widgets/tv_button.dart';
import 'package:pure_live/tv/widgets/tv_dialogs.dart';
import 'package:pure_live/tv/widgets/tv_focus_region.dart';
import 'package:pure_live/tv/widgets/tv_focusable.dart';
import 'package:pure_live/tv/widgets/tv_room_appointment.dart';
import 'package:pure_live/tv/widgets/tv_room_dialog.dart';
import 'package:pure_live/tv/widgets/tv_saved_queue_add.dart';
import 'package:pure_live/tv/widgets/tv_settings_rows.dart';
import 'package:pure_live/tv/widgets/tv_status.dart';
import 'package:pure_live/tv/widgets/tv_video_frame_capture.dart';

/// The player settings (M9) as the engine's configuration (the phone room's
/// rule, M13.3). Native surfaces require an actual TV probe and explicit opt-in;
/// multiview disables both native surface and separate-window modes.
MpvEngineConfig tvEngineConfig(
  SettingsStore settings, {
  bool allowLiveRewind = true,
  bool allowStandaloneWindow = true,
  bool allowNativeSurfaceView = true,
  bool forceSoftwareDecode = false,
  bool television = false,
  int concurrentCells = 1,
  int? totalMemoryBytes,
}) {
  final platform = mpvPlatformOf(defaultTargetPlatform) ?? MpvPlatform.linux;
  final liveRewindEnabled = allowLiveRewind && settings.get(Settings.livePlayRewind);
  final budget = MpvDemuxerBudget.forDevice(
    totalMemoryBytes: totalMemoryBytes ?? deviceMemoryBytes,
    android: platform == MpvPlatform.android,
    concurrentCells: concurrentCells,
    liveRewindEnabled: liveRewindEnabled,
  );
  return MpvEngineConfig(
    platform: platform,
    hardwareDecoding: !forceSoftwareDecode && settings.get(Settings.enableCodec),
    customOutput: settings.get(Settings.customPlayerOutput),
    standaloneWindow: allowStandaloneWindow && settings.get(Settings.standaloneMpvWindow),
    videoOutputDriver:
        !allowStandaloneWindow &&
            (defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.linux)
        ? 'libmpv'
        : settings.get(Settings.videoOutputDriver),
    hardwareDecoder: settings.get(Settings.videoHardwareDecoder),
    audioOutputDriver: settings.get(Settings.audioOutputDriver),
    androidCompatibility: settings.get(Settings.playerCompatMode),
    androidSurfaceView:
        !forceSoftwareDecode &&
        allowNativeSurfaceView &&
        television &&
        defaultTargetPlatform == TargetPlatform.android &&
        settings.get(Settings.tvNativeSurfaceView) &&
        settings.get(Settings.enableCodec) &&
        (!settings.get(Settings.customPlayerOutput) || settings.get(Settings.videoHardwareDecoder) != 'no') &&
        !settings.get(Settings.videoMirror) &&
        (!settings.get(Settings.customPlayerOutput) || settings.get(Settings.videoOutputDriver) == 'mediacodec_embed'),
    rtxVideoSuperResolution: settings.get(Settings.enableRtxVsr),
    volumeGainDb: settings.get(Settings.volumeBoostDb),
    liveRewindEnabled: liveRewindEnabled,
    liveRewindDiskMiB: settings.get(Settings.livePlayRewindMiB),
    demuxerMaxBytes: budget.demuxerMaxBytes,
    demuxerMaxBackBytes: budget.demuxerMaxBackBytes,
    cacheSecs: budget.cacheSecs,
    demuxerReadaheadSecs: budget.demuxerReadaheadSecs,
  );
}

/// The basic TV room (pure_live_TV `LivePlayPage` and `PlayerKeyScope`;
/// arguments: [TvRoomArgs] or a lone `LiveRoom`).
///
/// The picture fills the screen with the flying danmaku over it. The remote:
/// - OK shows or hides the controls (quality, line, danmaku, follow,
///   refresh, room list); on a failed or offline room OK retries;
/// - Up and Down switch to the previous or next room of the list the room
///   was opened from (presses within 300 ms add up, then one switch), the
///   list wraps around; a banner names the new room;
/// - Left, Right or Menu open the room list on the side;
/// - Back closes the list, then the controls, then leaves, telling the page
///   below which room was shown last (its card takes the focus).
///
/// The logic is the phone room's `LiveRoomController` (one per room, with
/// its own playback session); only the layout and the keys are the TV's.
/// The fuller TV room (programme guide, catch-up, danmaku panel) is M14.2.
class TvLivePlayPage extends ConsumerStatefulWidget {
  /// Creates the room for [route].
  const new({required this.route, super.key});

  /// The path and arguments the room was opened with.
  final RouteArgs route;

  @override
  ConsumerState<TvLivePlayPage> createState() => TvLivePlayPageState();
}

enum _QueueAction { toggleCurrent, start, stop, open, up, down, remove, schedule, add }

/// The TV room's state (tests read [index] and [controller]).
class TvLivePlayPageState extends ConsumerState<TvLivePlayPage> {
  final RoomAreaVisit _roomAreaVisit = RoomAreaVisit();

  Future<void> _showRoomArea() async {
    final owner = _controller;
    if (owner == null || !RoomAreaVisit.canOpen(owner.room)) return;
    final room = owner.room;
    _hide();
    await _roomAreaVisit.open(
      anchor: context,
      site: owner.site,
      room: room,
      isCurrent: () =>
          mounted &&
          identical(owner, _controller) &&
          !owner.isDisposed &&
          owner.room.hasSameIdentity(room) &&
          owner.room.broadcastId == room.broadcastId,
    );
  }

  final FocusNode _keys = FocusNode(debugLabel: 'tv room keys');
  final FocusNode _firstControl = FocusNode(debugLabel: 'tv room first control');
  final FocusNode _replayPlayFocus = FocusNode(debugLabel: 'tv replay play');
  final FocusNode _controlsFocus = FocusNode(debugLabel: 'tv room controls');
  final FocusNode _captureFocus = FocusNode(debugLabel: 'tv room frame capture');
  final _frameCapture = TvVideoFrameCaptureAction();
  final FocusNode _superChatFocus = FocusNode(debugLabel: 'tv room super chats');
  final FocusNode _chatFocus = FocusNode(debugLabel: 'tv room complete chat');
  late final ReplayScrubController _replayScrub = ReplayScrubController(
    archive: () => _controller?.archive,
    onInteract: _onReplayScrubInteract,
    onHolding: _onReplayScrubHold,
  );
  FocusNode? _settingsInitialFocus;
  bool _chatOpen = false;
  bool _episodesOpen = false;
  bool _pickingReplay = false;
  bool _scrubHolding = false;
  ArchiveRoomArguments? _archiveArgs;
  bool _holdsBackChannel = false;
  List<LiveRoom> _playlist = const [];
  int _index = 0;
  LiveRoomController? _controller;
  AutoRoomSwitch? _autoRoomSwitch;
  late final TimedRoomRotation _rotation = TimedRoomRotation(switchTo: _rotateTo);
  late final AppLifecycleListener _rotationLifecycle;
  List<LiveRoom> _rotationRooms = const [];
  bool _rotationForeground = true;
  StreamSubscription<List<LiveRoom>>? _queueRotationEdits;
  StreamSubscription<List<LiveRoom>>? _followsSyncSub;
  StreamSubscription<PlaybackState>? _autoRoomStates;
  StreamSubscription<bool>? _mirrorSubscription;
  bool _syncFollows = false;
  bool _temporarySoftwareDecode = false;
  Future<void> Function(LiveRoomController)? _detachTranslationRoom;
  StreamSubscription<bool>? _followSubscription;
  String? _followWatchedKey;
  bool _followed = false;
  PlaybackSession? _session;
  MpvEngineConfig? _sessionConfig;
  final _retired = Completer<void>();
  final Set<Future<void>> _pendingRetirements = {};
  late final Future<void> _wallpaperReady;
  RoomBackgroundPolicy? _background;
  String? _problem;
  bool _controls = false;
  bool _panel = false;

  /// The play settings on the right (A17.4 c3, c7).
  bool _settings = false;
  TvRoomSettingsTab _settingsTab = TvRoomSettingsTab.danmaku;
  bool _superChatPanel = false;
  bool _banner = false;
  Timer? _hideControls;
  Timer? _hideBanner;
  Timer? _debounce;
  int _pendingDelta = 0;
  ValueNotifier<LiveRoom?>? _shown;
  PlaybackRemote? _remote;
  RemotePlaybackTarget? _remoteTarget;

  /// How long the controls stay without a key.
  static const Duration controlsTimeout = Duration(seconds: 6);

  /// Presses within this window add up to one switch.
  static const Duration switchWindow = Duration(milliseconds: 300);

  /// How long the banner of a new room stays.
  static const Duration bannerTime = Duration(seconds: 3);

  /// The room's logic; null when the arguments were unusable.
  LiveRoomController? get controller => _controller;

  /// The room's place in the list.
  int get index => _index;

  /// The list switched through.
  List<LiveRoom> get playlist => _playlist;

  /// Whether temporary software decode is active for this room visit only (#332).
  bool get temporarySoftwareDecode => _temporarySoftwareDecode;

  /// Active playback engine configuration for testing/diagnostics.
  @visibleForTesting
  MpvEngineConfig? get sessionConfig => _sessionConfig;

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _rotationForeground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _rotationLifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _rotationForeground = state == AppLifecycleState.resumed;
        _syncAutoRoomSwitch();
      },
    );
    // One video at a time on a box: the video background waits (A17.8).
    _wallpaperReady = TvWallpaperVideo.hold();
    // Music gives the speakers to the room.
    unawaited(yieldMusicToOtherPlayback(ref));
    final arguments = widget.route.arguments;
    if (arguments case LiveRoomArgs(:final onRetire)) {
      onRetire?.call(_retired.future);
    }
    if (arguments case final ArchiveRoomArguments archiveArgs) {
      _archiveArgs = archiveArgs;
      archiveArgs.onRetire?.call(_retired.future);
    }
    final (room, list, initialArchive) = switch (arguments) {
      final ArchiveRoomArguments args => (args.selection.presenter, const <LiveRoom>[], args.selection),
      final TvRoomArgs args => (args.room, args.playlist, null),
      LiveRoomArgs(:final room, :final playlist) => (room, playlist, null),
      final LiveRoom room => (room, const <LiveRoom>[], null),
      _ => (null, const <LiveRoom>[], null),
    };
    if (room == null) {
      _problem = i18n('get_room_info_failed_retry');
      return;
    }
    if (arguments is TvRoomArgs) {
      _shown = arguments.shown;
      _syncFollows = arguments.syncFollows;
    }
    if (defaultTargetPlatform == TargetPlatform.android && !RoomBackChannel.instance.held) {
      _holdsBackChannel = true;
      unawaited(RoomBackChannel.instance.hold(this, _nativeBack));
    }
    final at = list.indexWhere(room.hasSameIdentity);
    _playlist = at < 0 ? [room, ...list] : list;
    _index = at < 0 ? 0 : at;
    if (_syncFollows) {
      _followsSyncSub = ref.read(storeProvider).follows.watchAll().listen(_mergeLiveFollows, onError: (Object _) {});
    }
    _remote = ref.read(appServicesProvider).remoteControl;
    final baseTarget = playbackRemoteTarget(
      available: () => mounted && (ModalRoute.isCurrentOf(context) ?? true),
      room: () => _room,
      session: () => _controller?.session,
      refresh: () async => await _controller?.load(),
      volume: (value) async => await _controller?.setVolume(value, save: true),
      navigation: {
        for (final key in ['previous', 'next', 'up', 'down', 'left', 'right', 'ok', 'back']) key: () => _remoteKey(key),
        'danmaku': () async {
          final settings = ref.read(storeProvider).settings;
          final visible = settings.get(Settings.enableDanmakuDisplay) && !settings.get(Settings.hideDanmaku);
          await setTvDanmakuVisible(settings, visible: !visible);
          return true;
        },
        'follow': _remoteFollow,
      },
    );
    _remoteTarget = RemotePlaybackTarget(
      available: baseTarget.available,
      scope: baseTarget.scope,
      suspend: baseTarget.suspend,
      execute: baseTarget.execute,
      snapshot: () => {...baseTarget.snapshot(), 'followed': _followed},
    );
    _remote!.register(_remoteTarget!);
    _autoRoomSwitch = AutoRoomSwitch(
      store: ref.read(storeProvider),
      onRefresh: () async => await _controller?.load(preservePause: true),
      siteOf: ref.read(sitesProvider).maybeOf,
      maySwitch: () =>
          !_rotation.active &&
          !(_controller?.interruptionHeld ?? false) &&
          !(_controller?.isArchive ?? false) &&
          mounted &&
          _controller?.sleepDeadline == null &&
          !(_controller?.sleepTimerFinished ?? false) &&
          (ModalRoute.isCurrentOf(context) ?? true) &&
          (_controller?.mayAutoStart?.call() ?? true),
      onSwitch: (next) {
        if (!mounted) return;
        var index = _playlist.indexWhere(next.hasSameIdentity);
        if (index < 0) {
          index = _playlist.length;
          _playlist = [..._playlist, next];
        }
        switchTo(index, automatic: true);
      },
      onExhausted: () => AppNavigator.toast(i18n('auto_room_switch_stopped')),
    );
    liveRouteObserver.topPage.addListener(_syncAutoRoomSwitch);
    liveRouteObserver.openPopups.addListener(_syncAutoRoomSwitch);
    _mirrorSubscription = ref
        .read(storeProvider)
        .settings
        .watch(Settings.videoMirror)
        .distinct()
        .listen(_onVideoMirrorChanged);
    _open(_playlist[_index], initialArchive: initialArchive);
  }

  Future<void> _nativeBack() async {
    if (!mounted) return;
    await Navigator.of(context).maybePop();
  }

  static bool _sessionUsesAndroidSurfaceView(PlaybackSession? session, MpvEngineConfig? config) {
    if (session == null || config == null || !config.useAndroidSurfaceView) return false;
    final engine = session.engine;
    return engine is! MpvEngine || engine.controller.usesAndroidSurfaceView;
  }

  void _mergeLiveFollows(List<LiveRoom> follows) {
    if (!mounted || _rotation.active) return;
    final currentRoom = _room;
    final sites = ref.read(sitesProvider);
    final liveByKey = <String, LiveRoom>{
      for (final room in follows)
        if (room.effectiveLiveStatus == LiveStatus.live && sites.maybeOf(room.platform) != null) room.identityKey: room,
    };
    final merged = <LiveRoom>[];
    final seen = <String>{};
    for (final existing in _playlist) {
      final key = existing.identityKey;
      if (!seen.add(key)) continue;
      if (liveByKey[key] case final fresh?) {
        merged.add(fresh);
      } else if (currentRoom != null && existing.hasSameIdentity(currentRoom)) {
        merged.add(existing);
      }
    }
    for (final entry in liveByKey.entries) {
      if (seen.add(entry.key)) merged.add(entry.value);
    }
    if (merged.isEmpty && currentRoom != null) merged.add(currentRoom);
    final found = currentRoom == null ? 0 : merged.indexWhere(currentRoom.hasSameIdentity);
    final nextIndex = found < 0 ? 0 : found;
    setState(() {
      _playlist = merged;
      _index = nextIndex;
    });
  }

  /// Toggles session-only software decoding for the current room visit (#332),
  /// e.g. to work around Kuaishou PK green screen/tearing without changing
  /// global hardware-decode preferences.
  void toggleTemporarySoftwareDecode() {
    final room = _room;
    if (!mounted || room == null) return;
    final controller = _controller;
    final archiveReopen = controller != null && controller.isArchive && controller.archiveSelection != null
        ? ArchiveSelection(
            recording: controller.archiveSelection!.recording,
            recordings: controller.archiveSelection!.recordings,
            room: controller.archiveSelection!.room,
            partId: controller.archive?.video?.id,
            resumeAt: controller.archivePosition > Duration.zero ? controller.archivePosition : null,
          )
        : null;
    setState(() {
      _temporarySoftwareDecode = !_temporarySoftwareDecode;
      _open(archiveReopen?.presenter ?? room, initialArchive: archiveReopen);
    });
    _hide();
    AppNavigator.toast(
      _temporarySoftwareDecode
          ? (i18nChinese ? '本场已临时切换为软件解码' : 'Switched to temporary software decode for this room')
          : (i18nChinese ? '已恢复默认解码方式' : 'Restored default decoding'),
    );
  }

  void _onVideoMirrorChanged(bool mirrored) {
    if (!mounted || !mirrored) return;
    final room = _room;
    if (room == null || !_sessionUsesAndroidSurfaceView(_session, _sessionConfig)) return;
    // Native SurfaceView underlay cannot mirror MediaCodec pixels via View.setScaleX(-1f);
    // reopen cleanly on Flutter's SurfaceProducer path so VideoReflection applies.
    final controller = _controller;
    if (controller != null && controller.isArchive && controller.archiveSelection != null) {
      final selection = controller.archiveSelection!;
      final reopen = ArchiveSelection(
        recording: selection.recording,
        recordings: selection.recordings,
        room: selection.room,
        partId: controller.archive?.video?.id,
        resumeAt: controller.archivePosition > Duration.zero ? controller.archivePosition : null,
      );
      setState(() => _open(reopen.presenter, initialArchive: reopen));
      return;
    }
    setState(() => _open(room));
  }

  void _open(LiveRoom room, {bool automatic = false, ArchiveSelection? initialArchive}) {
    final audioOnly = automatic && (_controller?.audioOnly ?? false);
    _autoRoomSwitch?.setRoom(room, automatic: automatic);
    final previousClose = _closeRoom();
    TvWallpaperVideo.trackCleanup(previousClose);
    final sites = ref.read(sitesProvider);
    final site =
        sites.maybeOf(room.platform) ??
        (initialArchive != null
            ? PublicVideoArchiveSite.forSelection(initialArchive, ref.read(publicVideoSourcesProvider))
            : null);
    if (site == null) {
      _problem = i18n('platform_retired');
      return;
    }
    _problem = null;
    _shown?.value = room;
    final store = ref.read(storeProvider);
    final danmaku = ref.read(danmakuProvider);
    final config = _sessionConfig = tvEngineConfig(
      store.settings,
      forceSoftwareDecode: _temporarySoftwareDecode,
      television: ref.read(televisionDeviceProvider),
    );
    final session = _session = ref.read(playbackSessionFactoryProvider)(config: config);
    final controller = _controller = LiveRoomController(
      room: room,
      site: site,
      archiveSiteOf: sites.maybeOf,
      archiveFactory: roomArchiveFactory(ref, session),
      initialArchive: initialArchive,
      session: session,
      danmaku: danmaku.connectionFor(site.id),
      danmakuSupported: danmaku.supports(site.id),
      store: store,
      interruptions: PlaybackInterruptionRegistry.instance,
      mayRestoreInterruption: () =>
          mounted && _rotationForeground && liveRouteObserver.isPageVisible(ModalRoute.of(context)),
      // A TV box plays at full volume; the TV's own volume governs.
      mobile: defaultTargetPlatform == TargetPlatform.android,
      toast: (message) => AppNavigator.toast(message),
      network: ref.read(networkProbeProvider),
      emotes: ref.read(emoteLibraryProvider),
      initialAudioOnly: audioOnly,
    );
    _background = RoomBackgroundPolicy(controller: controller, settings: store.settings)..start();
    final translationHost = ref.read(translationHostProvider);
    _detachTranslationRoom = translationHost.detachRoom;
    unawaited(translationHost.attachRoom(controller));
    controller.addListener(_syncAutoRoomSwitch);
    _autoRoomStates = session.states.listen((_) => _syncAutoRoomSwitch());
    _syncFollowSubscription(controller);
    _replayScrub.syncOwner();
    // Wait for both wallpaper teardown and the previous room's hardware
    // decoder/DispLink release (bounded) before starting the replacement room.
    unawaited(
      Future.wait<void>([
        _wallpaperReady,
        previousClose.catchError((Object _) {}).timeout(const Duration(milliseconds: 1500), onTimeout: () {}),
      ]).then((_) async {
        if (!mounted || !identical(_controller, controller)) return;
        await controller.start();
        if (!mounted || !identical(_controller, controller)) return;
        _replayScrub.syncOwner();
      }),
    );
  }

  LiveRoom? _followTarget(LiveRoomController? controller) {
    if (controller == null) return null;
    if (controller.isArchive) return controller.archiveSelection?.room;
    return controller.room;
  }

  void _syncFollowSubscription(LiveRoomController controller) {
    final target = _followTarget(controller);
    if (target == null) {
      if (_followWatchedKey != null || _followSubscription != null || _followed) {
        _followWatchedKey = null;
        unawaited(_followSubscription?.cancel());
        _followSubscription = null;
        if (mounted && _followed) {
          setState(() => _followed = false);
        } else {
          _followed = false;
        }
      }
      return;
    }
    final key = target.identityKey;
    if (_followWatchedKey == key && _followSubscription != null) return;
    _followWatchedKey = key;
    _followed = false;
    unawaited(_followSubscription?.cancel());
    _followSubscription = ref.read(storeProvider).follows.watchContains(target).listen((value) {
      if (mounted && identical(_controller, controller) && _followed != value) {
        setState(() => _followed = value);
      }
    });
  }

  void _syncAutoRoomSwitch() {
    final controller = _controller;
    if (controller == null) return;
    _replayScrub.syncOwner();
    _syncFollowSubscription(controller);
    controller.reevaluateInterruptionRestoration();
    if (_rotation.active) _rotation.observe(controller.room, eligible: _canRotate);
    _autoRoomSwitch?.update(
      room: controller.room,
      playback: controller.session.state,
      resolving: controller.stage == RoomStage.loading || controller.switching || controller.switchingLine,
      unavailable: controller.stage == RoomStage.unplayable || controller.stage == RoomStage.failed,
      replay: controller.playingCarousel,
    );
  }

  bool get _canRotate {
    final controller = _controller;
    return mounted &&
        _rotationForeground &&
        !_controls &&
        !_panel &&
        !_episodesOpen &&
        !_settings &&
        !_superChatPanel &&
        !_chatOpen &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        controller != null &&
        !controller.interruptionHeld &&
        !controller.isArchive &&
        !controller.switching &&
        !controller.switchingLine &&
        controller.sleepDeadline == null &&
        !controller.sleepTimerFinished &&
        (controller.stage == RoomStage.playing && controller.session.state.status == PlaybackStatus.playing ||
            controller.stage == RoomStage.offline && controller.room.isExplicitlyOfflineNow ||
            controller.stage == RoomStage.unplayable);
  }

  List<LiveRoom> _availableQueue(List<LiveRoom> rooms) {
    final sites = ref.read(sitesProvider);
    return rooms.where((room) => sites.maybeOf(room.platform) != null).toList();
  }

  bool _rotateTo(LiveRoom next) {
    if (!_canRotate || ref.read(sitesProvider).maybeOf(next.platform) == null) return false;
    final index = _rotationRooms.indexWhere(next.hasSameIdentity);
    if (index < 0) return false;
    _playlist = _rotationRooms;
    switchTo(index, automatic: true);
    return true;
  }

  Future<void> _startQueueRotation(List<LiveRoom> rooms, {LiveRoom? startRoom}) async {
    final order = await showTvChoice<RoomRotationOrder>(
      context,
      title: i18n('room_rotation_start'),
      current: RoomRotationOrder.values.firstWhere(
        (v) => v.name == ref.read(storeProvider).settings.get(Settings.roomRotationOrder),
        orElse: () => RoomRotationOrder.ordered,
      ),
      options: [
        TvChoice(value: RoomRotationOrder.ordered, label: i18n('room_rotation_ordered')),
        TvChoice(value: RoomRotationOrder.shuffled, label: i18n('room_rotation_random')),
      ],
    );
    if (order == null || !mounted) return;
    final text = await showTvInput(
      context,
      title: i18n('room_rotation_interval'),
      text: '${ref.read(storeProvider).settings.get(Settings.roomRotationSeconds)}',
      numeric: true,
      maxLength: 5,
    );
    if (text == null || !mounted) return;
    final seconds = int.tryParse(text.trim());
    if (seconds == null || seconds < 5 || seconds > 86400) {
      AppNavigator.toast(i18n('room_rotation_interval_invalid'));
      return;
    }
    final current = _room;
    final available = _availableQueue(rooms);
    if (current == null || available.length < 2) {
      AppNavigator.toast(i18n('room_rotation_unavailable'));
      return;
    }
    final target = startRoom ?? (available.any(current.hasSameIdentity) ? current : available.first);
    if (!target.hasSameIdentity(current)) {
      final index = available.indexWhere(target.hasSameIdentity);
      if (index < 0) return;
      _playlist = available;
      switchTo(index);
    }
    unawaited(
      saveRoomRotationOptions(ref.read(storeProvider).settings, (interval: Duration(seconds: seconds), order: order)),
    );
    _rotationRooms = List.unmodifiable(available);
    _rotation.start(
      _rotationRooms,
      interval: Duration(seconds: seconds),
      order: order,
    );
    unawaited(_queueRotationEdits?.cancel());
    _queueRotationEdits = ref
        .read(storeProvider)
        .savedRoomQueue
        .watch()
        .listen(
          (rooms) {
            if (!mounted || !_rotation.active) return;
            final available = _availableQueue(rooms);
            if (_rotation.updateRooms(available)) setState(() => _rotationRooms = List.unmodifiable(available));
            if (!_rotation.active) {
              unawaited(_queueRotationEdits?.cancel());
              _queueRotationEdits = null;
            }
            _syncAutoRoomSwitch();
          },
          onError: (Object _) {
            if (mounted) {
              _stopQueueRotation();
              AppNavigator.toast(i18n('room_rotation_queue_failed'));
            }
          },
        );
    _hide();
  }

  void _stopQueueRotation() {
    unawaited(_queueRotationEdits?.cancel());
    _queueRotationEdits = null;
    _rotation.stop();
    _rotationRooms = const [];
  }

  Future<void> _roomAppointment(LiveRoom room) =>
      showTvRoomAppointment(context, ref.read(storeProvider).roomSchedules, room);

  Future<void> _queueRoomAction(LiveRoom room, List<LiveRoom> rooms) async {
    final index = rooms.indexWhere(room.hasSameIdentity);
    if (index < 0) return;
    final action = await showTvChoice<_QueueAction>(
      context,
      title: room.nick.isEmpty ? room.roomId : room.nick,
      options: [
        TvChoice(value: _QueueAction.open, label: i18n('switch_live_room')),
        if (rooms.length > 1) TvChoice(value: _QueueAction.start, label: i18n('room_rotation_start')),
        TvChoice(value: _QueueAction.schedule, label: i18n('room_schedule_title')),
        if (index > 0) TvChoice(value: _QueueAction.up, label: i18n('room_switch_saved_move_up')),
        if (index + 1 < rooms.length) TvChoice(value: _QueueAction.down, label: i18n('room_switch_saved_move_down')),
        TvChoice(value: _QueueAction.remove, label: i18n('room_switch_saved_remove')),
      ],
    );
    if (!mounted || action == null) return;
    final store = ref.read(storeProvider).savedRoomQueue;
    if (action == _QueueAction.start) {
      await _startQueueRotation(rooms, startRoom: room);
      return;
    }
    if (action == _QueueAction.schedule) {
      await _roomAppointment(room);
      return;
    }
    if (action == _QueueAction.open) {
      final available = _availableQueue(rooms);
      final target = available.indexWhere(room.hasSameIdentity);
      if (target < 0) {
        AppNavigator.toast(i18n('platform_retired'));
        return;
      }
      _hide();
      _playlist = available;
      switchTo(target);
      return;
    }
    final changed = await switch (action) {
      _QueueAction.up => store.move(room, index - 1),
      _QueueAction.down => store.move(room, index + 1),
      _QueueAction.remove => store.remove(room),
      _ => Future.syncValue(false),
    };
    if (!changed && mounted) AppNavigator.toast(i18n('room_switch_saved_edit_failed'));
  }

  Future<void> _showSleepTimer() async {
    final controller = _controller;
    if (controller == null) return;
    final minutes = await showTvChoice<int>(
      context,
      title: i18n('sleep_timer'),
      subtitle: i18n('room_playback_timer_desc'),
      current: controller.sleepDeadline == null ? 0 : controller.sleepMinutes,
      options: [
        TvChoice(value: 0, label: i18n('disabled')),
        for (final minutes in sleepTimerPresets) TvChoice(value: minutes, label: '$minutes ${i18n('minutes')}'),
        TvChoice(value: -1, label: i18n('custom_sleep_minutes')),
      ],
    );
    if (!mounted || minutes == null || !identical(controller, _controller)) return;
    int? selected = minutes;
    if (minutes == -1) {
      final input = await showTvInput(
        context,
        title: i18n('room_playback_timer_custom_hint'),
        text: '${controller.sleepMinutes}',
        numeric: true,
        maxLength: 6,
      );
      if (!mounted || input == null || !identical(controller, _controller)) return;
      selected = int.tryParse(input.trim());
      if (selected == null || selected < 1 || selected > sleepTimerMaxMinutes) {
        AppNavigator.toast(i18n('custom_sleep_minutes_range'));
        return;
      }
    }
    controller.setSleepTimer(enabled: selected > 0, minutes: selected > 0 ? selected : controller.sleepMinutes);
    _hide();
  }

  Future<void> _showLiveRewind() async {
    final session = _session;
    if (session == null) return;
    final window = await session.liveRewindWindow();
    if (!mounted || !identical(session, _session)) return;
    if (window == null) {
      AppNavigator.toast(i18n('live_rewind_unavailable'));
      return;
    }
    final position = window.position;
    final range = window.range;
    final previous = position - const Duration(seconds: 15);
    final choice = await showTvChoice<Object>(
      context,
      title: i18n('live_rewind_title'),
      options: [
        if (position > range.start)
          TvChoice(value: previous < range.start ? range.start : previous, label: i18n('live_rewind_back')),
        TvChoice(value: range.start, label: i18n('live_rewind_beginning')),
        TvChoice(value: 'custom', label: i18n('live_rewind_custom')),
        TvChoice(value: range.end - const Duration(milliseconds: 200), label: i18n('live_rewind_to_live')),
      ],
    );
    if (!mounted || !identical(session, _session) || choice == null) return;
    var target = choice is Duration ? choice : null;
    if (choice == 'custom') {
      final max = (range.end - range.start).inSeconds;
      final input = await showTvInput(
        context,
        title: i18n('live_rewind_custom_hint', args: {'max': '$max'}),
        text: '${(position - range.start).inSeconds.clamp(0, max)}',
        numeric: true,
        maxLength: 6,
      );
      if (!mounted || input == null || !identical(session, _session)) return;
      final seconds = int.tryParse(input.trim());
      if (seconds == null || seconds < 0 || seconds > max) {
        AppNavigator.toast(i18n('live_rewind_position_invalid'));
        return;
      }
      target = range.start + Duration(seconds: seconds);
    }
    if (target != null && !await session.seekLiveCache(target) && mounted) {
      AppNavigator.toast(i18n('live_rewind_unavailable'));
    }
  }

  Future<void> _showSavedQueue() async {
    try {
      final store = ref.read(storeProvider).savedRoomQueue;
      final rooms = await store.all();
      if (!mounted) return;
      final current = _room;
      if (current == null) return;
      final saved = rooms.any(current.hasSameIdentity);
      final selected = await showTvChoice<Object>(
        context,
        title: i18n('room_switch_saved'),
        options: [
          TvChoice(
            value: _QueueAction.toggleCurrent,
            label: i18n(saved ? 'room_switch_saved_remove_current' : 'room_switch_saved_add_current'),
          ),
          TvChoice(value: _QueueAction.add, label: i18n('room_queue_pick_many')),
          if (_rotation.active)
            TvChoice(value: _QueueAction.stop, label: i18n('room_rotation_stop'))
          else if (rooms.length > 1)
            TvChoice(value: _QueueAction.start, label: i18n('room_rotation_start')),
          TvChoice(value: _QueueAction.schedule, label: i18n('room_schedule_title')),
          for (final room in rooms) TvChoice(value: room, label: room.nick.isEmpty ? room.roomId : room.nick),
        ],
      );
      if (!mounted || selected == null) return;
      switch (selected) {
        case _QueueAction.add:
          await showTvSavedQueueAdd(context, sourceRooms: _playlist);
        case _QueueAction.toggleCurrent:
          final changed = await (saved ? store.remove(current) : store.add(current));
          if (!changed && mounted) AppNavigator.toast(i18n('room_switch_saved_edit_failed'));
        case _QueueAction.stop:
          _stopQueueRotation();
        case _QueueAction.start:
          await _startQueueRotation(rooms);
        case _QueueAction.schedule:
          await _roomAppointment(current);
        case final LiveRoom room:
          await _queueRoomAction(room, rooms);
        default:
          break;
      }
    } on Object {
      if (mounted) AppNavigator.toast(i18n('room_switch_saved_edit_failed'));
    }
  }

  Future<void> _closeRoom() {
    _roomAreaVisit.cancel();
    _replayScrub.cancel();
    final controller = _controller;
    controller?.removeListener(_syncAutoRoomSwitch);
    unawaited(_autoRoomStates?.cancel());
    _autoRoomStates = null;
    unawaited(_followSubscription?.cancel());
    _followSubscription = null;
    _followWatchedKey = null;
    _followed = false;
    _background?.dispose();
    _background = null;
    if (_controller case final current?) {
      unawaited(_detachTranslationRoom?.call(current));
    }
    controller?.dispose();
    _controller = null;
    _replayScrub.syncOwner();
    final archiveRetirement = controller?.archiveRetirement;
    final session = _session;
    _session = null;
    _sessionConfig = null;
    final pending = Future.wait<void>([
      if (archiveRetirement != null) archiveRetirement.catchError((Object _) {}),
      if (session != null) session.waitForResourceRelease(),
    ]).then<void>((_) {});
    _pendingRetirements.add(pending);
    unawaited(
      pending.catchError((Object _) {}).whenComplete(() {
        _pendingRetirements.remove(pending);
      }),
    );
    return pending;
  }

  @override
  void dispose() {
    if (_holdsBackChannel) {
      _holdsBackChannel = false;
      unawaited(RoomBackChannel.instance.release(this));
    }
    if (_archiveArgs case final args? when _controller != null) {
      final archive = _controller!.archive;
      final video = archive?.video;
      args.onProgress?.call(
        _controller!.archiveSelection?.recording.id ?? args.selection.recording.id,
        video is BilibiliArchivePart ? video.part.page : null,
        _controller!.archivePosition,
      );
    }
    _roomAreaVisit.dispose();
    _rotationLifecycle.dispose();
    unawaited(_mirrorSubscription?.cancel());
    _mirrorSubscription = null;
    unawaited(_queueRotationEdits?.cancel());
    unawaited(_followsSyncSub?.cancel());
    _followsSyncSub = null;
    _rotation.dispose();
    if (_remoteTarget case final target?) _remote?.unregister(target);
    _autoRoomSwitch?.dispose();
    liveRouteObserver.topPage.removeListener(_syncAutoRoomSwitch);
    liveRouteObserver.openPopups.removeListener(_syncAutoRoomSwitch);
    _hideControls?.cancel();
    _hideBanner?.cancel();
    _debounce?.cancel();
    unawaited(TvWallpaperVideo.releaseAfter(_closeRoom()));
    unawaited(
      Future.wait(_pendingRetirements.toList()).then<void>(
        (_) {
          _retired.complete();
        },
        onError: (Object error, StackTrace stack) {
          unawaited(_retired.future.catchError((Object _) {}));
          _retired.completeError(error, stack);
        },
      ),
    );
    _replayScrub.dispose();
    _keys.dispose();
    _firstControl.dispose();
    _replayPlayFocus.dispose();
    _controlsFocus.dispose();
    _captureFocus.dispose();
    _frameCapture.dispose();
    _superChatFocus.dispose();
    _chatFocus.dispose();
    super.dispose();
  }

  LiveRoom? get _room => _controller?.room ?? (_playlist.isEmpty ? null : _playlist[_index]);

  void _onReplayScrubInteract() {
    if (mounted && _controls) _touch();
  }

  void _onReplayScrubHold(bool holding) {
    if (!mounted) return;
    if (_scrubHolding != holding) {
      setState(() => _scrubHolding = holding);
    }
    if (holding) {
      _hideControls?.cancel();
    } else if (_controls) {
      _touch();
    }
  }

  Future<void> _toggleReplayPlayback() async {
    final controller = _controller;
    if (controller == null || !controller.isArchive) return;
    _replayScrub.cancel();
    await controller.togglePlayback();
    if (mounted && identical(controller, _controller) && _controls) _touch();
  }

  Future<void> _seekReplayBy(Duration delta) async {
    final controller = _controller;
    final archive = controller?.archive;
    if (controller == null || archive == null || archive.busy || archive.duration <= Duration.zero) return;
    _replayScrub.cancel();
    await controller.seekArchiveBy(delta);
    if (mounted && _controls) _touch();
  }

  Future<void> _pickReplayRate() async {
    final controller = _controller;
    final archive = controller?.archive;
    if (controller == null || archive == null || archive.busy) return;
    _hideControls?.cancel();
    final picked = await showTvArchiveRateChoice(context, current: archive.rate);
    if (!mounted || !identical(controller, _controller) || !identical(archive, controller.archive)) return;
    if (picked != null && picked != archive.rate) {
      final ok = await archive.setRate(picked);
      if (!ok && mounted) AppNavigator.toast(i18n('archive_rate_unavailable'));
    }
    if (mounted && _controls) _touch();
  }

  void _openEpisodes() {
    final controller = _controller;
    if (controller == null || !controller.isArchive) return;
    _replayScrub.cancel();
    _hideControls?.cancel();
    setState(() {
      _episodesOpen = true;
      _controls = false;
      _panel = false;
      _settings = false;
      _superChatPanel = false;
      _chatOpen = false;
    });
    _syncAutoRoomSwitch();
  }

  Future<void> _selectArchivePart(ArchiveVideo part) async {
    final controller = _controller;
    final archive = controller?.archive;
    if (controller == null || archive == null || archive.busy) return;
    _replayScrub.cancel();
    _hide();
    await archive.open(part.id);
    _replayScrub.syncOwner();
  }

  Future<void> _selectArchiveRecording(ArchiveRecording recording) async {
    final controller = _controller;
    final selection = controller?.archiveSelection;
    if (controller == null || selection == null) return;
    _replayScrub.cancel();
    _hide();
    await controller.playArchive(
      ArchiveSelection(recording: recording, room: selection.room, recordings: selection.recordings),
    );
    _replayScrub.syncOwner();
  }

  Future<void> _leaveArchive() async {
    final controller = _controller;
    if (controller == null || !controller.isArchive || !controller.canReturnToLive) return;
    _replayScrub.cancel();
    _hide();
    await controller.leaveArchive();
    _replayScrub.syncOwner();
  }

  Future<void> _openReplayPicker() async {
    if (_pickingReplay) return;
    final controller = _controller;
    final session = _session;
    if (controller == null || session == null) return;
    final sourceRoom = controller.isArchive ? controller.archiveSelection?.room : controller.room;
    if (!controller.isArchive && (sourceRoom == null || !supportsRoomArchives(sourceRoom))) return;
    _pickingReplay = true;
    final wasPlaying = session.state.status == PlaybackStatus.playing;
    final identity = controller.room.identityKey;
    _replayScrub.cancel();
    _hide();
    try {
      if (wasPlaying) await session.pause();
      if (!mounted || !identical(controller, _controller) || controller.isDisposed) return;
      final choice = await pickReplayArchive(context, sourceRoom);
      if (!mounted || !identical(controller, _controller) || controller.isDisposed) return;
      if (choice != null) {
        if (!controller.isArchive && controller.room.identityKey != identity) return;
        await controller.playArchive(choice);
        _replayScrub.syncOwner();
        if (mounted && identical(controller, _controller)) _keys.requestFocus();
        return;
      }
      if (wasPlaying &&
          session.state.status == PlaybackStatus.paused &&
          (controller.isArchive || controller.room.identityKey == identity)) {
        await session.resume();
      }
    } on Object {
      if (mounted) AppNavigator.toast(i18n('replay_open_failed'));
    } finally {
      _pickingReplay = false;
    }
  }

  void _showControls() {
    final isArchive = _controller?.isArchive ?? false;
    setState(() {
      _controls = true;
      _panel = false;
      _episodesOpen = false;
      _superChatPanel = false;
    });
    _touch();
    _syncAutoRoomSwitch();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controls) return;
      if (isArchive) {
        if (_replayPlayFocus.context != null && _replayPlayFocus.canRequestFocus) {
          _replayPlayFocus.requestFocus();
        } else {
          tvFocusFirst(_controlsFocus);
        }
        return;
      }
      if (!_blocked && _firstControl.context != null && _firstControl.canRequestFocus) {
        _firstControl.requestFocus();
      } else {
        tvFocusFirst(_controlsFocus);
      }
    });
  }

  /// Restarts the controls' timeout (a key or a choice in them).
  void _touch() {
    _hideControls?.cancel();
    final controller = _controller;
    if (_frameCapture.busy ||
        _scrubHolding ||
        (controller != null && controller.isArchive && controller.session.state.status == PlaybackStatus.paused)) {
      return;
    }
    _hideControls = Timer(controlsTimeout, () {
      if (mounted && _controls) _hide();
    });
  }

  void _hide() {
    _hideControls?.cancel();
    _replayScrub.cancel();
    setState(() {
      _controls = false;
      _panel = false;
      _episodesOpen = false;
      _settings = false;
      _settingsInitialFocus = null;
      _superChatPanel = false;
      _chatOpen = false;
    });
    _keys.requestFocus();
    _syncAutoRoomSwitch();
  }

  void _openPanel() {
    _hideControls?.cancel();
    setState(() {
      _panel = true;
      _episodesOpen = false;
      _settings = false;
      _superChatPanel = false;
      _chatOpen = false;
      _controls = false;
    });
    _syncAutoRoomSwitch();
  }

  void _openSettings({TvRoomSettingsTab tab = TvRoomSettingsTab.danmaku}) {
    _hideControls?.cancel();
    _replayScrub.cancel();
    setState(() {
      _settingsTab = tab;
      _settingsInitialFocus = null;
      _settings = true;
      _panel = false;
      _episodesOpen = false;
      _superChatPanel = false;
      _chatOpen = false;
      _controls = false;
    });
    _syncAutoRoomSwitch();
  }

  /// Queues a switch by [delta] rooms; presses within [switchWindow] add up.
  void switchBy(int delta) {
    if (_playlist.length < 2) {
      AppNavigator.toast(i18n('tv_no_other_room'));
      return;
    }
    _pendingDelta += delta;
    _autoRoomSwitch?.suspend(value: true);
    _debounce?.cancel();
    _debounce = Timer(switchWindow, () {
      final total = _pendingDelta;
      _pendingDelta = 0;
      if (total != 0 && mounted) switchTo((_index + total) % _playlist.length);
      _autoRoomSwitch?.suspend(value: false);
    });
  }

  /// Shows room [index] of the list.
  void switchTo(int index, {bool automatic = false}) {
    if (index < 0 || index >= _playlist.length) return;
    if (!automatic && _rotation.active) _stopQueueRotation();
    final wasPanel = _panel;
    setState(() {
      // #332: temporary software decode applies only to the current room visit.
      _temporarySoftwareDecode = false;
      _index = index;
      _open(_playlist[index], automatic: automatic);
      _panel = false;
      _episodesOpen = false;
      _superChatPanel = false;
      _banner = true;
    });
    _hideBanner?.cancel();
    _hideBanner = Timer(bannerTime, () {
      if (mounted) setState(() => _banner = false);
    });
    if (wasPanel || _controls) _keys.requestFocus();
  }

  bool get _blocked {
    final controller = _controller;
    if (controller == null) return true;
    return switch (controller.stage) {
      RoomStage.failed || RoomStage.offline || RoomStage.unplayable => true,
      RoomStage.loading => false,
      RoomStage.playing => controller.session.state.status == PlaybackStatus.error,
    };
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final controller = _controller;
    final isArchive = controller?.isArchive ?? false;
    final isBack =
        key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.browserBack;
    if (event is KeyUpEvent) {
      if (isArchive &&
          !_controls &&
          !_episodesOpen &&
          !_settings &&
          !_panel &&
          !_superChatPanel &&
          !_chatOpen &&
          (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) &&
          _replayScrub.preview?.input == ReplayScrubInput.remote) {
        unawaited(_replayScrub.commit());
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (_panel) {
      // The list walks by focus; Right or Back closes it (it is on the left).
      if (key == LogicalKeyboardKey.arrowRight || isBack) {
        _hide();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    // The settings, episodes, chat and super-chat drawers walk by focus and handle Back.
    if (_episodesOpen || _settings || _superChatPanel || _chatOpen) return KeyEventResult.ignored;
    if (isBack) {
      if (_replayScrub.preview != null) {
        _replayScrub.cancel();
        return KeyEventResult.handled;
      }
      if (_controls) {
        _hide();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (isArchive) {
      if (_controls) {
        _touch();
        // Progress bar and buttons own directional traversal and OK.
        return KeyEventResult.ignored;
      }
      if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) {
        _replayScrub.remoteStep(key == LogicalKeyboardKey.arrowRight ? 1 : -1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
        if (event is KeyRepeatEvent) return KeyEventResult.handled;
        _openEpisodes();
        return KeyEventResult.handled;
      }
      if (isTvConfirmKey(key)) {
        if (event is KeyRepeatEvent) return KeyEventResult.handled;
        if (!_blocked) unawaited(_toggleReplayPlayback());
        _showControls();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.contextMenu || key == LogicalKeyboardKey.info) {
        _openSettings();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    final up = key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.channelUp;
    final down = key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.channelDown;
    if (up || down) {
      switchBy(up ? -1 : 1);
      if (_controls) _touch();
      return KeyEventResult.handled;
    }
    if (_controls) {
      _touch();
      // Left, Right and OK belong to the buttons.
      return KeyEventResult.ignored;
    }
    if (isTvConfirmKey(key)) {
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      if (_controller != null) _showControls();
      return KeyEventResult.handled;
    }
    // A17.4 c3: Left opens the rooms on the left; Right, the menu key and
    // the info key open the play settings on the right.
    if (key == LogicalKeyboardKey.arrowLeft) {
      _openPanel();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.contextMenu ||
        key == LogicalKeyboardKey.info) {
      _openSettings();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<bool> _remoteKey(String key) async {
    if (!mounted) return false;
    final controller = _controller;
    final isArchive = controller?.isArchive ?? false;
    if (key == 'previous' || key == 'next') {
      if (isArchive) {
        _openEpisodes();
        return true;
      }
      if (_playlist.length < 2) return false;
      switchBy(key == 'previous' ? -1 : 1);
      return true;
    }
    if (key == 'back') return await AppNavigator.mouseBack();
    if (_panel || _episodesOpen || _settings || _controls || _superChatPanel || _chatOpen) {
      final appTarget = _remote?.applicationTarget;
      if (appTarget != null && appTarget.available()) {
        return await appTarget.execute(key, null);
      }
      if (_chatOpen) return false;
      final focus = FocusManager.instance.primaryFocus;
      if (key == 'ok') {
        final context = focus?.context;
        if (context == null) return false;
        Actions.maybeInvoke(context, const ActivateIntent());
        return true;
      }
      final direction = switch (key) {
        'up' => TraversalDirection.up,
        'down' => TraversalDirection.down,
        'left' => TraversalDirection.left,
        'right' => TraversalDirection.right,
        _ => null,
      };
      return direction != null && (focus?.focusInDirection(direction) ?? false);
    }
    if (isArchive) {
      switch (key) {
        case 'left':
          _replayScrub.remoteStep(-1);
        case 'right':
          _replayScrub.remoteStep(1);
        case 'up':
        case 'down':
          _openEpisodes();
        case 'ok':
          if (!_blocked) await _toggleReplayPlayback();
          _showControls();
        default:
          return false;
      }
      return true;
    }
    switch (key) {
      case 'up':
        switchBy(-1);
      case 'down':
        switchBy(1);
      case 'left':
        _openPanel();
      case 'right':
        _openSettings();
      case 'ok':
        if (_controller == null) return false;
        _showControls();
      default:
        return false;
    }
    return true;
  }

  void _showChatList() {
    if (_controller == null || _chatOpen) return;
    _hideControls?.cancel();
    setState(() {
      _chatOpen = true;
      _controls = false;
      _settings = false;
      _panel = false;
      _episodesOpen = false;
      _superChatPanel = false;
    });
    _syncAutoRoomSwitch();
  }

  void _closeChatList() {
    if (!_chatOpen) return;
    setState(() {
      _chatOpen = false;
      _settingsTab = TvRoomSettingsTab.tools;
      _settingsInitialFocus = _chatFocus;
      _settings = true;
    });
    _syncAutoRoomSwitch();
  }

  void _showSuperChats() {
    _hideControls?.cancel();
    setState(() {
      _superChatPanel = true;
      _controls = false;
      _settings = false;
      _panel = false;
      _episodesOpen = false;
      _chatOpen = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _superChatPanel) _superChatFocus.requestFocus();
    });
  }

  Future<void> _pickQuality() async {
    final controller = _controller;
    if (controller == null || controller.qualities.isEmpty) return;
    final roomKey = controller.room.identityKey;
    final qualities = controller.qualities;
    _hideControls?.cancel();
    final picked = await showTvChoice<int>(
      context,
      title: i18n('tv_quality'),
      current: controller.qualityIndex,
      options: [
        for (final (index, quality) in qualities.indexed) TvChoice(value: index, label: quality.quality),
        if (!controller.isArchive) TvChoice(value: -1, label: i18n('playback_reset_room_quality')),
      ],
    );
    if (!mounted || !identical(controller, _controller) || controller.room.identityKey != roomKey) return;
    if (picked == -1) {
      unawaited(controller.resetQualityPreference());
    } else if (picked != null && picked >= 0 && picked < qualities.length) {
      final at = controller.qualities.indexWhere((quality) => quality.selectionId == qualities[picked].selectionId);
      if (at >= 0) unawaited(controller.selectQuality(at));
    }
    if (mounted && _controls) _touch();
  }

  Future<void> _pickLine() async {
    final controller = _controller;
    if (controller == null) return;
    final state = controller.session.state;
    if (state.lineCount < 2) return;
    final roomKey = controller.room.identityKey;
    final plan = controller.session.plan;
    final lines = PlaybackLineChoices(
      controller.session,
      detailed: ref.read(storeProvider).settings.get(Settings.playbackLineDetails),
      telemetry: controller.telemetry,
    );
    _hideControls?.cancel();
    final picked = await showTvChoice<int>(
      context,
      title: i18n('tv_line'),
      current: state.lineIndex,
      options: [
        for (var index = 0; index < state.lineCount; index++)
          TvChoice(value: index, label: lines.name(index), description: lines.detailed ? lines.origins[index] : null),
        if (!controller.isArchive) TvChoice(value: -1, label: i18n('playback_reset_room_line')),
      ],
    );
    if (!mounted || !identical(controller, _controller) || controller.room.identityKey != roomKey) return;
    if (picked == -1) {
      unawaited(controller.resetLinePreference());
    } else if (picked != null && identical(controller.session.plan, plan)) {
      unawaited(controller.selectLine(picked));
    }
    if (mounted && _controls) _touch();
  }

  Future<void> _captureFrame() async {
    final controller = _controller;
    if (controller == null) return;
    final session = controller.session;
    final roomKey = controller.room.identityKey;
    final broadcast = controller.room.broadcastId;
    final index = _index;
    final input = session.inputGeneration;
    bool current() =>
        mounted &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        identical(controller, _controller) &&
        !controller.isDisposed &&
        identical(session, _session) &&
        index == _index &&
        controller.room.identityKey == roomKey &&
        controller.room.broadcastId == broadcast &&
        !controller.switching &&
        !controller.switchingLine &&
        controller.stage == RoomStage.playing &&
        session.inputGeneration == input;
    _hideControls?.cancel();
    final result = await _frameCapture.run(session: session, save: ref.read(videoFrameSaverProvider), current: current);
    if (!mounted) return;
    if (current()) {
      showTvVideoFrameExportResult(result);
      if (_controls || _settings) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (current() && (_controls || _settings)) {
            restoreTvVideoFrameFocus(_captureFocus, _keys);
          }
        });
      }
    }
    if (_controls) _touch();
  }

  Future<void> _pickGain() async {
    final room = _room;
    if (room == null) return;
    final settings = ref.read(storeProvider).settings;
    _hideControls?.cancel();
    final initialOverride = RoomGain.overrideOf(settings, room);
    final fallbackDb = settings.get(Settings.volumeBoostDb);
    await showTvDialog<void>(
      context,
      builder: (dialogContext) {
        var currentOverride = initialOverride;
        var currentDb = (initialOverride ?? fallbackDb).clamp(-12, 12);
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final label = currentOverride == null
                ? '${i18n('room_gain_default')} (${currentDb > 0 ? '+' : ''}$currentDb dB)'
                : '${currentDb > 0 ? '+' : ''}$currentDb dB';
            return TvDialog(
              key: const ValueKey('tv-room-gain-dialog'),
              title: i18n('room_gain'),
              subtitle: label,
              size: TvDialogSize.sm,
              actions: [
                TvButton(
                  key: const ValueKey('tv-room-gain-reset'),
                  label: i18n('room_gain_default'),
                  onTap: () {
                    setDialogState(() {
                      currentOverride = null;
                      currentDb = fallbackDb.clamp(-12, 12);
                    });
                    unawaited(RoomGain.save(settings, room, null));
                  },
                ),
                TvButton(
                  key: const ValueKey('tv-room-gain-close'),
                  label: i18n('close'),
                  onTap: () => Navigator.pop(dialogContext),
                ),
              ],
              child: Padding(
                padding: EdgeInsets.only(top: TvScale.of(context).px(12)),
                child: TvSliderRow(
                  key: const ValueKey('tv-room-gain-slider'),
                  id: 'room-gain',
                  title: i18n('room_gain'),
                  value: currentDb.toDouble(),
                  min: -12,
                  max: 12,
                  step: 1,
                  autofocus: true,
                  label: '${currentDb > 0 ? '+' : ''}$currentDb dB',
                  onChanged: (value) {
                    final db = value.round().clamp(-12, 12);
                    setDialogState(() {
                      currentOverride = db;
                      currentDb = db;
                    });
                    unawaited(RoomGain.save(settings, room, db));
                  },
                ),
              ),
            );
          },
        );
      },
    );
    if (mounted && _controls) _touch();
  }

  Future<bool> _remoteFollow() async {
    final room = _followTarget(_controller);
    if (!mounted || room == null) return false;
    final store = ref.read(storeProvider);
    final followed = await store.follows.contains(room);
    if (!mounted || _followTarget(_controller)?.hasSameIdentity(room) != true) return false;
    if (followed) {
      final name = room.displayNick(platformName(room.platform));
      try {
        final removed = await store.follows.remove(room);
        if (removed && mounted && _followTarget(_controller)?.hasSameIdentity(room) == true) {
          setState(() => _followed = false);
          AppNavigator.toast(i18n('room_unfollowed', args: {'name': name}));
        }
        return removed;
      } on Object {
        AppNavigator.toast(i18n('favorite_changes_save_failed'));
        return false;
      }
    }
    final added = await followRoom(store, room);
    if (added && mounted && _followTarget(_controller)?.hasSameIdentity(room) == true) {
      setState(() => _followed = true);
    }
    return added;
  }

  Future<void> _toggleFollow({required bool followed}) async {
    final room = _followTarget(_controller);
    if (room == null) return;
    final store = ref.read(storeProvider);
    _hideControls?.cancel();
    if (followed) {
      await tvUnfollowRoom(context, store: store, room: room);
    } else {
      await followRoom(store, room);
    }
    if (mounted && _controls) _touch();
  }

  Future<void> _switchToEmbeddedPlayback() async {
    final room = _room;
    if (!mounted || room == null) return;
    await ref.read(storeProvider).settings.set(Settings.standaloneMpvWindow, false);
    if (!mounted) return;
    final current = _room;
    if (current != null && current.hasSameIdentity(room)) {
      setState(() => _open(current));
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    // Back closes scrub preview, panels, or controls first, then leaves (the
    // room shown is already in `TvRoomArgs.shown` for the page below).
    return PopScope<Object?>(
      canPop: !_panel && !_episodesOpen && !_settings && !_controls && !_superChatPanel && !_chatOpen && !_scrubHolding,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (_replayScrub.preview != null) {
            _replayScrub.cancel();
          } else if (_chatOpen) {
            _closeChatList();
          } else {
            _hide();
          }
        }
      },
      child: ValueListenableBuilder<bool>(
        valueListenable: AndroidSurfaceViewOverlay.active,
        builder: (context, underlayActive, child) =>
            Scaffold(backgroundColor: underlayActive ? OnVideoColors.clear : OnVideoColors.ground, body: child),
        child: Focus(
          focusNode: _keys,
          autofocus: true,
          onKeyEvent: _onKey,
          child: controller == null
              ? TvBackground(
                  child: TvStatusView(
                    icon: AppIcons.playbackError,
                    title: _problem ?? i18n('get_room_info_failed_retry'),
                    subtitle: i18n('tv_room_switch_hint'),
                  ),
                )
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    GestureDetector(
                      key: const ValueKey('tv-room-touch-surface'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (_panel || _episodesOpen || _settings || _superChatPanel || _chatOpen) return;
                        if (_controls) {
                          _hide();
                        } else {
                          _showControls();
                        }
                      },
                      child: _Picture(
                        key: ObjectKey(controller),
                        controller: controller,
                        onSwitchEmbedded: () => unawaited(_switchToEmbeddedPlayback()),
                        clearance: EdgeInsets.only(
                          top: TvScale.of(context).px(_banner ? 110 : 12),
                          bottom: TvScale.of(context).px(_controls ? 240 : 52),
                        ),
                      ),
                    ),
                    RoomCaptionLayer(layoutKey: 'tv', isTelevision: true, controlsVisible: _controls),
                    ListenableBuilder(
                      listenable: controller,
                      builder: (context, _) => StreamBuilder<PlaybackState>(
                        stream: controller.session.states,
                        initialData: controller.session.state,
                        builder: (context, snapshot) =>
                            TvRoomStatus(controller: controller, playback: snapshot.data ?? controller.session.state),
                      ),
                    ),
                    if (!_panel && !_episodesOpen && !_settings && !_superChatPanel && !_chatOpen)
                      PlaybackHud(
                        telemetry: controller.telemetry,
                        controls: _controls,
                        fullscreen: true,
                        clearance: EdgeInsets.fromLTRB(
                          TvScale.of(context).px(TvOverscan.horizontal),
                          TvScale.of(context).px(_banner ? 110 : TvOverscan.vertical),
                          TvScale.of(context).px(TvOverscan.horizontal),
                          TvScale.of(context).px(_controls ? 170 : TvOverscan.vertical),
                        ),
                      ),
                    if (_banner &&
                        !_controls &&
                        !_panel &&
                        !_episodesOpen &&
                        !_settings &&
                        !_superChatPanel &&
                        !_chatOpen)
                      Positioned(
                        left: 0,
                        top: 0,
                        child: ListenableBuilder(
                          listenable: controller,
                          builder: (context, _) =>
                              TvChannelBanner(room: controller.room, index: _index, count: _playlist.length),
                        ),
                      ),
                    if (!_controls && !_episodesOpen && !_settings && !_panel && !_superChatPanel && !_chatOpen)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: ListenableBuilder(
                          listenable: controller,
                          builder: (context, _) =>
                              controller.isArchive ? TvReplaySeekOverlay(scrub: _replayScrub) : const SizedBox.shrink(),
                        ),
                      ),
                    if (_controls)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: ListenableBuilder(
                          listenable: controller,
                          builder: (context, _) {
                            final danmakuOn =
                                watchSetting(ref, Settings.enableDanmakuDisplay) &&
                                !watchSetting(ref, Settings.hideDanmaku);
                            if (controller.isArchive) {
                              return TvReplayControls(
                                controller: controller,
                                scrub: _replayScrub,
                                danmakuOn: danmakuOn,
                                onTogglePlay: () => unawaited(_toggleReplayPlayback()),
                                onRewind: () => unawaited(_seekReplayBy(const Duration(seconds: -10))),
                                onForward: () => unawaited(_seekReplayBy(const Duration(seconds: 10))),
                                onSeekStep: _replayScrub.remoteStep,
                                onSeekCommit: () => unawaited(_replayScrub.commit()),
                                onRate: () => unawaited(_pickReplayRate()),
                                onQuality: () => unawaited(_pickQuality()),
                                onEpisodes: _openEpisodes,
                                onDanmaku: () {
                                  _touch();
                                  unawaited(setTvDanmakuVisible(ref.read(storeProvider).settings, visible: !danmakuOn));
                                },
                                onPickReplay: () => unawaited(_openReplayPicker()),
                                onLeaveArchive: controller.canReturnToLive ? () => unawaited(_leaveArchive()) : null,
                                onSettings: () => _openSettings(tab: TvRoomSettingsTab.tools),
                                onInteract: _touch,
                                controlsFocus: _controlsFocus,
                                firstButton: _replayPlayFocus,
                              );
                            }
                            return StreamBuilder<bool>(
                              stream: ref.read(storeProvider).follows.watchContains(controller.room),
                              initialData: _followed,
                              builder: (context, followed) {
                                final isFollowed = followed.data ?? _followed;
                                return TvRoomControls(
                                  controller: controller,
                                  followed: isFollowed,
                                  danmakuOn: danmakuOn,
                                  blocked: _blocked,
                                  onRefresh: () {
                                    _hide();
                                    unawaited(
                                      controller.stage == RoomStage.offline ? controller.load() : controller.retry(),
                                    );
                                  },
                                  onQuality: () => unawaited(_pickQuality()),
                                  onLine: () => unawaited(_pickLine()),
                                  onDanmaku: () {
                                    _touch();
                                    unawaited(
                                      setTvDanmakuVisible(ref.read(storeProvider).settings, visible: !danmakuOn),
                                    );
                                  },
                                  onFollow: () => unawaited(_toggleFollow(followed: isFollowed)),
                                  onReplay: supportsRoomArchives(controller.room)
                                      ? () => unawaited(_openReplayPicker())
                                      : null,
                                  onList: _openPanel,
                                  onSettings: () => _openSettings(tab: TvRoomSettingsTab.tools),
                                  firstButton: _firstControl,
                                  controlsFocus: _controlsFocus,
                                );
                              },
                            );
                          },
                        ),
                      ),
                    if (_panel)
                      Positioned(
                        top: 0,
                        left: 0,
                        bottom: 0,
                        child: TvRoomList(rooms: _playlist, current: _index, onPick: switchTo),
                      ),
                    if (_episodesOpen)
                      Positioned(
                        top: 0,
                        right: 0,
                        bottom: 0,
                        child: ListenableBuilder(
                          listenable: controller,
                          builder: (context, _) => controller.isArchive
                              ? TvReplayEpisodesPanel(
                                  controller: controller,
                                  onSelectPart: (part) => unawaited(_selectArchivePart(part)),
                                  onSelectRecording: (item) => unawaited(_selectArchiveRecording(item)),
                                  onPickReplay: () => unawaited(_openReplayPicker()),
                                  onLeaveArchive: controller.canReturnToLive ? () => unawaited(_leaveArchive()) : null,
                                  onClose: _hide,
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                    if (_chatOpen)
                      Positioned(
                        top: 0,
                        right: 0,
                        bottom: 0,
                        child: TvChatPanel(controller: controller, onClose: _closeChatList),
                      ),
                    if (_superChatPanel)
                      Positioned(
                        top: 0,
                        right: 0,
                        bottom: 0,
                        child: TvSuperChatPanel(controller: controller, focusNode: _superChatFocus, onClose: _hide),
                      ),
                    if (_settings)
                      Positioned(
                        top: 0,
                        right: 0,
                        bottom: 0,
                        child: ListenableBuilder(
                          listenable: controller,
                          builder: (context, _) {
                            final isArchive = controller.isArchive;
                            return TvRoomSettingsPanel(
                              key: ValueKey('tv-room-settings-host-${_settingsTab.name}'),
                              controller: controller,
                              initialTab: _settingsTab,
                              initialFocus: _settingsInitialFocus,
                              followed: _followed,
                              onFollow: _followTarget(controller) != null
                                  ? () => unawaited(_toggleFollow(followed: _followed))
                                  : null,
                              onReplay: (isArchive || supportsRoomArchives(controller.room))
                                  ? () => unawaited(_openReplayPicker())
                                  : null,
                              onLeaveArchive: isArchive && controller.canReturnToLive
                                  ? () => unawaited(_leaveArchive())
                                  : null,
                              onClose: _hide,
                              onChatList: !isArchive && watchSetting(ref, Settings.danmakuListEnabled)
                                  ? _showChatList
                                  : null,
                              chatFocus: _chatFocus,
                              onSuperChat:
                                  !isArchive &&
                                      watchSetting(ref, Settings.showFullscreenSuperChat) &&
                                      controller.superChats.isNotEmpty
                                  ? _showSuperChats
                                  : null,
                              onLiveTranslation: !isArchive
                                  ? () {
                                      _hide();
                                      unawaited(showTvTranslationMenuDialog(context));
                                    }
                                  : null,
                              onRefresh: () {
                                _hide();
                                unawaited(controller.load());
                              },
                              softwareDecodeActive: _temporarySoftwareDecode,
                              onToggleSoftwareDecode: toggleTemporarySoftwareDecode,
                              onGain: () => unawaited(_pickGain()),
                              captureAction: _frameCapture,
                              captureFocus: _captureFocus,
                              onCaptureFrame: () => unawaited(_captureFrame()),
                              onRoomQueue: !isArchive ? () => unawaited(_showSavedQueue()) : null,
                              onRoomArea: !isArchive && RoomAreaVisit.canOpen(controller.room)
                                  ? () => unawaited(_showRoomArea())
                                  : null,
                              onSleepTimer: () => unawaited(_showSleepTimer()),
                              onLiveRewind: !isArchive && ref.read(storeProvider).settings.get(Settings.livePlayRewind)
                                  ? () => unawaited(_showLiveRewind())
                                  : null,
                            );
                          },
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// The picture and the flying danmaku.
class _Picture extends ConsumerWidget {
  const new({required this.controller, required this.clearance, required this.onSwitchEmbedded, super.key});

  final LiveRoomController controller;
  final EdgeInsets clearance;
  final VoidCallback onSwitchEmbedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fit = videoFits[watchSetting(ref, Settings.videoFitIndex).clamp(0, videoFits.length - 1)];
    final showDanmaku = watchSetting(ref, Settings.enableDanmakuDisplay) && !watchSetting(ref, Settings.hideDanmaku);
    return Stack(
      fit: StackFit.expand,
      children: [
        LiveVideoView(
          session: controller.session,
          fit: fit,
          mirrored: watchSetting(ref, Settings.videoMirror),
          standalonePlaceholder: (context) => _StandaloneMpvPlaceholder(onSwitchEmbedded: onSwitchEmbedded),
        ),
        EmoteTableBuilder(
          platform: controller.room.platform,
          builder: (context, emotes) => StreamBuilder<PlaybackState>(
            stream: controller.session.states,
            initialData: controller.session.state,
            builder: (context, state) => StyledDanmakuOverlay(
              messages: controller.flying,
              emotes: emotes.withUnicodeFallback,
              markedUserColor: watchMarkedVideoUsers(ref, controller.room.platform, Theme.of(context).colorScheme),
              retractions: controller.retractions,
              look: danmakuLookOf(ref),
              visible: showDanmaku,
              giftClearance: clearance,
              running: danmakuRunning(
                (state.data ?? controller.session.state).status,
                watchSetting(ref, Settings.danmakuPausedBehavior),
              ),
              maxVisible: watchSetting(ref, Settings.danmakuMaxVisibleCount),
            ),
          ),
        ),
      ],
    );
  }
}

/// In-room placeholder with a one-tap switch back to embedded rendering.
class _StandaloneMpvPlaceholder extends StatelessWidget {
  const new({required this.onSwitchEmbedded});

  final VoidCallback onSwitchEmbedded;

  @override
  Widget build(BuildContext context) {
    final scale = TvScale.of(context);
    return Center(
      child: Padding(
        padding: EdgeInsets.all(scale.px(24)),
        child: DecoratedBox(
          key: const ValueKey('standalone-mpv-placeholder'),
          decoration: BoxDecoration(color: OnVideoColors.panel, borderRadius: BorderRadius.circular(scale.px(14))),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: scale.px(24), vertical: scale.px(20)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  i18nOr(
                    'standalone_mpv_active_title',
                    i18nChinese ? '已在独立 mpv 窗口中播放' : 'Playing in standalone mpv window',
                  ),
                  textAlign: TextAlign.center,
                  style: scale.font(TvTextSize.heading, color: OnVideoColors.foreground),
                ),
                SizedBox(height: scale.px(8)),
                Text(
                  i18nOr(
                    'standalone_mpv_active_hint',
                    i18nChinese
                        ? '视频画面由独立 mpv 窗口渲染；应用内控制与弹幕列表仍可正常使用。'
                        : 'Video is rendered in the standalone mpv window. In-app controls and chat remain available.',
                  ),
                  textAlign: TextAlign.center,
                  style: scale.font(TvTextSize.small, color: OnVideoColors.secondary),
                ),
                SizedBox(height: scale.px(16)),
                TvButton(
                  key: const ValueKey('standalone-mpv-switch-embedded'),
                  small: true,
                  label: i18nOr('standalone_mpv_switch_embedded', i18nChinese ? '切回内嵌播放' : 'Switch back to embedded'),
                  onTap: onSwitchEmbedded,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
