import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Playlists fijadas arriba de la Biblioteca (máximo [maxPinnedPlaylists]),
/// en el orden en que se fijaron.
const int maxPinnedPlaylists = 20;

final pinnedPlaylistsProvider =
    NotifierProvider<PinnedPlaylistsNotifier, List<String>>(
      PinnedPlaylistsNotifier.new,
    );

class PinnedPlaylistsNotifier extends Notifier<List<String>> {
  static const _prefsKey = 'ghost_pinned_playlists_v1';

  @override
  List<String> build() {
    unawaited(_load());
    return const <String>[];
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_prefsKey);
      if (saved != null && saved.isNotEmpty) {
        state = List<String>.unmodifiable(saved.take(maxPinnedPlaylists));
      }
    } on Object {
      // Sin fijadas.
    }
  }

  bool isPinned(String playlistId) => state.contains(playlistId);

  /// Fija o quita. Devuelve false si ya hay [maxPinnedPlaylists] fijadas.
  bool toggle(String playlistId) {
    final next = List<String>.of(state);
    if (next.contains(playlistId)) {
      next.remove(playlistId);
    } else {
      if (next.length >= maxPinnedPlaylists) return false;
      next.add(playlistId);
    }
    state = List<String>.unmodifiable(next);
    unawaited(_save(next));
    return true;
  }

  Future<void> _save(List<String> ids) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsKey, ids);
    } on Object {
      // Se queda solo en memoria.
    }
  }
}
