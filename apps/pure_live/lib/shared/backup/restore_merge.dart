import 'dart:convert';

import 'package:live_core/live_core.dart';
import 'package:live_iptv/live_iptv.dart';
import 'package:live_store/live_store.dart';
import 'package:pure_live/app/iptv_library.dart';
import 'package:pure_live/features/multiview/logic/multiview_session.dart';
import 'package:pure_live/features/search/search_history.dart';
import 'package:pure_live/shared/backup/backup_data.dart';
import 'package:pure_live/shared/backup/backup_iptv.dart';

/// The 合并 restore: the file's lists join the device's (a union — nothing
/// that is here goes), and the single values it carries (a setting, the
/// multi-view arrangement, the sign-ins) overwrite while preserving this
/// device's live-alert scope.
///
/// 3.x and [BackupService.restoreAll] replace every list the file has, which
/// is why 72 follows and a 61-room file used to end at 61; merging is what
/// Obtainium's import does with its lists, and what the preview promises
/// (只新增, no 移除).
Future<void> mergeBackup(
  BackupService service,
  LiveStore store,
  Map<String, Object?> json,
  BackupScope scope, {
  IptvLibrary? iptv,
  String? expectedFingerprint,
}) => service.runExclusive(() async {
  BackupService.checkVersion(json);
  final snapshot = LegacySnapshot.fromBackup(json);
  final rawListMetadata = json[RoomListPreferencesStore.backupSection];
  final listMetadata = scope == BackupScope.follows && rawListMetadata is Map
      ? RoomListPreferencesStore.inBackup({
          RoomListPreferencesStore.backupSection: {
            'version': rawListMetadata['version'],
            if (rawListMetadata.containsKey('followAddedAt')) 'followAddedAt': rawListMetadata['followAddedAt'],
          },
        })
      : RoomListPreferencesStore.inBackup(json);
  final notes = scope == BackupScope.follows ? null : RoomToolsStore.notesInBackup(json);
  final associations = scope == BackupScope.follows ? null : RoomToolsStore.associationsInBackup(json);
  final markedUsers = scope == BackupScope.follows ? null : RoomToolsStore.usersInBackup(json);
  final queue = scope == BackupScope.follows ? null : SavedRoomQueueStore.inBackup(json);
  final schedules = scope == BackupScope.follows ? null : RoomScheduleStore.inBackup(json);
  final liveOpen = scope == BackupScope.follows ? null : RoomLiveOpenStore.inBackup(json);
  if (expectedFingerprint != null && await computeRestoreFingerprint(store) != expectedFingerprint) {
    throw const RestoreStaleException();
  }
  if (snapshot.follows case final rooms?) await store.follows.mergeAll(rooms);
  if (snapshot.followAreas case final areas?) await _unionAreas(store, areas);
  if (scope == BackupScope.follows) {
    if (listMetadata != null) await store.roomListPreferences.restore(listMetadata, merge: true);
    return;
  }
  if (queue != null) await store.savedRoomQueue.mergeAll(queue);
  if (schedules != null) await store.roomSchedules.mergeAll(schedules);
  if (notes != null) await store.roomTools.mergeNotes(notes);
  if (associations != null) await store.roomTools.mergeAssociations(associations);
  if (markedUsers != null) await store.roomTools.mergeMarkedUsers(markedUsers);

  // Merge tags before applying settings and open-on-live rules so colliding
  // tag IDs and name-based merges share one idMap across both consumers.
  var tagIdMap = const <String, String>{};
  if (snapshot.tags != null || snapshot.roomTags != null) {
    tagIdMap = await store.tags.mergeAll(snapshot.tags ?? const [], snapshot.roomTags ?? const {});
  }

  await _mergeSettings(store, snapshot.settings, tagIdMap: tagIdMap);
  if (snapshot.history case final rooms?) await _unionHistory(store, rooms);
  // Preference references retain their actual IDs; never retarget the role
  // or a priority tag through the legacy name-based tag merge.
  if (listMetadata != null) await store.roomListPreferences.restore(listMetadata, merge: true);
  if (liveOpen != null) {
    await store.roomLiveOpen.restore([
      for (final rule in liveOpen)
        if (rule.tagId case final tag?)
          RoomLiveOpenRule.tag(id: rule.id, tag: tagIdMap[tag] ?? tag, enabled: false)
        else
          rule,
    ], merge: true);
  }
  if (snapshot.blockedKeywords case final values?) await _unionWords(store, BlockKind.keyword, values);
  if (snapshot.blockedUsers case final values?) await _unionWords(store, BlockKind.user, values);
  if (snapshot.webdav case final configs?) await _unionWebDav(store, configs);
  if (snapshot.secrets case final secrets?) await store.secrets.writeAll(secrets);
  for (final MapEntry(key: site, value: accounts) in (snapshot.savedAccounts ?? const {}).entries) {
    await store.accounts.merge(site, accounts);
  }
  if (LocalEventStore.inBackup(json) case final events?) await _unionLocalEvents(store, events);
  if (searchWordsIn(json) case final words?) await _unionSearchWords(store, words);
  if (iptvBackupIn(json) case final library?) await _unionIptv(iptv ?? StoreIptvLibrary(store), library);
  // A single value, like a setting: the file's arrangement wins.
  if (multiviewSessionIn(json) case final session?) await writeMultiviewSession(store.meta, session);
});

