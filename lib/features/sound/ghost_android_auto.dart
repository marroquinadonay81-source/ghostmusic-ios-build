// GhostMusic en el carro (Android Auto).
// Arma el menú que se ve en la pantalla del carro: Seguir escuchando,
// Favoritos, Tus playlists y Descargas, más la búsqueda por voz
// ("Ok Google, poné ... en GhostMusic").
// El servicio de audio le pregunta aquí qué mostrar y qué reproducir.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../music/domain/entities/local_track.dart';
import '../music/domain/entities/playlist.dart';
import '../music/domain/entities/track_info.dart';
import '../music/presentation/providers/music_providers.dart';

/// Puente entre el servicio de audio (Android Auto) y la app.
class GhostAuto {
  GhostAuto._();

  static _GhostAutoCatalog? _catalog;

  static const continueId = 'gm:continue';
  static const favoritesId = 'gm:favorites';
  static const playlistsId = 'gm:playlists';
  static const downloadsId = 'gm:downloads';

  /// Extras de la raíz: listas en filas, carpetas en cuadrícula y búsqueda.
  static const rootExtras = <String, dynamic>{
    'android.media.browse.CONTENT_STYLE_SUPPORTED': true,
    'android.media.browse.CONTENT_STYLE_BROWSABLE_HINT': 1,
    'android.media.browse.CONTENT_STYLE_PLAYABLE_HINT': 1,
    'android.media.browse.SEARCH_SUPPORTED': true,
  };

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  /// Pedidos por voz: Android Auto y Siri.
  static bool get _voice => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Si el carro abre GhostMusic sin que la app esté abierta, la interfaz
  /// tarda un poquito en arrancar. Esperamos hasta 4 segundos.
  static Future<_GhostAutoCatalog?> _ready() async {
    for (var i = 0; i < 20 && _catalog == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return _catalog;
  }

  static const MediaItem _openPhone = MediaItem(
    id: 'gm:open',
    title: 'Abrí GhostMusic en el teléfono',
    artist: 'Y volvé a entrar aquí',
    playable: false,
  );

  static Future<List<MediaItem>> children(String parentId) async {
    if (!_supported) return const [];
    final catalog = await _ready();
    if (catalog == null) {
      return parentId == AudioService.browsableRootId
          ? const [_openPhone]
          : const [];
    }
    try {
      return await catalog.children(parentId);
    } catch (error) {
      debugPrint('GhostAuto children($parentId) falló: $error');
      return const [];
    }
  }

  static Future<MediaItem?> item(String mediaId) async {
    if (!_supported) return null;
    return (await _ready())?._items[mediaId];
  }

  static Future<void> play(String mediaId) async {
    if (!_supported) return;
    final catalog = await _ready();
    if (catalog == null) return;
    try {
      await catalog.play(mediaId);
    } catch (error) {
      debugPrint('GhostAuto play($mediaId) falló: $error');
    }
  }

  static Future<List<MediaItem>> search(String query) async {
    if (!_supported) return const [];
    final catalog = await _ready();
    if (catalog == null) return const [];
    try {
      return await catalog.search(query);
    } catch (error) {
      debugPrint('GhostAuto search falló: $error');
      return const [];
    }
  }

  /// Nombres que Siri reconoce de un solo: playlists, artistas y canciones
  /// de Favoritos.
  static Future<List<Map<String, String>>> voiceCatalog() async =>
      await (await _ready())?.voiceCatalog() ?? const [];

  /// Lo que enseñan los widgets del iPhone: Favoritos, playlists y lo último
  /// que sonó. En 'art' van las portadas posibles.
  static Future<List<GhostWidgetTile>> widgetLibrary() async =>
      await (await _ready())?.widgetLibrary() ?? const [];

  /// Sigue con lo que estaba puesto o, si no hay nada, con lo último.
  static Future<void> resume() async => (await _ready())?.resume();

  /// Siri: "ponela después" o "agregala a la cola".
  static Future<void> queueVoice(
    String id,
    String name, {
    required bool next,
  }) async => (await _ready())?.queueVoice(id, name, next: next);

  /// Siri: "me gusta esta canción" (o ya no me gusta).
  static Future<void> likeVoice(
    String id,
    String name, {
    required bool like,
  }) async => (await _ready())?.likeVoice(id, name, like: like);

  /// Siri: "agregá esta canción a mi playlist".
  static Future<void> addVoiceToPlaylist(
    String id,
    String name,
    String playlist,
  ) async => (await _ready())?.addVoiceToPlaylist(id, name, playlist);

  static Future<void> playVoiceFavorites() async =>
      (await _ready())?.play('gm:mix:${Playlist.favoritesId}');

  /// Lo que se le pidió a Siri. Si no es algo tuyo, se busca por el nombre.
  static Future<void> playVoice(String id, String name) async {
    final catalog = await _ready();
    if (catalog == null) return;
    if (id.startsWith('gm:') && await catalog.playSaved(id)) return;
    await playFromSearch(name);
  }

  static Future<void> playFromSearch(String query) async {
    if (!_voice) return;
    final catalog = await _ready();
    if (catalog == null) return;
    try {
      await catalog.playFromSearch(query);
    } catch (error) {
      debugPrint('GhostAuto playFromSearch falló: $error');
    }
  }
}

/// Un cuadrito de los widgets del iPhone.
typedef GhostWidgetTile = ({
  String id,
  String name,
  String subtitle,
  String kind,
  String title,
  String artist,
  List<String?> art,
});

/// Se mantiene vivo desde main.dart para que el carro tenga a quién
/// preguntarle.
final ghostAndroidAutoProvider = Provider<void>((ref) {
  if (!GhostAuto._voice) return;
  final catalog = _GhostAutoCatalog(ref);
  GhostAuto._catalog = catalog;
  ref.onDispose(() {
    if (identical(GhostAuto._catalog, catalog)) GhostAuto._catalog = null;
  });
});

class _GhostAutoCatalog {
  _GhostAutoCatalog(this.ref);

