import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_core/live_core.dart';
import 'package:live_danmaku/live_danmaku.dart';
import 'package:live_ui/live_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pure_live/app/services.dart';
import 'package:pure_live/features/live_play/logic/room_controller.dart';
import 'package:pure_live/features/remote_receiver/playback_remote_page.dart';
import 'package:pure_live/routes/route_args.dart';
import 'package:pure_live/routes/route_path.dart';
import 'package:pure_live/shared/remote/playback_remote.dart';
import 'package:pure_live/shared/remote/remote_client.dart';
import 'package:pure_live/shared/remote/remote_web.dart';
import 'package:pure_live/tv/room/tv_live_play_page.dart';
import 'package:pure_live/tv/tv_theme.dart';
import 'package:pure_live/tv/widgets/tv_button.dart';
import 'package:pure_live/tv/widgets/tv_dialogs.dart';

import '../features/live_play/live_play_support.dart';
import '../support.dart';

final class _RealHttp extends HttpOverrides;

Future<void> _turn(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

Key? _focusedButtonKey() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TvButton>()?.key;

Key? _focusedOptionKey() =>
    FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TvOptionRow>()?.key;

Future<({AppServices services, FakeSite site, LiveRoom room})> _pumpOfflineTvRoom(WidgetTester tester) async {
  tester.view
    ..physicalSize = const Size(1280, 720)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final services = (await tester.runAsync(testServices))!;
  final strings = (await tester.runAsync(loadStrings))!;
  final room = liveRoom(status: LiveStatus.offline);
  final site = FakeSite(room)..qualities = const [];
  final chat = FakeDanmaku();
  final engine = FakeEngine();

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appServicesProvider.overrideWithValue(services),
        sitesProvider.overrideWithValue(SiteRegistry({SiteIds.bilibili: () => site})),
        danmakuProvider.overrideWithValue(DanmakuRegistry({SiteIds.bilibili: () => chat})),
        playbackSessionFactoryProvider.overrideWithValue(({config}) => fakeSession(engine)),
      ],
      child: LiveUiScope(
        config: LiveUiConfig(strings: strings.ui),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: const LiveTheme().dark,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(navigationMode: NavigationMode.directional),
            child: child!,
          ),
          home: TvTheme(
            palette: TvPalette.of(const LiveTheme().dark.colorScheme),
            child: TvLivePlayPage(
              route: RouteArgs(RoutePath.kLivePlay, arguments: LiveRoomArgs(room: room)),
            ),
          ),
        ),
      ),
    ),
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await _turn(tester);
    await tester.pump(const Duration(seconds: 6));
    await tester.runAsync(services.close);
  });

  await _turn(tester);
  await _turn(tester);
  final page = tester.state<TvLivePlayPageState>(find.byType(TvLivePlayPage));
  expect(page.controller?.stage, RoomStage.offline);
  return (services: services, site: site, room: room);
}