/// Applies incoming [settings] during a merge restore while preserving this
/// device's live-alert choice and unioning explicit alert room/tag scopes
/// (remapping incoming tag IDs through [tagIdMap]).
Future<void> _mergeSettings(
  LiveStore store,
  Map<Setting<Object>, Object> settings, {
  required Map<String, String> tagIdMap,
}) async {
  if (settings.isEmpty) return;
  final merged = Map<Setting<Object>, Object>.of(settings);
  final localHasEnabled = store.settings.isSet(Settings.liveAlertEnabled);
  final localRooms = store.settings.get(Settings.liveAlertRoomKeys);
  final localTags = store.settings.get(Settings.liveAlertTagIds);
  final localHasExplicitTargets = localRooms.isNotEmpty || localTags.isNotEmpty;
  final localHasChoice = localHasEnabled || localHasExplicitTargets;

  if (localHasEnabled) merged.remove(Settings.liveAlertEnabled);

  if (merged.containsKey(Settings.liveAlertRoomKeys)) {
    final incomingRooms = (merged[Settings.liveAlertRoomKeys]! as List).cast<String>();
    if (localHasExplicitTargets) {
      merged[Settings.liveAlertRoomKeys] = [
        ...localRooms,
        for (final key in incomingRooms)
          if (!localRooms.contains(key)) key,
      ];
    } else if (localHasChoice) {
      // Preserve an explicit local "alert all" or "alerts off" scope instead
      // of narrowing it to the backup's room subset.
      merged.remove(Settings.liveAlertRoomKeys);
    }
  }

  if (merged.containsKey(Settings.liveAlertTagIds)) {
    final incomingTags = [
      for (final id in (merged[Settings.liveAlertTagIds]! as List).cast<String>()) tagIdMap[id] ?? id,
    ];
    if (localHasExplicitTargets) {
      final seen = localTags.toSet();
      merged[Settings.liveAlertTagIds] = [
        ...localTags,
        for (final id in incomingTags)
          if (seen.add(id)) id,
      ];
    } else if (localHasChoice) {
      merged.remove(Settings.liveAlertTagIds);
    } else {
      final seen = <String>{};
      merged[Settings.liveAlertTagIds] = [
        for (final id in incomingTags)
          if (seen.add(id)) id,
      ];
    }
  }

  if (merged.isNotEmpty) await store.settings.setAll(merged);
}

Future<void> _unionAreas(LiveStore store, List<LiveArea> incoming) async {
  final current = await store.followAreas.all();
  final known = {for (final area in current) ?area.identityKey};
  final novel = [
    for (final area in incoming)
      if (!known.contains(area.identityKey)) area,
  ];
  if (novel.isNotEmpty) await store.followAreas.replaceAll([...current, ...novel]);
}

/// The rooms the device watched stay where they are; the file's new ones
/// join at the end (the store trims to the history limit).
Future<void> _unionHistory(LiveStore store, List<LiveRoom> incoming) async {
  final current = await store.history.all();
  final known = {for (final room in current) room.identityKey};
  final novel = [
    for (final room in incoming)
      if (!known.contains(room.identityKey)) room,
  ];
  if (novel.isNotEmpty) await store.history.replaceAll([...current, ...novel]);
}

Future<void> _unionWords(LiveStore store, BlockKind kind, List<String> incoming) async {
  final current = await store.blockLists.list(kind);
  final known = {for (final word in current) word.toLowerCase()};
  final novel = [
    for (final word in incoming)
      if (known.add(word.toLowerCase())) word,
  ];
  if (novel.isNotEmpty) await store.blockLists.replaceAll(kind, [...current, ...novel]);
}

/// Servers join by name; the current one stays.
Future<void> _unionWebDav(LiveStore store, List<WebDavConfig> incoming) async {
  final current = await store.webdav.all();
  final known = {for (final config in current) config.name};
  final novel = [
    for (final config in incoming)
      if (!known.contains(config.name)) config,
  ];
  if (novel.isEmpty) return;
  await store.webdav.replaceAll([...current, ...novel], current: await store.webdav.current());
}

Future<void> _unionLocalEvents(LiveStore store, List<LocalEvent> incoming) async {
  String key(LocalEvent event) => '${event.kind.name}|${event.at.millisecondsSinceEpoch}|${event.text}|${event.giftId}';
  final current = await store.localEvents.all();
  final known = {for (final event in current) key(event)};
  final novel = [
    for (final event in incoming)
      if (known.add(key(event))) event,
  ];
  if (novel.isNotEmpty) await store.localEvents.replaceAll([...current, ...novel]);
}

Future<void> _unionSearchWords(LiveStore store, List<String> incoming) async {
  final current = await storedSearchWords(store);
  final known = {for (final word in current) word.toLowerCase()};
  final merged = [
    ...current,
    for (final word in incoming)
      if (known.add(word.toLowerCase())) word,
  ];
  if (merged.length == current.length) return;
  await store.meta.set(SearchHistory.key, jsonEncode(merged));
}

/// Playlists and guide sources join by id: nothing saved is deleted, the
/// file's new entries are added as they are.
Future<void> _unionIptv(IptvLibrary library, IptvBackup backup) async {
  final playlists = {for (final playlist in await library.playlists()) playlist.id};
  for (final (:playlist, :channels, :mappings) in backup.playlists) {
    if (playlists.contains(playlist.id)) continue;
    final kept = {for (final channel in channels) channel.id};
    await library.savePlaylist(
      playlist,
      channels,
      expected: null,
      mappings: (
        upserts: [
          for (final mapping in mappings)
            if (kept.contains(mapping.channelId)) mapping,
        ],
        deletes: const [],
      ),
    );
  }
  final guides = await library.guideSources();
  for (final guide in backup.guides) {
    final known = guides.any((saved) => saved.id == guide.id || saved.source.trim() == guide.source.trim());
    if (!known) await library.saveGuide(guide, const [], const [], expected: null);
  }
}