  final Ref ref;
  final Map<String, MediaItem> _items = <String, MediaItem>{};
  List<TrackInfo> _lastSearch = const [];

  static const _max = 200;

  PlayerController get _player => ref.read(playerControllerProvider.notifier);

  Future<List<MediaItem>> children(String parentId) async {
    if (parentId == AudioService.browsableRootId) {
      return _remember(const [
        MediaItem(
          id: GhostAuto.continueId,
          title: 'Seguir escuchando',
          playable: false,
        ),
        MediaItem(
          id: GhostAuto.favoritesId,
          title: 'Favoritos',
          playable: false,
        ),
        MediaItem(
          id: GhostAuto.playlistsId,
          title: 'Tus playlists',
          playable: false,
        ),
        MediaItem(
          id: GhostAuto.downloadsId,
          title: 'Descargas',
          playable: false,
        ),
      ]);
    }
    if (parentId == AudioService.recentRootId) {
      final history = await _history();
      return _remember(history.take(1).map(_historyItem).toList());
    }
    if (parentId == GhostAuto.continueId) {
      final history = await _history();
      return _remember(history.take(_max).map(_historyItem).toList());
    }
    if (parentId == GhostAuto.downloadsId) {
      final tracks = await _downloads();
      return _remember(
        tracks
            .take(_max)
            .map(
              (track) => _localItem('gm:d:${track.id}', track),
            )
            .toList(),
      );
    }
    if (parentId == GhostAuto.playlistsId) {
      final playlists =
          await ref.read(playlistsControllerProvider.future);
      return _remember(
        playlists
            .where((p) => !p.isFavorites && p.deletedAt == null)
            .map(
              (p) => MediaItem(
                id: 'gm:pl:${p.id}',
                title: p.name,
                artist: p.trackIds.length == 1
                    ? '1 canción'
                    : '${p.trackIds.length} canciones',
                playable: false,
              ),
            )
            .toList(),
      );
    }
    if (parentId == GhostAuto.favoritesId) {
      return _playlistChildren(Playlist.favoritesId);
    }
    if (parentId.startsWith('gm:pl:')) {
      return _playlistChildren(parentId.substring('gm:pl:'.length));
    }
    return const [];
  }

  Future<List<MediaItem>> _playlistChildren(String playlistId) async {
    final queue = await _playlistQueue(playlistId);
    if (queue.isEmpty) return const [];
    final items = <MediaItem>[
      MediaItem(
        id: 'gm:all:$playlistId',
        title: 'Reproducir todo',
        artist: '${queue.length} canciones',
      ),
      MediaItem(
        id: 'gm:mix:$playlistId',
        title: 'Aleatorio',
        artist: 'En cualquier orden',
      ),
      for (final entry in queue.take(_max))
        _entryItem('gm:pli:$playlistId|${entry.entryId}', entry),
    ];
    return _remember(items);
  }