void main() {
  setUpAll(loadStrings);

  testWidgets('offline TV room OK opens controls on refresh, reaches Follow by D-pad, and refreshes on OK', (
    tester,
  ) async {
    final env = await _pumpOfflineTvRoom(tester);
    final initialCalls = env.site.detailCalls;

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const ValueKey('tv-room-controls')), findsOneWidget);
    expect(find.byKey(const ValueKey('tv-room-refresh')), findsOneWidget);
    expect(tester.widget<TvButton>(find.byKey(const ValueKey('tv-room-quality'))).onTap, isNull);
    expect(_focusedButtonKey(), const ValueKey('tv-room-refresh'));

    for (var step = 0; step < 6 && _focusedButtonKey() != const ValueKey('tv-room-follow'); step++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    expect(_focusedButtonKey(), const ValueKey('tv-room-follow'));

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _turn(tester);
    expect(await tester.runAsync(() => env.services.store.follows.contains(env.room)), isTrue);
    expect(
      find.descendant(of: find.byKey(const ValueKey('tv-room-follow')), matching: find.text('已关注')),
      findsOneWidget,
    );

    for (var step = 0; step < 6 && _focusedButtonKey() != const ValueKey('tv-room-refresh'); step++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
    }
    expect(_focusedButtonKey(), const ValueKey('tv-room-refresh'));

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _turn(tester);
    expect(find.byKey(const ValueKey('tv-room-controls')), findsNothing);
    expect(env.site.detailCalls, greaterThan(initialCalls));
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline TV room settings panel exposes Follow in tools tab', (tester) async {
    final env = await _pumpOfflineTvRoom(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('tv-room-settings')), findsOneWidget);

    for (var i = 0; i < 4 && FocusManager.instance.primaryFocus?.debugLabel != 'tab tools'; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tab tools');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();

    expect(find.byKey(const ValueKey('tv-room-tools-follow')), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const ValueKey('tv-room-tools-follow')), matching: find.text('关注')),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(_focusedOptionKey(), const ValueKey('tv-room-tools-follow'));

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _turn(tester);
    expect(await tester.runAsync(() => env.services.store.follows.contains(env.room)), isTrue);
    expect(
      find.descendant(of: find.byKey(const ValueKey('tv-room-tools-follow')), matching: find.text('已关注')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('LAN remote follow command and overlay activation work on offline TV room', (tester) async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final env = await _pumpOfflineTvRoom(tester);
      final remote = env.services.remoteControl;
      await tester.runAsync(() => remote.start(bind: InternetAddress.loopbackIPv4, discovery: false));
      final client = PlaybackRemoteClient(Uri.parse('http://127.0.0.1:${remote.port}/'));
      addTearDown(client.close);

      await tester.runAsync(() => client.pair(remote.code));
      final status0 = (await tester.runAsync(client.status))!;
      final targetId = status0['targetId']! as String;
      final state0 = status0['state']! as Map<String, dynamic>;
      expect(state0['commands'], contains('follow'));
      expect(state0['followed'], isFalse);

      // Direct LAN remote follow toggle (add then remove).
      await tester.runAsync(() => client.command(targetId, 'follow'));
      await _turn(tester);
      expect(await tester.runAsync(() => env.services.store.follows.contains(env.room)), isTrue);
      final status1 = (await tester.runAsync(client.status))!;
      expect((status1['state']! as Map<String, dynamic>)['followed'], isTrue);

      await tester.runAsync(() => client.command(targetId, 'follow'));
      await _turn(tester);
      expect(await tester.runAsync(() => env.services.store.follows.contains(env.room)), isFalse);
      final status2 = (await tester.runAsync(client.status))!;
      expect((status2['state']! as Map<String, dynamic>)['followed'], isFalse);

      // LAN remote OK opens controls on offline room and activates TvFocusable via ActivateIntent fallback.
      await tester.runAsync(() => client.command(targetId, 'ok'));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('tv-room-controls')), findsOneWidget);
      expect(_focusedButtonKey(), const ValueKey('tv-room-refresh'));

      for (var step = 0; step < 6 && _focusedButtonKey() != const ValueKey('tv-room-follow'); step++) {
        await tester.runAsync(() => client.command(targetId, 'right'));
        await tester.pump();
      }
      expect(_focusedButtonKey(), const ValueKey('tv-room-follow'));

      await tester.runAsync(() => client.command(targetId, 'ok'));
      await _turn(tester);
      expect(await tester.runAsync(() => env.services.store.follows.contains(env.room)), isTrue);

      // When applicationTarget is wired, overlay keys delegate cleanly through it.
      final delegated = <String>[];
      remote.applicationTarget = RemotePlaybackTarget(
        available: () => true,
        snapshot: () => const {
          'commands': ['up', 'down', 'left', 'right', 'ok', 'back', 'home'],
        },
        execute: (command, _) async {
          delegated.add(command);
          return true;
        },
      );
      await tester.runAsync(() => client.command(targetId, 'right'));
      await tester.runAsync(() => client.command(targetId, 'ok'));
      expect(delegated, ['right', 'ok']);

      await tester.runAsync(client.disconnect);
      expect(tester.takeException(), isNull);
    }, _RealHttp());
  });

  testWidgets('PlaybackRemotePage and web remote expose Follow toggle state and command', (tester) async {
    final html = remoteControlHtml();
    expect(html, contains("'follow'"));
    expect(html, contains('"follow"'));
    expect(html, contains('"followed"'));

    await HttpOverrides.runWithHttpOverrides(() async {
      tester.view
        ..physicalSize = const Size(900, 1600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final services = (await tester.runAsync(testServices))!;
      addTearDown(() => tester.runAsync(services.close));
      final strings = (await tester.runAsync(loadStrings))!;

      var followed = false;
      final commands = <String>[];
      final target = RemotePlaybackTarget(
        available: () => true,
        snapshot: () => {
          'title': 'Offline Room',
          'nick': 'Streamer',
          'paused': false,
          'volume': 0.5,
          'followed': followed,
          'commands': const ['up', 'down', 'left', 'right', 'ok', 'back', 'home', 'refresh', 'follow'],
        },
        execute: (command, _) async {
          commands.add(command);
          if (command == 'follow') followed = !followed;
          return true;
        },
      );
      final receiver = PlaybackRemote()..register(target);
      await tester.runAsync(() => receiver.start(bind: InternetAddress.loopbackIPv4, discovery: false));
      addTearDown(() => tester.runAsync(receiver.stop));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [appServicesProvider.overrideWithValue(services)],
          child: LiveUiScope(
            config: LiveUiConfig(strings: strings.ui),
            child: MaterialApp(
              theme: const LiveTheme().light,
              home: const PlaybackRemotePage(route: RouteArgs(RoutePath.kPlaybackRemote)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('remote-control-address')), 'http://127.0.0.1:${receiver.port}');
      await tester.enterText(find.byKey(const ValueKey('remote-control-code')), receiver.code);
      await tester.tap(find.byKey(const ValueKey('remote-control-pair')));
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      final followButton = find.byKey(const ValueKey('remote-cmd-follow'));
      expect(followButton, findsOneWidget);
      expect(find.descendant(of: followButton, matching: find.text('关注')), findsOneWidget);

      await tester.tap(followButton);
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(commands, contains('follow'));
      expect(find.descendant(of: followButton, matching: find.text('已关注')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(seconds: 20));
    }, _RealHttp());
  });
}
