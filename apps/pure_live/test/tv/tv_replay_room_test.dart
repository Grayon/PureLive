import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:live_core/live_core.dart';
import 'package:live_danmaku/live_danmaku.dart';
import 'package:live_player/live_player.dart';
import 'package:live_store/live_store.dart';
import 'package:live_ui/live_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pure_live/app/services.dart';
import 'package:pure_live/app/vod.dart';
import 'package:pure_live/features/live_play/live_play_page.dart';
import 'package:pure_live/features/live_play/logic/room_controller.dart';
import 'package:pure_live/routes/app_navigator.dart';
import 'package:pure_live/routes/route_args.dart';
import 'package:pure_live/routes/route_path.dart';
import 'package:pure_live/shared/rooms/archive/archive_player_page.dart';
import 'package:pure_live/shared/rooms/archive/archive_recording.dart';
import 'package:pure_live/tv/room/tv_live_play_page.dart';
import 'package:pure_live/tv/tv_theme.dart';
import 'package:pure_live/tv/widgets/tv_button.dart';
import 'package:pure_live/tv/widgets/tv_dialogs.dart';

import '../features/live_play/live_play_support.dart';
import '../features/replay/replay_test_support.dart' as replay;
import '../support.dart';

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(pumpEventQueue);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

Key? _focusedButtonKey() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TvButton>()?.key;

Key? _focusedOptionKey() =>
    FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TvOptionRow>()?.key;

Future<({AppServices services, FakeEngine engine, LiveRoom room})> _pumpTvRoom(
  WidgetTester tester, {
  String platform = SiteIds.bilibili,
  LiveStatus status = LiveStatus.live,
  ArchiveSelection? Function()? nextCatalogChoice,
}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view
    ..physicalSize = const Size(1280, 720)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final services = (await tester.runAsync(testServices))!;
  final strings = (await tester.runAsync(loadStrings))!;
  await tester.runAsync(() => services.store.settings.set(Settings.uiMode, 'tv'));
  final room = liveRoom(platform: platform, status: status);
  final site = FakeSite(room)..siteId = platform;
  if (status != LiveStatus.live) site.qualities = const [];
  final chat = FakeDanmaku();
  final engine = FakeEngine();
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => TvTheme(
          palette: TvPalette.of(const LiveTheme().dark.colorScheme),
          child: TvLivePlayPage(
            route: RouteArgs(RoutePath.kLivePlay, arguments: LiveRoomArgs(room: room)),
          ),
        ),
      ),
      GoRoute(
        path: RoutePath.kReplayArchives,
        builder: (context, _) => Scaffold(
          body: Center(
            child: TextButton(
              key: const ValueKey('mock-replay-picker-confirm'),
              onPressed: () => context.pop(nextCatalogChoice?.call()),
              child: const Text('Mock TV Replay Picker'),
            ),
          ),
        ),
      ),
    ],
  );
  AppNavigator.router = router;
  final previousToast = AppNavigator.toast;
  AppNavigator.toast = (_) {};
  addTearDown(() async {
    AppNavigator.toast = previousToast;
    AppNavigator.router = null;
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
    await tester.pump(const Duration(seconds: 6));
    router.dispose();
    await tester.runAsync(services.close);
  });

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appServicesProvider.overrideWithValue(services),
        bilibiliReplayProvider.overrideWithValue(replay.FakeBiliReplay()),
        sitesProvider.overrideWithValue(SiteRegistry({platform: () => site})),
        danmakuProvider.overrideWithValue(DanmakuRegistry({platform: () => chat})),
        playbackSessionFactoryProvider.overrideWithValue(({config}) => fakeSession(engine)),
      ],
      child: LiveUiScope(
        config: LiveUiConfig(strings: strings.ui),
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          theme: const LiveTheme().dark,
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(navigationMode: NavigationMode.directional),
            child: child!,
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  await _settle(tester);
  return (services: services, engine: engine, room: room);
}