  Future<void> play(String mediaId) async {
    if (mediaId.startsWith('gm:pli:')) {
      final rest = mediaId.substring('gm:pli:'.length);
      final cut = rest.lastIndexOf('|');
      if (cut <= 0) return;
      final playlistId = rest.substring(0, cut);
      final entryId = rest.substring(cut + 1);
      final queue = await _playlistQueue(playlistId);
      final selected = queue.where((e) => e.entryId == entryId).firstOrNull;
      if (selected == null) return;
      await _player.playCatalogPlaylist(
        selected,
        queue: queue,
        playlistId: playlistId,
      );
      return;
    }
    if (mediaId.startsWith('gm:all:') || mediaId.startsWith('gm:mix:')) {
      final shuffle = mediaId.startsWith('gm:mix:');
      final playlistId = mediaId.substring('gm:all:'.length);
      final queue = await _playlistQueue(playlistId);
      if (queue.isEmpty) return;
      _player.setShuffleEnabled(shuffle);
      final first = shuffle ? queue[Random().nextInt(queue.length)] : queue.first;
      await _player.playCatalogPlaylist(
        first,
        queue: queue,
        playlistId: playlistId,
      );
      return;
    }
    if (mediaId.startsWith('gm:h:')) {
      final id = mediaId.substring('gm:h:'.length);
      final history = await _history();
      final track = history.where((t) => t.id == id).firstOrNull;
      if (track == null) return;
      await _player.playFromHistory(track, fallbackQueue: history);
      return;
    }
    if (mediaId.startsWith('gm:d:')) {
      final id = mediaId.substring('gm:d:'.length);
      final tracks = await _downloads();
      final track = tracks.where((t) => t.id == id).firstOrNull;
      if (track == null) return;
      await _player.playLocal(track, queue: tracks);
      return;
    }
    if (mediaId.startsWith('gm:s:')) {
      final id = mediaId.substring('gm:s:'.length);
      final track = _lastSearch.where((t) => t.id == id).firstOrNull;
      if (track == null) return;
      await _player.playRemote(track, queue: _lastSearch);
    }
  }

  Future<List<MediaItem>> search(String query) async {
    final normalized = query.trim();
    if (normalized.isEmpty) return const [];
    final results = await ref.read(searchTracksProvider).call(normalized);
    _lastSearch = List<TrackInfo>.unmodifiable(results.take(30));
    return _remember(
      _lastSearch
          .map(
            (track) => MediaItem(
              id: 'gm:s:${track.id}',
              title: track.title,
              artist: track.artist,
              album: track.album,
              duration: track.duration,
              artUri: _art(track.thumbnailUrl),
            ),
          )
          .toList(),
    );
  }

  Future<void> playFromSearch(String query) async {
    if (query.trim().isEmpty) {
      // "Poné música en GhostMusic": seguimos con lo último que sonó.
      final history = await _history();
      if (history.isNotEmpty) {
        await _player.playFromHistory(history.first, fallbackQueue: history);
      }
      return;
    }
    final items = await search(query);
    if (items.isEmpty || _lastSearch.isEmpty) return;
    await _player.playRemote(_lastSearch.first, queue: _lastSearch);
  }

  /// Siri acepta unas mil frases en total, así que se le pasan pocas cosas.
  Future<List<Map<String, String>>> voiceCatalog() async {
    final items = <Map<String, String>>[];
    final seen = <String>{};
    void add(String id, String name, String kind, [String artist = '']) {
      final clean = name.trim();
      if (clean.isEmpty || clean.length > 60 || items.length >= 300) return;
      if (!seen.add(clean.toLowerCase())) return;
      items.add({'id': id, 'name': clean, 'kind': kind, 'artist': artist});
    }

    final playlists = await ref.read(playlistsControllerProvider.future);
    for (final p in playlists) {
      if (p.isFavorites || p.deletedAt != null || p.trackIds.isEmpty) continue;
      if (items.length >= 60) break;
      add('gm:all:${p.id}', p.name, 'playlist');
    }
    final favorites = await _playlistQueue(Playlist.favoritesId);
    final artists = <String, int>{};
    for (final entry in favorites) {
      final artist = entry.localTrack?.artist ?? entry.remoteTrack?.artist;
      for (final name in (artist ?? '').split(RegExp(r'[,;]| & '))) {
        final clean = name.trim();
        if (clean.isNotEmpty) artists[clean] = (artists[clean] ?? 0) + 1;
      }
    }
    final ranked = artists.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    for (final artist in ranked.take(100)) {
      add('q:${artist.key}', artist.key, 'artist');
    }
    for (final entry in favorites) {
      add(
        'gm:pli:${Playlist.favoritesId}|${entry.entryId}',
        entry.localTrack?.title ?? entry.remoteTrack?.title ?? '',
        'song',
        entry.localTrack?.artist ?? entry.remoteTrack?.artist ?? '',
      );
    }
    return items;
  }

