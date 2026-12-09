import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../../features/music/domain/entities/lyrics_candidate.dart';
import '../../features/music/domain/entities/lyrics_document.dart';
import '../../features/music/domain/entities/lyrics_lookup.dart';
import 'lyrics_document_quality.dart';
import 'lyrics_service.dart';

/// GhostMusic 1.6.68: pregunta a todos los proveedores al mismo tiempo (más
/// rápido) pero sigue eligiendo en orden de prioridad. Las canciones sin
/// letra se recuerdan una semana para no buscarlas cada vez.
/// Plain/partially timed lyrics and instrumental flags do not stop a search for
/// full synchronization.
class FallbackLyricsService implements LyricsService {
  FallbackLyricsService({
    required Iterable<LyricsService> providers,
    this.disposeProviders = true,
  }) : _providers = List.unmodifiable(providers);

  final List<LyricsService> _providers;
  final bool disposeProviders;
  final _inFlight = <LyricsLookup, Future<LyricsDocument?>>{};
  bool _disposed = false;

  @override
  Future<LyricsDocument?> findLyrics(LyricsLookup lookup) {
    _ensureActive();
    if (!lookup.isValid) {
      throw ArgumentError.value(lookup, 'lookup', 'Title must not be empty.');
    }
    final existing = _inFlight[lookup];
    if (existing != null) return existing;
    late final Future<LyricsDocument?> operation;
    operation = _findLyrics(lookup).whenComplete(() {
      if (identical(_inFlight[lookup], operation)) _inFlight.remove(lookup);
    });
    _inFlight[lookup] = operation;
    return operation;
  }

  static const _missPrefix = 'ghost_lyrics_miss_v1:';
  static const _missTtl = Duration(days: 7);

  static String _missKey(LyricsLookup lookup) {
    String norm(String v) =>
        v.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    return '$_missPrefix${norm(lookup.title)}|${norm(lookup.artist)}';
  }

  /// ¿Ya se buscó esta canción hace menos de una semana sin encontrar letra?
  static Future<bool> _recentMiss(LyricsLookup lookup) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final at = prefs.getInt(_missKey(lookup));
      if (at == null) return false;
      final age = DateTime.now().millisecondsSinceEpoch - at;
      if (age < _missTtl.inMilliseconds && age >= 0) return true;
      await prefs.remove(_missKey(lookup));
    } catch (_) {}
    return false;
  }

  static Future<void> _rememberMiss(LyricsLookup lookup) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        _missKey(lookup),
        DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {}
  }

  /// Olvida que una canción no tenía letra (al buscar a mano, por ejemplo).
  static Future<void> forgetMiss(LyricsLookup lookup) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_missKey(lookup));
    } catch (_) {}
  }

  Future<LyricsDocument?> _findLyrics(LyricsLookup lookup) async {
    if (await _recentMiss(lookup)) return null;
    final result = await _searchAll(lookup);
    if (result.document == null && result.answered) {
      unawaited(_rememberMiss(lookup));
    }
    return result.document;
  }

  Future<({LyricsDocument? document, bool answered})> _searchAll(
    LyricsLookup lookup,
  ) async {
    // Todos arrancan juntos; nunca lanzan error (se guarda aparte).
    final pending = [
      for (final provider in _providers)
        provider
            .findLyrics(lookup)
            .then<({LyricsDocument? doc, Object? error, StackTrace? stack})>(
              (doc) => (doc: doc, error: null, stack: null),
              onError: (Object error, StackTrace stack) =>
                  (doc: null, error: error, stack: stack),
            ),
    ];
    LyricsDocument? instrumental;
    LyricsDocument? plain;
    LyricsDocument? uncertain;
    Object? firstError;
    StackTrace? firstStack;
    var receivedResponse = false;
    for (final future in pending) {
      _ensureActive();
      final outcome = await future;
      LyricsDocument? document;
      if (outcome.error == null) {
        document = outcome.doc;
        receivedResponse = true;
      } else {
        firstError ??= outcome.error;
        firstStack ??= outcome.stack;
      }
      _ensureActive();
      if (document == null) continue;
      if (document.instrumental) {
        instrumental ??= document;
        continue;
      }
      switch (lyricsTimingQuality(document, lookup)) {
        case LyricsTimingQuality.reliable:
          return (document: document, answered: true);
        case LyricsTimingQuality.uncertain:
          uncertain ??= document;
          // If text contains more verses than timestamps, keep all the text
          // rather than displaying only the synchronized fragment at the end.
          if (!lyricsHaveUntimedVerses(document)) continue;
          break;
        case LyricsTimingQuality.invalid:
        case LyricsTimingQuality.none:
          break;
      }
      final readable = document.hasSyncedLyrics
          ? lyricsWithoutTiming(document)
          : document;
      if (readable.hasPlainLyrics &&
          (plain == null || lyricsPlainFallbackIsFuller(readable, plain))) {
        plain = readable;
      }
    }
    if (plain != null) return (document: plain, answered: true);
    if (uncertain != null) return (document: uncertain, answered: true);
    if (instrumental != null) {
      return (document: instrumental, answered: true);
    }
    if (!receivedResponse && firstError != null) {
      Error.throwWithStackTrace(firstError, firstStack!);
    }
    return (document: null, answered: receivedResponse);
  }

  @override
  Future<List<LyricsCandidate>> findSimilarLyrics(
    LyricsLookup lookup, {
    int limit = 8,
  }) => _findCandidates(
    (provider, remaining) =>
        provider.findSimilarLyrics(lookup, limit: remaining),
    limit: limit,
  );

  @override
  Future<List<LyricsCandidate>> searchLyricsByTitle(
    String title, {
    required LyricsLookup context,
    int limit = 8,
  }) {
    _ensureActive();
    if (title.trim().isEmpty) return Future.value(const []);
    return _findCandidates(
      (provider, remaining) => provider.searchLyricsByTitle(
        title,
        context: context,
        limit: remaining,
      ),
      limit: limit,
    );
  }

  Future<List<LyricsCandidate>> _findCandidates(
    Future<List<LyricsCandidate>> Function(LyricsService, int) search, {
    required int limit,
  }) async {
    _ensureActive();
    if (limit <= 0) return const [];
    final candidates = <LyricsCandidate>[];
    final seen = <String>{};
    Object? firstError;
    StackTrace? firstStack;
    var receivedResponse = false;
    for (final provider in _providers) {
      _ensureActive();
      List<LyricsCandidate> results;
      try {
        results = await search(provider, limit - candidates.length);
        receivedResponse = true;
      } catch (error, stackTrace) {
        firstError ??= error;
        firstStack ??= stackTrace;
        _ensureActive();
        continue;
      }
      _ensureActive();
      for (final candidate in results) {
        final document = candidate.document;
        if (document.instrumental ||
            (!document.hasSyncedLyrics && !document.hasPlainLyrics)) {
          continue;
        }
        final identity = [
          document.provider,
          document.providerId ?? document.trackName,
          document.artistName,
          document.duration?.inMilliseconds ?? '',
        ].join('\u0000');
        if (!seen.add(identity)) continue;
        candidates.add(candidate);
        if (candidates.length == limit) return List.unmodifiable(candidates);
      }
    }
    if (candidates.isEmpty && !receivedResponse && firstError != null) {
      Error.throwWithStackTrace(firstError, firstStack!);
    }
    return List.unmodifiable(candidates);
  }

  void _ensureActive() {
    if (_disposed) {
      throw StateError('The lyrics provider selection was closed.');
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _inFlight.clear();
    if (disposeProviders) {
      for (final provider in _providers.toSet()) {
        provider.dispose();
      }
    }
  }
}