void main() {
  setUpAll(loadStrings);

  testWidgets('ArchivePlayerPage routes to TvLivePlayPage on TV with onRetire and onProgress parity', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view
      ..physicalSize = const Size(1280, 720)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final services = (await tester.runAsync(testServices))!;
    final strings = (await tester.runAsync(loadStrings))!;
    await tester.runAsync(() => services.store.settings.set(Settings.uiMode, 'tv'));
    final engine = FakeEngine();
    Future<void>? retiredFuture;
    (String, int?, Duration)? reportedProgress;

    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: TextButton(
              key: const ValueKey('open-tv-archive'),
              onPressed: () => context.push('/archive'),
              child: const Text('Open TV Archive'),
            ),
          ),
        ),
        GoRoute(
          path: '/archive',
          builder: (_, _) => ArchivePlayerPage(
            videoId: replay.archive.bvid,
            bilibiliVideo: replay.archive,
            onRetire: (future) => retiredFuture = future,
            onProgress: (id, part, position) => reportedProgress = (id, part, position),
          ),
        ),
      ],
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester);
      await tester.pump(const Duration(seconds: 6));
      router.dispose();
      await tester.runAsync(services.close);
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appServicesProvider.overrideWithValue(services),
          bilibiliReplayProvider.overrideWithValue(replay.FakeBiliReplay()),
          sitesProvider.overrideWithValue(SiteRegistry({SiteIds.bilibili: () => FakeSite(liveRoom())})),
          danmakuProvider.overrideWithValue(DanmakuRegistry({SiteIds.bilibili: FakeDanmaku.new})),
          playbackSessionFactoryProvider.overrideWithValue(({config}) => fakeSession(engine)),
        ],
        child: LiveUiScope(
          config: LiveUiConfig(strings: strings.ui),
          child: MaterialApp.router(
            theme: const LiveTheme().dark,
            routerConfig: router,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(navigationMode: NavigationMode.directional),
              child: child!,
            ),
          ),
        ),
      ),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('open-tv-archive')));
    await _settle(tester);
    await _settle(tester);

    expect(find.byType(TvLivePlayPage), findsOneWidget);
    expect(find.byType(LivePlayPage), findsNothing);
    expect(engine.opens, hasLength(1));
    expect(engine.opens.single.onDemand, isTrue);
    expect(retiredFuture, isNotNull);

    final state = tester.state<TvLivePlayPageState>(find.byType(TvLivePlayPage));
    await state.controller!.archive!.seek(const Duration(seconds: 95));
    engine.emit(const EnginePosition(Duration(seconds: 95)));
    await _settle(tester);

    // Verify transparent Scaffold while native Android SurfaceView underlay is active.
    AndroidSurfaceViewOverlay.acquire();
    addTearDown(AndroidSurfaceViewOverlay.release);
    await tester.pump();
    final scaffold = tester.widget<Scaffold>(
      find.descendant(of: find.byType(TvLivePlayPage), matching: find.byType(Scaffold)),
    );
    expect(scaffold.backgroundColor, OnVideoColors.clear);

    router.pop();
    await _settle(tester);
    await tester.runAsync(() => retiredFuture!);
    expect(reportedProgress, isNotNull);
    expect(reportedProgress!.$1, replay.archive.bvid);
    expect(reportedProgress!.$2, 1);
    expect(reportedProgress!.$3, const Duration(seconds: 95));
    expect(tester.takeException(), isNull);
  });

  testWidgets('ArchivePlayerPage keeps LivePlayPage on non-TV mode', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view
      ..physicalSize = const Size(393, 852)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final services = (await tester.runAsync(testServices))!;
    final strings = (await tester.runAsync(loadStrings))!;
    await tester.runAsync(() => services.store.settings.set(Settings.uiMode, 'phone'));
    final engine = FakeEngine();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester);
      await tester.pump(const Duration(seconds: 6));
      await tester.runAsync(services.close);
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appServicesProvider.overrideWithValue(services),
          bilibiliReplayProvider.overrideWithValue(replay.FakeBiliReplay()),
          sitesProvider.overrideWithValue(SiteRegistry({SiteIds.bilibili: () => FakeSite(liveRoom())})),
          danmakuProvider.overrideWithValue(DanmakuRegistry({SiteIds.bilibili: FakeDanmaku.new})),
          playbackSessionFactoryProvider.overrideWithValue(({config}) => fakeSession(engine)),
        ],
        child: LiveUiScope(
          config: LiveUiConfig(strings: strings.ui),
          child: MaterialApp(
            theme: const LiveTheme().dark,
            home: const ArchivePlayerPage(videoId: 'BV1234567890', bilibiliVideo: replay.archive),
          ),
        ),
      ),
    );
    await _settle(tester);
    expect(find.byType(LivePlayPage), findsOneWidget);
    expect(find.byType(TvLivePlayPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline supported TV room exposes replay entry in controls and tools tab', (tester) async {
    await _pumpTvRoom(tester, status: LiveStatus.offline);
    final state = tester.state<TvLivePlayPageState>(find.byType(TvLivePlayPage));
    expect(state.controller?.stage, RoomStage.offline);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _settle(tester);
    expect(find.byKey(const ValueKey('tv-room-controls')), findsOneWidget);
    expect(find.byKey(const ValueKey('tv-room-refresh')), findsOneWidget);
    expect(find.byKey(const ValueKey('tv-room-follow')), findsOneWidget);
    expect(find.byKey(const ValueKey('tv-room-replay')), findsOneWidget);
    expect(tester.widget<TvButton>(find.byKey(const ValueKey('tv-room-replay'))).onTap, isNotNull);

    for (var step = 0; step < 8 && _focusedButtonKey() != const ValueKey('tv-room-replay'); step++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    expect(_focusedButtonKey(), const ValueKey('tv-room-replay'));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await _settle(tester);
    for (var i = 0; i < 4 && FocusManager.instance.primaryFocus?.debugLabel != 'tab tools'; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tab tools');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _settle(tester);
    expect(find.byKey(const ValueKey('tv-room-tools-replay')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unsupported TV room platform omits replay entry in controls and tools tab', (tester) async {
    await _pumpTvRoom(tester, platform: SiteIds.douyin);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _settle(tester);
    expect(find.byKey(const ValueKey('tv-room-controls')), findsOneWidget);
    expect(find.byKey(const ValueKey('tv-room-replay')), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await _settle(tester);
    for (var i = 0; i < 4 && FocusManager.instance.primaryFocus?.debugLabel != 'tab tools'; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _settle(tester);
    expect(find.byKey(const ValueKey('tv-room-tools-replay')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('in-room TV replay switches on the same session, supports D-pad playback controls, and returns to live', (
    tester,
  ) async {
    ArchiveSelection? nextChoice;
    final env = await _pumpTvRoom(tester, nextCatalogChoice: () => nextChoice);
    final state = tester.state<TvLivePlayPageState>(find.byType(TvLivePlayPage));
    final controller = state.controller!;
    final session = controller.session;
    expect(session.state.status, PlaybackStatus.playing);
    expect(env.engine.opens, hasLength(1));
    expect(env.engine.opens.single.onDemand, isFalse);

    // 1. Cancel replay picker pauses live while browsing and resumes without reopening media.
    nextChoice = null;
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('tv-room-replay')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('mock-replay-picker-confirm')), findsOneWidget);
    expect(session.state.status, PlaybackStatus.paused);
    await tester.tap(find.byKey(const ValueKey('mock-replay-picker-confirm')));
    await _settle(tester);
    expect(session.state.status, PlaybackStatus.playing);
    expect(env.engine.opens, hasLength(1));

    // 2. Picking a replay switches in place on the same PlaybackSession inside TvLivePlayPage.
    nextChoice = ArchiveSelection(
      recording: const ArchiveRecording(
        replay.archive,
        title: '公开直播回放',
        cover: '',
        date: null,
        duration: Duration(hours: 5),
      ),
      room: env.room,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('tv-room-replay')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('mock-replay-picker-confirm')));
    await _settle(tester);
    await _settle(tester);

    expect(find.byType(TvLivePlayPage), findsOneWidget);
    expect(find.byType(LivePlayPage), findsNothing);
    expect(controller.isArchive, isTrue);
    expect(controller.session, same(session));
    expect(env.engine.opens, hasLength(2));
    expect(env.engine.opens.last.onDemand, isTrue);

    // 3. Left/Right hold previews scrub without intermediate seeks and commits once on release.
    await controller.archive!.seek(const Duration(seconds: 60));
    await _settle(tester);
    final seeksBefore = env.engine.seeks.length;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(find.byKey(const ValueKey('tv-replay-seek-overlay')), findsOneWidget);
    expect(find.byKey(const ValueKey('room-replay-seek-preview')), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    expect(env.engine.seeks.length, seeksBefore);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await _settle(tester);
    expect(env.engine.seeks.length, seeksBefore + 1);
    expect(env.engine.seeks.last, greaterThanOrEqualTo(const Duration(seconds: 100)));
    expect(find.byKey(const ValueKey('tv-replay-seek-overlay')), findsNothing);

    // 4. OK pauses and opens TvReplayControls focused on Play/Pause; second OK resumes.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _settle(tester);
    expect(session.state.status, PlaybackStatus.paused);
    expect(find.byKey(const ValueKey('tv-replay-controls')), findsOneWidget);
    expect(_focusedButtonKey(), const ValueKey('tv-replay-play'));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _settle(tester);
    expect(session.state.status, PlaybackStatus.playing);

    // 5. Speed picker dialog changes playback rate via showTvChoice.
    await tester.ensureVisible(find.byKey(const ValueKey('tv-replay-rate')));
    await tester.tap(find.byKey(const ValueKey('tv-replay-rate')));
    await _settle(tester);
    expect(find.byType(TvDialog), findsOneWidget);
    final rateOption = find.text('1.5×');
    await tester.ensureVisible(rateOption);
    await tester.tap(rateOption);
    await _settle(tester);
    expect(env.engine.rates.last, 1.5);

    // 6. Up opens episodes drawer and switches to part 2 on the same session.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await _settle(tester);
    expect(find.byKey(const ValueKey('tv-replay-episodes-panel')), findsOneWidget);
    expect(_focusedOptionKey(), const ValueKey('tv-replay-part-BV1234567890:100'));
    await tester.tap(find.byKey(const ValueKey('tv-replay-part-BV1234567890:200')));
    await _settle(tester);
    await _settle(tester);
    expect(controller.archive!.video!.id, 'BV1234567890:200');
    expect(controller.session, same(session));
    expect(find.byKey(const ValueKey('tv-replay-episodes-panel')), findsNothing);

    // 7. Settings drawer hides live-only Record tab during archive mode and exposes Return to Live.
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await _settle(tester);
    expect(find.byKey(const ValueKey('tv-room-settings')), findsOneWidget);
    expect(find.byKey(const ValueKey('tv-room-settings-record')), findsNothing);
    for (var i = 0; i < 4 && FocusManager.instance.primaryFocus?.debugLabel != 'tab tools'; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tab tools');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _settle(tester);
    expect(find.byKey(const ValueKey('tv-room-tools-return-live')), findsOneWidget);
    expect(find.byKey(const ValueKey('tv-room-tools-replay')), findsOneWidget);

    // 8. Returning to live restores rate=1 and live stream on the original session inside TvLivePlayPage.
    await tester.tap(find.byKey(const ValueKey('tv-room-tools-return-live')));
    await _settle(tester);
    await _settle(tester);
    expect(find.byType(TvLivePlayPage), findsOneWidget);
    expect(controller.isArchive, isFalse);
    expect(controller.session, same(session));
    expect(env.engine.rates.last, 1);
    expect(env.engine.opens.last.onDemand, isFalse);
    expect(tester.takeException(), isNull);
  });
}