  /// Reproduce una playlist o un favorito. Devuelve false si ya no está.
  Future<bool> playSaved(String id) async {
    if (id.startsWith('gm:all:')) {
      final queue = await _playlistQueue(id.substring('gm:all:'.length));
      if (queue.isEmpty) return false;
    } else if (id.startsWith('gm:pli:')) {
      final cut = id.lastIndexOf('|');
      if (cut < 0) return false;
      final queue = await _playlistQueue(id.substring('gm:pli:'.length, cut));
      final entryId = id.substring(cut + 1);
      if (!queue.any((entry) => entry.entryId == entryId)) return false;
    } else if (id.startsWith('gm:h:')) {
      final trackId = id.substring('gm:h:'.length);
      final history = await _history();
      if (!history.any((track) => track.id == trackId)) return false;
    } else {
      return false;
    }
    await play(id);
    return true;
  }

  Future<List<GhostWidgetTile>> widgetLibrary() async {
    final tiles = <GhostWidgetTile>[];
    Future<void> addList(String id, String listId, String name) async {
      final queue = await _playlistQueue(listId);
      if (queue.isEmpty) return;
      // La portada de la primera canción que tenga.
      final cover = queue.firstWhere(
        (entry) => _tileArt(entry.localTrack, entry.remoteTrack).isNotEmpty,
        orElse: () => queue.first,
      );
      tiles.add((
        id: id,
        name: name,
        subtitle: queue.length == 1 ? '1 canción' : '${queue.length} canciones',
        kind: listId == Playlist.favoritesId ? 'favorites' : 'playlist',
        title: cover.localTrack?.title ?? cover.remoteTrack?.title ?? '',
        artist: cover.localTrack?.artist ?? cover.remoteTrack?.artist ?? '',
        art: _tileArt(cover.localTrack, cover.remoteTrack),
      ));
    }

    await addList('fav', Playlist.favoritesId, 'Favoritos');
    final playlists = await ref.read(playlistsControllerProvider.future);
    for (final p in playlists) {
      if (p.isFavorites || p.deletedAt != null || p.trackIds.isEmpty) continue;
      if (tiles.length >= 12) break;
      await addList('gm:all:${p.id}', p.id, p.name);
    }
    final recent = await _history();
    for (final track in recent.take(12)) {
      if (tiles.length >= 20) break;
      tiles.add((
        id: 'gm:h:${track.id}',
        name: track.title,
        subtitle: track.artist,
        kind: 'song',
        title: track.title,
        artist: track.artist,
        art: _tileArt(track, null),
      ));
    }
    return tiles;
  }

  List<String?> _tileArt(LocalTrack? local, TrackInfo? remote) => [
    for (final source in [
      local?.thumbnailPath,
      local?.catalogThumbnailUrl,
      local?.thumbnailUrl,
      remote?.thumbnailUrl,
    ])
      if (source != null && source.trim().isNotEmpty) source,
  ];

  Future<void> resume() async {
    final snapshot = ref.read(playerControllerProvider).value;
    if (snapshot?.status.name == 'playing') return;
    if ((snapshot?.title ?? '').isNotEmpty) {
      await _player.togglePlayPause();
    } else {
      await playFromSearch('');
    }
  }

  /// La canción que se nombró: la tuya de Favoritos o la primera que salga al
  /// buscarla.
  Future<({LocalTrack? local, TrackInfo? remote, String? entryId})?> _voiceTrack(
    String id,
    String name,
  ) async {
    final favorite = 'gm:pli:${Playlist.favoritesId}|';
    if (id.startsWith(favorite)) {
      final entryId = id.substring(favorite.length);
      final queue = await _playlistQueue(Playlist.favoritesId);
      final entry = queue.where((e) => e.entryId == entryId).firstOrNull;
      if (entry != null) {
        return (
          local: entry.localTrack,
          remote: entry.remoteTrack,
          entryId: entryId,
        );
      }
    }
    if (name.trim().isEmpty) return null;
    final results = await ref.read(searchTracksProvider).call(name.trim());
    if (results.isEmpty) return null;
    return (local: null, remote: results.first, entryId: null);
  }

  Future<void> queueVoice(String id, String name, {required bool next}) async {
    final track = await _voiceTrack(id, name);
    if (track == null) return;
    final local = track.local;
    final remote = track.remote;
    await _player.enqueueTracks(
      local: [if (local != null) local],
      remote: [if (local == null && remote != null) remote],
      playNext: next,
    );
  }

  Future<void> likeVoice(String id, String name, {required bool like}) async {
    final liked = ref.read(favoriteTrackIdsProvider);
    if (id == 'now') {
      final current = ref.read(playerControllerProvider).value?.trackId;
      if (current == null || liked.contains(current) == like) return;
      await _player.toggleCurrentFavorite();
      return;
    }
    final track = await _voiceTrack(id, name);
    if (track == null) return;
    final playlists = ref.read(playlistsControllerProvider.notifier);
    final entryId = track.entryId;
    if (entryId != null) {
      // Ya es de Favoritos: solo hay algo que hacer si se quita.
      if (!like) {
        await playlists.removeCatalogEntry(Playlist.favoritesId, entryId);
      }
      return;
    }
    final remote = track.remote;
    if (remote == null || liked.contains(remote.id) == like) return;
    await playlists.toggleFavoriteRemote(remote);
  }

  Future<void> addVoiceToPlaylist(
    String id,
    String name,
    String playlist,
  ) async {
    if (playlist == 'fav') return likeVoice(id, name, like: true);
    if (!playlist.startsWith('gm:all:')) return;
    final playlistId = playlist.substring('gm:all:'.length);
    if (id == 'now') {
      await _player.addCurrentToPlaylist(playlistId);
      return;
    }
    final track = await _voiceTrack(id, name);
    if (track == null) return;
    final playlists = ref.read(playlistsControllerProvider.notifier);
    final local = track.local;
    final remote = track.remote;
    if (local != null) {
      await playlists.addTrackToPlaylist(playlistId, local.id);
    } else if (remote != null) {
      await playlists.addRemoteTrackToPlaylist(playlistId, remote);
    }
  }

  Future<List<LocalTrack>> _history() async {
    final history = await ref.read(getHistoryProvider).call();
    return history.where((t) => !t.isExternal).toList(growable: false);
  }

  Future<List<LocalTrack>> _downloads() async {
    final tracks = List<LocalTrack>.of(
      await ref.read(getLibraryTracksProvider).call(),
    )..sort((a, b) => b.addedAt.compareTo(a.addedAt));
    return tracks;
  }

  Future<List<CatalogPlaybackItem>> _playlistQueue(String playlistId) async {
    final catalog = await ref
        .read(databaseServiceProvider)
        .getCatalogPlaylist(playlistId);
    if (catalog == null) return const [];
    final library = await ref.read(getLibraryTracksProvider).call();
    return catalogPlaylistPlaybackItems(catalog, library);
  }

  List<MediaItem> _remember(List<MediaItem> items) {
    if (_items.length > 3000) _items.clear();
    for (final item in items) {
      _items[item.id] = item;
    }
    return items;
  }

  MediaItem _historyItem(LocalTrack track) => _localItem('gm:h:${track.id}', track);

  MediaItem _localItem(String id, LocalTrack track) => MediaItem(
    id: id,
    title: track.title,
    artist: track.artist,
    album: track.album,
    duration: track.duration,
    artUri: _art(track.catalogThumbnailUrl ?? track.thumbnailUrl),
  );

  MediaItem _entryItem(String id, CatalogPlaybackItem entry) {
    final local = entry.localTrack;
    final remote = entry.remoteTrack;
    return MediaItem(
      id: id,
      title: local?.title ?? remote?.title ?? 'Canción',
      artist: local?.artist ?? remote?.artist,
      album: local?.album ?? remote?.album,
      duration: local?.duration ?? remote?.duration,
      artUri: _art(
        local?.catalogThumbnailUrl ??
            remote?.thumbnailUrl ??
            local?.thumbnailUrl,
      ),
    );
  }

  /// El carro solo puede cargar portadas de internet.
  Uri? _art(String? source) {
    final value = source?.trim();
    if (value == null || value.isEmpty) return null;
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return Uri.tryParse(value);
    }
    return null;
  }
}
