// Audiolibros de GhostMusic.
//  - Libros libres de LibriVox (dominio público), leídos desde el Internet
//    Archive, que tiene su catálogo completo con buscador y los MP3.
//  - Tus propios audiolibros (.m4b o MP3 por capítulo).
// Suenan con el mismo motor de los podcasts (marca "ghostpod:book:"), así
// no se mezclan con el DJ, el autoplay ni las estadísticas de música, y se
// recuerda el capítulo y el minuto exacto de cada libro.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/player/player_service.dart';
import '../music/domain/entities/track_info.dart';
import '../music/presentation/providers/music_providers.dart';
import '../sound/ghost_sleep_timer.dart';
import '../sound/ghost_speed.dart';
import 'ghost_live.dart';
import 'ghost_radio.dart' show GhostSeeMoreTile;

/// Marca de los capítulos dentro del reproductor.
const String kGhostBookPrefix = '${kGhostPodcastPrefix}book:';

// ------------------------------------------------------------- modelos ----

class GhostBook {
  const GhostBook({
    required this.id,
    required this.title,
    required this.author,
    this.cover,
    this.mine = false,
  });

  /// Identificador del Internet Archive, o "mine-…" para los tuyos.
  final String id;
  final String title;
  final String author;
  final String? cover;

  /// true = audiolibro tuyo (archivos en el teléfono / PC).
  final bool mine;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'author': author,
    'cover': cover,
    'mine': mine,
  };

  static GhostBook? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    final title = raw['title']?.toString() ?? '';
    if (id.isEmpty || title.isEmpty) return null;
    return GhostBook(
      id: id,
      title: title,
      author: raw['author']?.toString() ?? '',
      cover: raw['cover']?.toString(),
      mine: raw['mine'] == true,
    );
  }
}

class GhostChapter {
  const GhostChapter({
    required this.book,
    required this.index,
    required this.title,
    required this.url,
    this.duration,
  });

  final GhostBook book;
  final int index;
  final String title;

  /// http(s)://… o "mine:<archivo>" (dentro de la carpeta de audiolibros).
  final String url;
  final Duration? duration;

  String get trackId => '$kGhostBookPrefix${book.id}:$index';

  TrackInfo toTrack(String playableUrl) => TrackInfo(
    id: trackId,
    url: trackId,
    title: title,
    artist: book.author.isEmpty ? book.title : book.author,
    album: book.title,
    thumbnailUrl: book.cover,
    duration: duration,
    streamUrl: playableUrl,
    extractor: kGhostDirectExtractor,
  );

  Map<String, Object?> toJson() => {
    'index': index,
    'title': title,
    'url': url,
    'duration': duration?.inSeconds,
  };

  static GhostChapter? fromJson(GhostBook book, Object? raw) {
    if (raw is! Map) return null;
    final url = raw['url']?.toString() ?? '';
    if (url.isEmpty) return null;
    final seconds = (raw['duration'] as num?)?.toInt();
    return GhostChapter(
      book: book,
      index: (raw['index'] as num?)?.toInt() ?? 0,
      title: raw['title']?.toString() ?? 'Capítulo',
      url: url,
      duration: seconds == null ? null : Duration(seconds: seconds),
    );
  }
}

/// (libro, capítulo) del capítulo que suena, o null.
(String, int)? ghostBookTrackParts(String? trackId) {
  final id = trackId?.trim() ?? '';
  if (!id.startsWith(kGhostBookPrefix)) return null;
  final rest = id.substring(kGhostBookPrefix.length);
  final colon = rest.lastIndexOf(':');
  if (colon <= 0) return null;
  final index = int.tryParse(rest.substring(colon + 1));
  if (index == null) return null;
  return (rest.substring(0, colon), index);
}

bool ghostIsBookChapter(PlayerSnapshot? snapshot) =>
    ghostBookTrackParts(snapshot?.trackId) != null ||
    ghostBookTrackParts(snapshot?.sourceUrl) != null;

// ----------------------------------------------------------- catálogo ----

abstract final class GhostBookApi {
  static String _cover(String id) => 'https://archive.org/services/img/$id';

  static String _creator(Object? raw) {
    if (raw is List) return raw.map((e) => e.toString()).join(', ');
    return raw?.toString() ?? '';
  }

  /// Limpia el título que pone LibriVox ("… (version 2)", "LibriVox").
  static String _cleanTitle(String title) => title
      .replaceAll(RegExp(r'\s*\((version|versión)\s*\d+\)', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s*-?\s*librivox', caseSensitive: false), '')
      .trim();

  static Future<List<GhostBook>> _query(String q, {int rows = 40}) async {
    final uri = Uri.https('archive.org', '/advancedsearch.php', <String, Object>{
      'q': q,
      'fl[]': <String>['identifier', 'title', 'creator'],
      'sort[]': 'downloads desc',
      'rows': '$rows',
      'output': 'json',
    });
    final data = await ghostGetJson(uri, timeout: const Duration(seconds: 20));
    final response = data is Map ? data['response'] : null;
    final docs = response is Map ? response['docs'] : null;
    if (docs is! List) return const <GhostBook>[];
    final books = <GhostBook>[];
    for (final doc in docs) {
      if (doc is! Map) continue;
      final id = doc['identifier']?.toString() ?? '';
      final title = _cleanTitle(doc['title']?.toString() ?? '');
      if (id.isEmpty || title.isEmpty) continue;
      books.add(
        GhostBook(
          id: id,
          title: title,
          author: _creator(doc['creator']),
          cover: _cover(id),
        ),
      );
    }
    return books;
  }

  /// Los más escuchados en español (si no hay, en general).
  static Future<List<GhostBook>> popular() async {
    final spanish = await _query(
      'collection:(librivoxaudio) AND language:(Spanish OR spa OR Español)',
    );
    if (spanish.isNotEmpty) return spanish;
    return _query('collection:(librivoxaudio)');
  }

  static Future<List<GhostBook>> search(String term) {
    final clean = term
        .replaceAll(RegExp(r'[^\p{L}\p{N} ]', unicode: true), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (clean.isEmpty) return Future.value(const <GhostBook>[]);
    return _query(
      'collection:(librivoxaudio) AND (title:($clean) OR creator:($clean))',
      rows: 50,
    );
  }

  static Duration? _length(Object? raw) {
    final text = raw?.toString().trim() ?? '';
    if (text.isEmpty) return null;
    if (text.contains(':')) {
      var seconds = 0;
      for (final part in text.split(':')) {
        final n = double.tryParse(part.trim());
        if (n == null) return null;
        seconds = seconds * 60 + n.round();
      }
      return seconds > 0 ? Duration(seconds: seconds) : null;
    }
    final seconds = double.tryParse(text);
    return seconds == null || seconds <= 0
        ? null
        : Duration(milliseconds: (seconds * 1000).round());
  }

  /// Los capítulos (MP3) del libro en el Internet Archive.
  static Future<List<GhostChapter>> archiveChapters(GhostBook book) async {
    final data = await ghostGetJson(
      Uri.https('archive.org', '/metadata/${book.id}'),
      timeout: const Duration(seconds: 25),
    );
    final files = data is Map ? data['files'] : null;
    if (files is! List) return const <GhostChapter>[];
    List<Map<Object?, Object?>> withFormat(bool Function(String) test) => [
      for (final file in files)
        if (file is Map &&
            test((file['format']?.toString() ?? '').toLowerCase()) &&
            (file['name']?.toString() ?? '').toLowerCase().endsWith('.mp3'))
          file,
    ];
    // LibriVox sube cada capítulo en 64 kbps (liviano) y en VBR.
    var picked = withFormat((f) => f == '64kbps mp3');
    if (picked.isEmpty) picked = withFormat((f) => f.contains('mp3'));
    int trackOf(Map<Object?, Object?> file) {
      final raw = file['track']?.toString() ?? '';
      return int.tryParse(raw.split('/').first.trim()) ?? 1 << 20;
    }

    picked.sort((a, b) {
      final byTrack = trackOf(a).compareTo(trackOf(b));
      if (byTrack != 0) return byTrack;
      return (a['name']?.toString() ?? '').compareTo(b['name']?.toString() ?? '');
    });
    return [
      for (var i = 0; i < picked.length; i++)
        GhostChapter(
          book: book,
          index: i,
          title: () {
            final title = picked[i]['title']?.toString().trim() ?? '';
            return title.isNotEmpty ? title : 'Capítulo ${i + 1}';
          }(),
          url:
              'https://archive.org/download/${book.id}/'
              '${Uri.encodeComponent(picked[i]['name'].toString())}',
          duration: _length(picked[i]['length']),
        ),
    ];
  }
}

// ------------------------------------------------- guardado y progreso ----

/// Libros guardados en Biblioteca, tus libros y dónde te quedaste.
class GhostBookStore {
  GhostBookStore._();
  static final GhostBookStore instance = GhostBookStore._();

  static const _savedKey = 'ghost_books_saved_v1';
  static const _progressKey = 'ghost_books_progress_v1';
  static const _mineKey = 'ghost_books_mine_v1';
  static const _bookmarksKey = 'ghost_books_bookmarks_v1';
  static const _downloadedKey = 'ghost_books_downloaded_v1';
  static const _chapterCacheKey = 'ghost_books_chapters_v1';
  static const _marksKey = 'ghost_books_marks_v1';

  /// Marcadores: libro → [{c, p, t}].
  final ValueNotifier<Map<String, List<Map<String, Object?>>>> bookmarks =
      ValueNotifier<Map<String, List<Map<String, Object?>>>>(
        const <String, List<Map<String, Object?>>>{},
      );

  /// Libros descargados (se escuchan sin internet).
  final ValueNotifier<Set<String>> downloaded = ValueNotifier<Set<String>>(
    const <String>{},
  );

  /// Libros bajándose ahorita: libro → 0–1.
  final ValueNotifier<Map<String, double>> downloading =
      ValueNotifier<Map<String, double>>(const <String, double>{});

  /// Capítulos guardados (para abrir un libro sin internet).
  Map<String, List<Object?>> _chapterCache = <String, List<Object?>>{};

  /// Capítulos de adentro de un .m4b tuyo: libro → [{t (ms), title}].
  Map<String, List<Object?>> _marks = <String, List<Object?>>{};

  /// Guardados en Biblioteca (el más nuevo primero).
  final ValueNotifier<List<GhostBook>> saved =
      ValueNotifier<List<GhostBook>>(const <GhostBook>[]);

  /// libro → {book, c (capítulo), p (segundos), n (capítulos), t (cuándo)}.
  final ValueNotifier<Map<String, Map<String, Object?>>> progress =
      ValueNotifier<Map<String, Map<String, Object?>>>(
        const <String, Map<String, Object?>>{},
      );

  /// Capítulos de tus libros: libro → lista de capítulos (json).
  Map<String, List<Object?>> _mine = <String, List<Object?>>{};
  bool _loaded = false;
  Future<void>? _loading;

  Future<void> load() {
    if (_loaded) return Future<void>.value();
    return _loading ??= () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final savedRaw = jsonDecode(prefs.getString(_savedKey) ?? '[]');
        if (savedRaw is List) {
          saved.value = [
            for (final raw in savedRaw)
              if (GhostBook.fromJson(raw) case final book?) book,
          ];
        }
        final prog = jsonDecode(prefs.getString(_progressKey) ?? '{}');
        if (prog is Map) {
          progress.value = {
            for (final entry in prog.entries)
              if (entry.value is Map)
                entry.key.toString(): Map<String, Object?>.from(
                  entry.value as Map,
                ),
          };
        }
        final mine = jsonDecode(prefs.getString(_mineKey) ?? '{}');
        if (mine is Map) {
          _mine = {
            for (final entry in mine.entries)
              if (entry.value is List)
                entry.key.toString(): List<Object?>.from(entry.value as List),
          };
        }
        Map<String, List<Object?>> listMap(String key) {
          final raw = jsonDecode(prefs.getString(key) ?? '{}');
          if (raw is! Map) return <String, List<Object?>>{};
          return {
            for (final entry in raw.entries)
              if (entry.value is List)
                entry.key.toString(): List<Object?>.from(entry.value as List),
          };
        }

        _chapterCache = listMap(_chapterCacheKey);
        _marks = listMap(_marksKey);
        bookmarks.value = {
          for (final entry in listMap(_bookmarksKey).entries)
            entry.key: [
              for (final item in entry.value)
                if (item is Map) Map<String, Object?>.from(item),
            ],
        };
        final dl = jsonDecode(prefs.getString(_downloadedKey) ?? '[]');
        if (dl is List) {
          downloaded.value = {for (final id in dl) id.toString()};
        }
      } on Object {
        // datos dañados: se empieza de cero
      }
      _loaded = true;
    }();
  }

  bool isSaved(GhostBook book) => saved.value.any((b) => b.id == book.id);

  Future<void> toggleSaved(GhostBook book) async {
    await load();
    final list = List<GhostBook>.of(saved.value);
    if (list.any((b) => b.id == book.id)) {
      list.removeWhere((b) => b.id == book.id);
    } else {
      list.insert(0, book);
    }
    saved.value = List.unmodifiable(list);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _savedKey,
      jsonEncode([for (final b in list) b.toJson()]),
    );
  }

  /// Libros empezados, el último escuchado primero.
  List<GhostBook> get continueListening {
    final entries = progress.value.entries.toList()
      ..sort(
        (a, b) => ((b.value['t'] as num?) ?? 0).compareTo(
          (a.value['t'] as num?) ?? 0,
        ),
      );
    return [
      for (final entry in entries)
        if (entry.value['done'] != true)
          if (GhostBook.fromJson(entry.value['book']) case final book?) book,
    ];
  }

  (int, Duration)? resumeFor(GhostBook book) {
    final entry = progress.value[book.id];
    if (entry == null || entry['done'] == true) return null;
    final chapter = (entry['c'] as num?)?.toInt() ?? 0;
    final seconds = (entry['p'] as num?)?.toInt() ?? 0;
    return (chapter, Duration(seconds: seconds));
  }

  /// 0–1 de cuánto llevás del libro (por capítulos).
  double? fraction(GhostBook book) {
    final entry = progress.value[book.id];
    if (entry == null) return null;
    if (entry['done'] == true) return 1;
    final total = (entry['n'] as num?)?.toInt() ?? 0;
    if (total <= 0) return null;
    final chapter = (entry['c'] as num?)?.toInt() ?? 0;
    return (chapter / total).clamp(0.0, 1.0).toDouble();
  }

  Future<void> saveProgress(
    GhostBook book,
    int chapter,
    Duration position, {
    required int chapterCount,
    Duration? chapterDuration,
  }) async {
    final lastChapter = chapter >= chapterCount - 1;
    final total = chapterDuration?.inSeconds ?? 0;
    final done =
        lastChapter && total > 0 && position.inSeconds >= total - 20;
    final map = Map<String, Map<String, Object?>>.of(progress.value)
      ..[book.id] = <String, Object?>{
        'book': book.toJson(),
        'c': chapter,
        'p': position.inSeconds,
        'n': chapterCount,
        't': DateTime.now().millisecondsSinceEpoch,
        'done': done,
      };
    if (map.length > 120) {
      final oldest = map.entries.reduce(
        (a, b) =>
            ((a.value['t'] as num?) ?? 0) <= ((b.value['t'] as num?) ?? 0)
            ? a
            : b,
      );
      map.remove(oldest.key);
    }
    progress.value = map;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_progressKey, jsonEncode(map));
  }

  // ---- tus libros ----

  Future<Directory> _mineDir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'ghost_audiobooks'));
    await dir.create(recursive: true);
    return dir;
  }

  List<GhostChapter> mineChapters(GhostBook book) => [
    for (final raw in _mine[book.id] ?? const <Object?>[])
      if (GhostChapter.fromJson(book, raw) case final chapter?) chapter,
  ];

  /// Copia los archivos elegidos y arma un libro con ellos (uno por
  /// capítulo, en orden de nombre). Devuelve el libro o null.
  Future<GhostBook?> addMine(List<String> paths, {String? title}) async {
    await load();
    final files = paths.where((path) => File(path).existsSync()).toList()
      ..sort((a, b) => p.basename(a).compareTo(p.basename(b)));
    if (files.isEmpty) return null;
    final id = 'mine-${DateTime.now().millisecondsSinceEpoch}';
    final dir = Directory(p.join((await _mineDir()).path, id));
    await dir.create(recursive: true);
    final names = <String>[];
    for (final source in files) {
      final name = p.basename(source);
      await File(source).copy(p.join(dir.path, name));
      names.add(name);
    }
    String pretty(String file) => p
        .basenameWithoutExtension(file)
        .replaceAll(RegExp(r'[_]+'), ' ')
        .trim();
    final book = GhostBook(
      id: id,
      title: (title?.trim().isNotEmpty ?? false)
          ? title!.trim()
          : names.length == 1
          ? pretty(names.first)
          : pretty(p.basename(p.dirname(files.first))),
      author: 'Tus archivos',
      mine: true,
    );
    _mine = Map<String, List<Object?>>.of(_mine)
      ..[id] = [
        for (var i = 0; i < names.length; i++)
          GhostChapter(
            book: book,
            index: i,
            title: names.length == 1 ? book.title : pretty(names[i]),
            url: 'mine:$id/${names[i]}',
          ).toJson(),
      ];
    // Un solo .m4b: sus capítulos de adentro (si los trae).
    if (names.length == 1) {
      final marks = await ghostReadM4bChapters(p.join(dir.path, names.first));
      if (marks.length > 1) {
        _marks = Map<String, List<Object?>>.of(_marks)
          ..[id] = [
            for (final (start, title) in marks)
              <String, Object?>{'t': start.inMilliseconds, 'title': title},
          ];
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_mineKey, jsonEncode(_mine));
    await prefs.setString(_marksKey, jsonEncode(_marks));
    // Tus libros quedan guardados en Biblioteca de una vez.
    if (!isSaved(book)) await toggleSaved(book);
    return book;
  }

  Future<void> deleteMine(GhostBook book) async {
    if (!book.mine) return;
    await load();
    try {
      final dir = Directory(p.join((await _mineDir()).path, book.id));
      if (await dir.exists()) await dir.delete(recursive: true);
    } on Object {
      // nada
    }
    _mine = Map<String, List<Object?>>.of(_mine)..remove(book.id);
    if (isSaved(book)) await toggleSaved(book);
    progress.value = Map<String, Map<String, Object?>>.of(progress.value)
      ..remove(book.id);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_mineKey, jsonEncode(_mine));
    await prefs.setString(_progressKey, jsonEncode(progress.value));
  }

  /// La dirección que entiende el reproductor.
  Future<String> playableUrl(GhostChapter chapter) async {
    if (!chapter.url.startsWith('mine:')) {
      // Descargado: del teléfono, sin internet.
      final file = await _downloadFile(chapter.book, chapter.index);
      if (await file.exists() && await file.length() > 0) {
        return Uri.file(file.path).toString();
      }
      return chapter.url;
    }
    final relative = chapter.url.substring(5);
    final file = File(p.join((await _mineDir()).path, relative));
    return Uri.file(file.path).toString();
  }

  /// Capítulos de cualquier libro.
  Future<List<GhostChapter>> chaptersFor(GhostBook book) async {
    await load();
    if (book.mine) return mineChapters(book);
    try {
      final chapters = await GhostBookApi.archiveChapters(book);
      if (chapters.isNotEmpty) unawaited(_cacheChapters(book, chapters));
      return chapters;
    } on Object {
      // Sin internet: los capítulos que se guardaron la última vez.
      final cached = [
        for (final raw in _chapterCache[book.id] ?? const <Object?>[])
          if (GhostChapter.fromJson(book, raw) case final chapter?) chapter,
      ];
      if (cached.isNotEmpty) return cached;
      rethrow;
    }
  }

  Future<void> _cacheChapters(GhostBook book, List<GhostChapter> chapters) async {
    _chapterCache = Map<String, List<Object?>>.of(_chapterCache)
      ..[book.id] = [for (final c in chapters) c.toJson()];
    if (_chapterCache.length > 80) {
      _chapterCache.remove(_chapterCache.keys.first);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_chapterCacheKey, jsonEncode(_chapterCache));
  }

  // ---- marcadores ----

  List<Map<String, Object?>> bookmarksFor(GhostBook book) =>
      bookmarks.value[book.id] ?? const <Map<String, Object?>>[];

  Future<void> addBookmark(GhostBook book, int chapter, Duration at) async {
    await load();
    final list = List<Map<String, Object?>>.of(bookmarksFor(book))
      ..add(<String, Object?>{
        'c': chapter,
        'p': at.inSeconds,
        't': DateTime.now().millisecondsSinceEpoch,
      })
      ..sort((a, b) {
        final byChapter = ((a['c'] as num?) ?? 0).compareTo(
          (b['c'] as num?) ?? 0,
        );
        if (byChapter != 0) return byChapter;
        return ((a['p'] as num?) ?? 0).compareTo((b['p'] as num?) ?? 0);
      });
    await _saveBookmarks(book, list);
  }

  Future<void> removeBookmark(GhostBook book, Map<String, Object?> mark) async {
    final list = List<Map<String, Object?>>.of(bookmarksFor(book))
      ..removeWhere((m) => m['t'] == mark['t']);
    await _saveBookmarks(book, list);
  }

  Future<void> _saveBookmarks(
    GhostBook book,
    List<Map<String, Object?>> list,
  ) async {
    final map = Map<String, List<Map<String, Object?>>>.of(bookmarks.value);
    if (list.isEmpty) {
      map.remove(book.id);
    } else {
      map[book.id] = list;
    }
    bookmarks.value = map;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_bookmarksKey, jsonEncode(map));
  }

  // ---- capítulos de adentro de un .m4b ----

  /// [(inicio, título)] de un libro tuyo de un solo archivo.
  List<(Duration, String)> marksFor(GhostBook book) => [
    for (final raw in _marks[book.id] ?? const <Object?>[])
      if (raw is Map)
        (
          Duration(milliseconds: (raw['t'] as num?)?.toInt() ?? 0),
          raw['title']?.toString() ?? '',
        ),
  ];

  // ---- descargas ----

  Future<File> _downloadFile(GhostBook book, int index) async {
    final base = await _mineDir();
    return File(p.join(base.path, 'dl', book.id, '$index.mp3'));
  }

  bool isDownloaded(GhostBook book) => downloaded.value.contains(book.id);

  /// Baja todos los capítulos para escucharlos sin internet.
  Future<void> downloadBook(GhostBook book, List<GhostChapter> chapters) async {
    await load();
    if (book.mine || chapters.isEmpty) return;
    if (downloading.value.containsKey(book.id)) return;
    void setProgress(double? value) {
      final map = Map<String, double>.of(downloading.value);
      if (value == null) {
        map.remove(book.id);
      } else {
        map[book.id] = value;
      }
      downloading.value = map;
    }

    setProgress(0);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      for (var i = 0; i < chapters.length; i++) {
        final target = await _downloadFile(book, chapters[i].index);
        if (await target.exists() && await target.length() > 0) {
          setProgress((i + 1) / chapters.length);
          continue;
        }
        await target.parent.create(recursive: true);
        final part = File('${target.path}.part');
        final request = await client.getUrl(Uri.parse(chapters[i].url));
        request.headers.set(HttpHeaders.userAgentHeader, 'GhostMusic/1.6');
        final response = await request.close();
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw HttpException('HTTP ${response.statusCode}');
        }
        final sink = part.openWrite();
        try {
          await response.pipe(sink);
        } finally {
          await sink.close().catchError((Object _) {});
        }
        await part.rename(target.path);
        setProgress((i + 1) / chapters.length);
      }
      await _cacheChapters(book, chapters);
      downloaded.value = {...downloaded.value, book.id};
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_downloadedKey, jsonEncode(downloaded.value.toList()));
      // Un libro descargado queda en tu Biblioteca.
      if (!isSaved(book)) await toggleSaved(book);
    } finally {
      client.close(force: true);
      setProgress(null);
    }
  }

  Future<void> removeDownload(GhostBook book) async {
    await load();
    try {
      final dir = Directory(p.join((await _mineDir()).path, 'dl', book.id));
      if (await dir.exists()) await dir.delete(recursive: true);
    } on Object {
      // nada
    }
    downloaded.value = {...downloaded.value}..remove(book.id);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_downloadedKey, jsonEncode(downloaded.value.toList()));
  }
}

// ---------------------------------------------------------- reproducir ----

/// Sigue el capítulo y el minuto del libro que suena.
class _GhostBookTracker {
  static Timer? _timer;
  static GhostBook? _book;
  static List<GhostChapter> _chapters = const <GhostChapter>[];

  static void start(
    ProviderContainer container,
    GhostBook book,
    List<GhostChapter> chapters,
  ) {
    _timer?.cancel();
    _book = book;
    _chapters = chapters;
    _timer = Timer.periodic(const Duration(seconds: 8), (_) {
      final current = _book;
      if (current == null) return;
      final PlayerSnapshot? snapshot = container
          .read(playerControllerProvider)
          .value;
      final parts =
          ghostBookTrackParts(snapshot?.trackId) ??
          ghostBookTrackParts(snapshot?.sourceUrl);
      if (snapshot == null || parts == null || parts.$1 != current.id) {
        _timer?.cancel();
        _timer = null;
        _book = null;
        return;
      }
      if (snapshot.status != PlayerStatus.playing) return;
      final index = parts.$2;
      unawaited(
        GhostBookStore.instance.saveProgress(
          current,
          index,
          snapshot.position,
          chapterCount: _chapters.length,
          chapterDuration:
              snapshot.duration ??
              (index < _chapters.length ? _chapters[index].duration : null),
        ),
      );
    });
  }
}

/// Pone un libro en el reproductor: todos los capítulos en la cola,
/// empezando en [startIndex] (o donde te quedaste).
Future<void> ghostPlayBook(
  BuildContext context,
  WidgetRef ref,
  GhostBook book,
  List<GhostChapter> chapters, {
  int? startIndex,
  Duration? at,
}) async {
  if (chapters.isEmpty) return;
  unawaited(HapticFeedback.selectionClick());
  final container = ProviderScope.containerOf(context, listen: false);
  final store = GhostBookStore.instance;
  await store.load();
  final resume = startIndex == null ? store.resumeFor(book) : null;
  final index = (startIndex ?? resume?.$1 ?? 0).clamp(0, chapters.length - 1);
  final seekTo =
      at ??
      (resume != null && resume.$1 == index && resume.$2.inSeconds > 5
          ? resume.$2
          : null);
  final notifier = ref.read(playerControllerProvider.notifier);
  try {
    final tracks = <TrackInfo>[
      for (final chapter in chapters)
        chapter.toTrack(await store.playableUrl(chapter)),
    ];
    await notifier.playRemote(
      tracks[index],
      queue: tracks,
      queueSourceId: '$kGhostBookPrefix${book.id}',
    );
    unawaited(
      store.saveProgress(
        book,
        index,
        seekTo ?? Duration.zero,
        chapterCount: chapters.length,
        chapterDuration: chapters[index].duration,
      ),
    );
    _GhostBookTracker.start(container, book, chapters);
    if (seekTo != null) {
      // Esperar a que cargue para saltar a donde te quedaste.
      for (var i = 0; i < 25; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        final snap = container.read(playerControllerProvider).value;
        if (snap != null && snap.status == PlayerStatus.playing) {
          await notifier.seek(seekTo);
          break;
        }
      }
    }
  } on Object {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('No se pudo reproducir el audiolibro.')),
      );
    }
  }
}

/// Seguir un libro donde te quedaste (busca sus capítulos).
Future<void> ghostResumeBook(
  BuildContext context,
  WidgetRef ref,
  GhostBook book,
) async {
  try {
    final chapters = await GhostBookStore.instance.chaptersFor(book);
    if (!context.mounted) return;
    if (chapters.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Este libro no tiene capítulos.')),
      );
      return;
    }
    await ghostPlayBook(context, ref, book, chapters);
  } on Object {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('No se pudo abrir el libro. Revisá tu internet.'),
        ),
      );
    }
  }
}

/// Elegir tus archivos (.m4b o MP3) y armar un libro.
Future<void> ghostAddMyAudiobook(BuildContext context) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final files = await FilePicker.pickFiles(type: FileType.audio);
    final paths = [
      for (final file in files)
        if (file.path != null && file.path!.isNotEmpty) file.path!,
    ];
    if (paths.isEmpty) return;
    messenger?.showSnackBar(
      const SnackBar(content: Text('Agregando tu audiolibro…')),
    );
    final book = await GhostBookStore.instance.addMine(paths);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            book == null
                ? 'No se pudo agregar.'
                : '"${book.title}" quedó en Audiolibros y en Biblioteca.',
          ),
        ),
      );
    if (book != null && context.mounted) ghostOpenBook(context, book);
  } on Object catch (error) {
    messenger?.showSnackBar(
      SnackBar(content: Text('No se pudo agregar: $error')),
    );
  }
}

void ghostOpenBook(BuildContext context, GhostBook book) {
  unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => GhostBookPage(book: book)),
    ),
  );
}

/// Capítulos de adentro de un .m4b (lista "chpl" que ponen casi todos los
/// programas que arman audiolibros). Lee solo la parte de datos del archivo,
/// no el audio. Si no trae, devuelve una lista vacía.
Future<List<(Duration, String)>> ghostReadM4bChapters(String path) async {
  RandomAccessFile? file;
  try {
    file = await File(path).open();
    final length = await file.length();
    int u32(List<int> b, int o) =>
        (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
    // Buscar "moov" entre las cajas de arriba.
    var offset = 0;
    List<int>? moov;
    while (offset + 8 <= length) {
      await file.setPosition(offset);
      final head = await file.read(16);
      if (head.length < 8) break;
      var size = u32(head, 0);
      final type = String.fromCharCodes(head.sublist(4, 8));
      var headerSize = 8;
      if (size == 1 && head.length >= 16) {
        size = (u32(head, 8) << 32) | u32(head, 12);
        headerSize = 16;
      } else if (size == 0) {
        size = length - offset;
      }
      if (size < headerSize) break;
      if (type == 'moov') {
        if (size > 64 * 1024 * 1024) return const [];
        await file.setPosition(offset + headerSize);
        moov = await file.read(size - headerSize);
        break;
      }
      offset += size;
    }
    if (moov == null) return const [];
    // moov → udta → chpl
    List<int>? child(List<int> data, String wanted) {
      var o = 0;
      while (o + 8 <= data.length) {
        final size = u32(data, o);
        final type = String.fromCharCodes(data.sublist(o + 4, o + 8));
        if (size < 8 || o + size > data.length) return null;
        if (type == wanted) return data.sublist(o + 8, o + size);
        o += size;
      }
      return null;
    }

    final udta = child(moov, 'udta');
    final chpl = udta == null ? null : child(udta, 'chpl');
    if (chpl == null || chpl.length < 5) return const [];
    final version = chpl[0];
    var o = 4 + (version == 1 ? 4 : 0);
    if (o >= chpl.length) return const [];
    final count = chpl[o];
    o += 1;
    final marks = <(Duration, String)>[];
    for (var i = 0; i < count; i++) {
      if (o + 9 > chpl.length) break;
      var ticks = 0;
      for (var k = 0; k < 8; k++) {
        ticks = (ticks << 8) | chpl[o + k];
      }
      o += 8;
      final len = chpl[o];
      o += 1;
      if (o + len > chpl.length) break;
      final title = utf8
          .decode(chpl.sublist(o, o + len), allowMalformed: true)
          .trim();
      o += len;
      // 100 nanosegundos por unidad.
      marks.add((
        Duration(microseconds: ticks ~/ 10),
        title.isEmpty ? 'Capítulo ${i + 1}' : title,
      ));
    }
    return marks;
  } on Object {
    return const [];
  } finally {
    await file?.close();
  }
}

String _clock(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '${d.inMinutes}:$s';
}

String _formatLength(Duration? d) {
  if (d == null) return '';
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  return h > 0 ? '$h h $m min' : '${d.inMinutes} min';
}

// ---------------------------------------------------------------- vistas ----

class GhostBookCover extends StatelessWidget {
  const GhostBookCover({
    required this.book,
    this.width = 96,
    super.key,
  });

  final GhostBook book;
  final double width;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final height = width * 1.35;
    final placeholder = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.primary.withValues(alpha: 0.55),
            colors.primary.withValues(alpha: 0.18),
          ],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.all(width * 0.09),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              book.mine ? Icons.folder_special_rounded : Icons.menu_book_rounded,
              color: Colors.white,
              size: width * 0.24,
            ),
            const Spacer(),
            Text(
              book.title,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: width * 0.12,
                height: 1.1,
              ),
            ),
          ],
        ),
      ),
    );
    final cover = book.cover;
    return ClipRRect(
      borderRadius: BorderRadius.circular(width * 0.08),
      child: SizedBox(
        width: width,
        height: height,
        child: cover == null || cover.isEmpty
            ? placeholder
            : Image.network(
                cover,
                fit: BoxFit.cover,
                cacheWidth: (width * 3).round(),
                errorBuilder: (_, _, _) => placeholder,
                loadingBuilder: (context, child, progress) =>
                    progress == null ? child : placeholder,
              ),
      ),
    );
  }
}

/// Fila horizontal de libros (Inicio, Biblioteca, tus libros).
class GhostBookStrip extends StatelessWidget {
  const GhostBookStrip({required this.books, this.onMore, super.key});

  final List<GhostBook> books;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    const width = 104.0;
    return SizedBox(
      height: width * 1.35 + 46,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: books.length + (onMore == null ? 0 : 1),
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          if (index >= books.length) {
            return GhostSeeMoreTile(onTap: onMore!, size: width);
          }
          final book = books[index];
          return SizedBox(
            width: width,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => ghostOpenBook(context, book),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ValueListenableBuilder<Map<String, Map<String, Object?>>>(
                    valueListenable: GhostBookStore.instance.progress,
                    builder: (context, _, _) {
                      final f = GhostBookStore.instance.fraction(book);
                      return Stack(
                        children: [
                          GhostBookCover(book: book, width: width),
                          if (f != null)
                            Positioned(
                              left: 6,
                              right: 6,
                              bottom: 6,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(3),
                                child: LinearProgressIndicator(
                                  value: f == 0 ? 0.02 : f,
                                  minHeight: 4,
                                  backgroundColor: Colors.black38,
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 6),
                  Text(
                    book.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _BookTitle extends StatelessWidget {
  const _BookTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
        ),
      ),
    );
  }
}

/// Pestaña "Audiolibros" dentro de Radio y Podcasts.
class GhostAudiobooksView extends ConsumerStatefulWidget {
  const GhostAudiobooksView({super.key});

  @override
  ConsumerState<GhostAudiobooksView> createState() =>
      _GhostAudiobooksViewState();
}

class _GhostAudiobooksViewState extends ConsumerState<GhostAudiobooksView>
    with AutomaticKeepAliveClientMixin {
  final _searchController = TextEditingController();
  Timer? _debounce;
  String _query = '';
  Future<List<GhostBook>>? _results;
  static Future<List<GhostBook>>? _popular;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(GhostBookStore.instance.load());
    _popular ??= GhostBookApi.popular().catchError(
      (Object _) => const <GhostBook>[],
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearch(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), () {
      if (!mounted) return;
      setState(() {
        _query = value.trim();
        _results = _query.isEmpty ? null : GhostBookApi.search(_query);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TextField(
              controller: _searchController,
              onChanged: _onSearch,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Buscar libro o autor',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _results != null
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _searchController.clear();
                          setState(() {
                            _query = '';
                            _results = null;
                          });
                        },
                      )
                    : null,
                filled: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(18),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: OutlinedButton.icon(
              onPressed: () => unawaited(ghostAddMyAudiobook(context)),
              icon: const Icon(Icons.library_add_rounded),
              label: const Text('Agregar mi audiolibro (.m4b o MP3)'),
            ),
          ),
        ),
        if (_results != null) ...[
          SliverToBoxAdapter(child: _BookTitle('Resultados para "$_query"')),
          _BookListSliver(future: _results!),
        ] else ...[
          SliverToBoxAdapter(
            child: ValueListenableBuilder<Map<String, Map<String, Object?>>>(
              valueListenable: GhostBookStore.instance.progress,
              builder: (context, _, _) {
                final books = GhostBookStore.instance.continueListening;
                if (books.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _BookTitle('Seguir escuchando'),
                    GhostBookStrip(books: books.take(10).toList()),
                  ],
                );
              },
            ),
          ),
          SliverToBoxAdapter(
            child: ValueListenableBuilder<List<GhostBook>>(
              valueListenable: GhostBookStore.instance.saved,
              builder: (context, books, _) {
                if (books.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _BookTitle('En tu Biblioteca'),
                    GhostBookStrip(books: books),
                  ],
                );
              },
            ),
          ),
          const SliverToBoxAdapter(child: _BookTitle('Populares en español')),
          _BookListSliver(future: _popular!),
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(18, 14, 18, 0),
              child: Text(
                'Libros libres de LibriVox (dominio público), leídos por '
                'voluntarios.',
                style: TextStyle(fontSize: 12, color: Colors.white54),
              ),
            ),
          ),
        ],
        SliverToBoxAdapter(
          child: SizedBox(height: 120 + MediaQuery.paddingOf(context).bottom),
        ),
      ],
    );
  }
}

class _BookListSliver extends StatelessWidget {
  const _BookListSliver({required this.future});
  final Future<List<GhostBook>> future;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<GhostBook>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
          );
        }
        final books = snapshot.data ?? const <GhostBook>[];
        if (snapshot.hasError || books.isEmpty) {
          return SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Text(
                snapshot.hasError
                    ? 'No se pudieron cargar los audiolibros. Revisá tu internet.'
                    : 'No se encontraron audiolibros.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return SliverList.builder(
          itemCount: books.length,
          itemBuilder: (context, index) {
            final book = books[index];
            return ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 6,
              ),
              leading: GhostBookCover(book: book, width: 44),
              title: Text(
                book.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                book.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => ghostOpenBook(context, book),
            );
          },
        );
      },
    );
  }
}

/// La página de un libro: portada, guardar, seguir y capítulos.
class GhostBookPage extends ConsumerStatefulWidget {
  const GhostBookPage({required this.book, super.key});
  final GhostBook book;

  @override
  ConsumerState<GhostBookPage> createState() => _GhostBookPageState();
}

class _GhostBookPageState extends ConsumerState<GhostBookPage> {
  late Future<List<GhostChapter>> _chapters = GhostBookStore.instance
      .chaptersFor(widget.book);

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final theme = Theme.of(context);
    final snapshot = ref.watch(playerControllerProvider).value;
    final playingParts =
        ghostBookTrackParts(snapshot?.trackId) ??
        ghostBookTrackParts(snapshot?.sourceUrl);
    final thisBookPlaying = playingParts != null && playingParts.$1 == book.id;
    // Un .m4b tuyo con capítulos de adentro.
    final inner = book.mine
        ? GhostBookStore.instance.marksFor(book)
        : const <(Duration, String)>[];
    return Scaffold(
      body: FutureBuilder<List<GhostChapter>>(
        future: _chapters,
        builder: (context, chaptersSnap) {
          final chapters = chaptersSnap.data ?? const <GhostChapter>[];
          final loading =
              chaptersSnap.connectionState != ConnectionState.done;
          final total = chapters.fold<int>(
            0,
            (sum, c) => sum + (c.duration?.inSeconds ?? 0),
          );
          return CustomScrollView(
            slivers: [
              SliverAppBar(
                pinned: true,
                title: Text(book.title),
                actions: [
                  if (book.mine)
                    IconButton(
                      tooltip: 'Borrar este libro',
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (dialogContext) => AlertDialog(
                            title: const Text('¿Borrar este audiolibro?'),
                            content: const Text(
                              'Se borran los archivos que copiaste a la app.',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () =>
                                    Navigator.of(dialogContext).pop(false),
                                child: const Text('Cancelar'),
                              ),
                              FilledButton(
                                onPressed: () =>
                                    Navigator.of(dialogContext).pop(true),
                                child: const Text('Borrar'),
                              ),
                            ],
                          ),
                        );
                        if (ok != true) return;
                        await GhostBookStore.instance.deleteMine(book);
                        if (context.mounted) Navigator.of(context).pop();
                      },
                    ),
                ],
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GhostBookCover(book: book, width: 120),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              book.title,
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              book.author,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (!loading && chapters.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                [
                                  '${chapters.length} capítulos',
                                  if (total > 0)
                                    _formatLength(Duration(seconds: total)),
                                ].join(' · '),
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                            const SizedBox(height: 12),
                            ValueListenableBuilder<List<GhostBook>>(
                              valueListenable: GhostBookStore.instance.saved,
                              builder: (context, _, _) {
                                final isSaved = GhostBookStore.instance
                                    .isSaved(book);
                                return isSaved
                                    ? OutlinedButton.icon(
                                        onPressed: () => GhostBookStore
                                            .instance
                                            .toggleSaved(book),
                                        icon: const Icon(Icons.check_rounded),
                                        label: const Text('En tu Biblioteca'),
                                      )
                                    : FilledButton.tonalIcon(
                                        onPressed: () => GhostBookStore
                                            .instance
                                            .toggleSaved(book),
                                        icon: const Icon(
                                          Icons.library_add_rounded,
                                        ),
                                        label: const Text(
                                          'Guardar en Biblioteca',
                                        ),
                                      );
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: ValueListenableBuilder<
                    Map<String, Map<String, Object?>>
                  >(
                    valueListenable: GhostBookStore.instance.progress,
                    builder: (context, _, _) {
                      final resume = GhostBookStore.instance.resumeFor(book);
                      return FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(50),
                        ),
                        onPressed: loading || chapters.isEmpty
                            ? null
                            : () => unawaited(
                                ghostPlayBook(context, ref, book, chapters),
                              ),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: Text(
                          resume != null
                              ? 'Seguir · capítulo ${resume.$1 + 1}'
                                    '${resume.$2.inMinutes > 0 ? ', min ${resume.$2.inMinutes}' : ''}'
                              : 'Empezar a escuchar',
                        ),
                      );
                    },
                  ),
                ),
              ),
              if (thisBookPlaying)
                SliverToBoxAdapter(
                  child: _BookControls(snapshot: snapshot!, book: book),
                ),
              // Descargar para escuchar sin internet.
              if (!book.mine && !loading && chapters.isNotEmpty)
                SliverToBoxAdapter(child: _BookDownloadRow(book: book, chapters: chapters)),
              // Marcadores.
              SliverToBoxAdapter(
                child: ValueListenableBuilder<
                  Map<String, List<Map<String, Object?>>>
                >(
                  valueListenable: GhostBookStore.instance.bookmarks,
                  builder: (context, _, _) {
                    final marks = GhostBookStore.instance.bookmarksFor(book);
                    if (marks.isEmpty || chapters.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const _BookTitle('Marcadores'),
                        for (final mark in marks)
                          ListTile(
                            leading: const Icon(Icons.bookmark_rounded),
                            title: Text(
                              () {
                                final c = (mark['c'] as num?)?.toInt() ?? 0;
                                final name = c < chapters.length
                                    ? chapters[c].title
                                    : 'Capítulo ${c + 1}';
                                return name;
                              }(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              _clock(
                                Duration(
                                  seconds: (mark['p'] as num?)?.toInt() ?? 0,
                                ),
                              ),
                            ),
                            trailing: IconButton(
                              tooltip: 'Quitar marcador',
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () => GhostBookStore.instance
                                  .removeBookmark(book, mark),
                            ),
                            onTap: () {
                              final c = ((mark['c'] as num?)?.toInt() ?? 0)
                                  .clamp(0, chapters.length - 1);
                              unawaited(
                                ghostPlayBook(
                                  context,
                                  ref,
                                  book,
                                  chapters,
                                  startIndex: c,
                                  at: Duration(
                                    seconds: (mark['p'] as num?)?.toInt() ?? 0,
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    );
                  },
                ),
              ),
              const SliverToBoxAdapter(child: _BookTitle('Capítulos')),
              if (loading)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(40),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                )
              else if (chaptersSnap.hasError || chapters.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      children: [
                        Text(
                          chaptersSnap.hasError
                              ? 'No se pudieron cargar los capítulos.'
                              : 'Este libro no tiene capítulos.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: () => setState(() {
                            _chapters = GhostBookStore.instance.chaptersFor(
                              book,
                            );
                          }),
                          child: const Text('Reintentar'),
                        ),
                      ],
                    ),
                  ),
                )
              else if (inner.isNotEmpty && chapters.length == 1)
                SliverList.builder(
                  itemCount: inner.length,
                  itemBuilder: (context, index) {
                    final (start, title) = inner[index];
                    final end = index + 1 < inner.length
                        ? inner[index + 1].$1
                        : null;
                    final position = snapshot?.position ?? Duration.zero;
                    final current =
                        thisBookPlaying &&
                        position >= start &&
                        (end == null || position < end);
                    return ListTile(
                      leading: SizedBox(
                        width: 32,
                        child: Center(
                          child: current
                              ? Icon(
                                  Icons.graphic_eq_rounded,
                                  color: theme.colorScheme.primary,
                                )
                              : Text(
                                  '${index + 1}',
                                  style: theme.textTheme.titleMedium,
                                ),
                        ),
                      ),
                      title: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: current ? theme.colorScheme.primary : null,
                        ),
                      ),
                      subtitle: Text(_clock(start)),
                      onTap: () {
                        if (thisBookPlaying) {
                          unawaited(
                            ref
                                .read(playerControllerProvider.notifier)
                                .seek(start),
                          );
                          return;
                        }
                        unawaited(
                          ghostPlayBook(
                            context,
                            ref,
                            book,
                            chapters,
                            startIndex: 0,
                            at: start == Duration.zero
                                ? const Duration(milliseconds: 1)
                                : start,
                          ),
                        );
                      },
                    );
                  },
                )
              else
                SliverList.builder(
                  itemCount: chapters.length,
                  itemBuilder: (context, index) {
                    final chapter = chapters[index];
                    final current =
                        playingParts != null &&
                        playingParts.$1 == book.id &&
                        playingParts.$2 == index;
                    return ListTile(
                      leading: SizedBox(
                        width: 32,
                        child: Center(
                          child: current
                              ? Icon(
                                  Icons.graphic_eq_rounded,
                                  color: theme.colorScheme.primary,
                                )
                              : Text(
                                  '${index + 1}',
                                  style: theme.textTheme.titleMedium,
                                ),
                        ),
                      ),
                      title: Text(
                        chapter.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: current ? theme.colorScheme.primary : null,
                        ),
                      ),
                      subtitle: chapter.duration == null
                          ? null
                          : Text(_formatLength(chapter.duration)),
                      onTap: () => unawaited(
                        ghostPlayBook(
                          context,
                          ref,
                          book,
                          chapters,
                          startIndex: index,
                        ),
                      ),
                    );
                  },
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 140)),
            ],
          );
        },
      ),
    );
  }
}

/// Controles del libro que suena: atrás 15 s, pausa, adelante 30 s,
/// velocidad y temporizador para dormir.
class _BookControls extends ConsumerWidget {
  const _BookControls({required this.snapshot, required this.book});
  final PlayerSnapshot snapshot;
  final GhostBook book;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final notifier = ref.read(playerControllerProvider.notifier);
    final playing = snapshot.status == PlayerStatus.playing;
    void jump(int seconds) {
      unawaited(HapticFeedback.selectionClick());
      final duration = snapshot.duration;
      var target = snapshot.position + Duration(seconds: seconds);
      if (target < Duration.zero) target = Duration.zero;
      if (duration != null && target > duration) target = duration;
      unawaited(notifier.seek(target));
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.primary.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _SkipButton(
                icon: Icons.replay_rounded,
                label: '15',
                onTap: () => jump(-15),
              ),
              IconButton.filled(
                iconSize: 34,
                onPressed: () => unawaited(notifier.togglePlayPause()),
                icon: Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                ),
              ),
              _SkipButton(
                icon: Icons.refresh_rounded,
                label: '30',
                onTap: () => jump(30),
              ),
              const GhostSpeedButton(compact: true),
              IconButton(
                tooltip: 'Agregar marcador',
                icon: const Icon(Icons.bookmark_add_outlined),
                onPressed: () {
                  final parts =
                      ghostBookTrackParts(snapshot.trackId) ??
                      ghostBookTrackParts(snapshot.sourceUrl);
                  if (parts == null) return;
                  unawaited(HapticFeedback.mediumImpact());
                  unawaited(
                    GhostBookStore.instance.addBookmark(
                      book,
                      parts.$2,
                      snapshot.position,
                    ),
                  );
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(
                      duration: const Duration(seconds: 2),
                      content: Text(
                        'Marcador en ${_clock(snapshot.position)}',
                      ),
                    ),
                  );
                },
              ),
              IconButton(
                tooltip: 'Temporizador para dormir',
                onPressed: () => unawaited(showGhostSleepTimer(context)),
                icon: const Icon(Icons.bedtime_outlined),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SkipButton extends StatelessWidget {
  const _SkipButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: label == '15' ? 'Atrás 15 segundos' : 'Adelante 30 segundos',
      onPressed: onTap,
      icon: SizedBox(
        width: 32,
        height: 32,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(icon, size: 32),
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Audiolibros" en Inicio, abajo de Podcasts.
class GhostAudiobooksHomeShelf extends StatefulWidget {
  const GhostAudiobooksHomeShelf({required this.header, super.key});

  /// El encabezado ("Audiolibros · Ver más") lo pone quien lo usa.
  final Widget header;

  @override
  State<GhostAudiobooksHomeShelf> createState() =>
      _GhostAudiobooksHomeShelfState();
}

class _GhostAudiobooksHomeShelfState extends State<GhostAudiobooksHomeShelf> {
  static Future<List<GhostBook>>? _popular;

  @override
  void initState() {
    super.initState();
    unawaited(GhostBookStore.instance.load());
    _popular ??= GhostBookApi.popular().catchError(
      (Object _) => const <GhostBook>[],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        widget.header,
        ValueListenableBuilder<Map<String, Map<String, Object?>>>(
          valueListenable: GhostBookStore.instance.progress,
          builder: (context, _, _) => ValueListenableBuilder<List<GhostBook>>(
            valueListenable: GhostBookStore.instance.saved,
            builder: (context, saved, _) {
              return FutureBuilder<List<GhostBook>>(
                future: _popular,
                builder: (context, snapshot) {
                  final seen = <String>{};
                  final books = <GhostBook>[
                    for (final book in [
                      ...GhostBookStore.instance.continueListening,
                      ...saved,
                      ...?snapshot.data,
                    ])
                      if (seen.add(book.id)) book,
                  ].take(7).toList();
                  if (books.isEmpty) {
                    return snapshot.connectionState == ConnectionState.done
                        ? const SizedBox.shrink()
                        : const SizedBox(
                            height: 150,
                            child: Center(child: CircularProgressIndicator()),
                          );
                  }
                  return GhostBookStrip(
                    books: books,
                    onMore: () => ghostOpenAudiobooksTab(context),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Lo pone Radio y Podcasts (para abrir su pestaña de Audiolibros sin que
/// este archivo dependa de la página).
void Function(BuildContext context) ghostOpenAudiobooksTab = (context) {};

/// "Tus audiolibros" en Biblioteca (solo si guardaste alguno).
class GhostAudiobookLibraryShelf extends StatefulWidget {
  const GhostAudiobookLibraryShelf({super.key});

  @override
  State<GhostAudiobookLibraryShelf> createState() =>
      _GhostAudiobookLibraryShelfState();
}

class _GhostAudiobookLibraryShelfState
    extends State<GhostAudiobookLibraryShelf> {
  @override
  void initState() {
    super.initState();
    unawaited(GhostBookStore.instance.load());
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<GhostBook>>(
      valueListenable: GhostBookStore.instance.saved,
      builder: (context, books, _) {
        if (books.isEmpty) return const SizedBox.shrink();
        final theme = Theme.of(context);
        return Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 4, 8, 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.menu_book_rounded,
                      size: 22,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Tus audiolibros',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => ghostOpenAudiobooksTab(context),
                      child: const Text('Ver más'),
                    ),
                  ],
                ),
              ),
              GhostBookStrip(books: books),
            ],
          ),
        );
      },
    );
  }
}

/// "Descargar" / bajando / "Descargado" de un libro.
class _BookDownloadRow extends StatelessWidget {
  const _BookDownloadRow({required this.book, required this.chapters});

  final GhostBook book;
  final List<GhostChapter> chapters;

  @override
  Widget build(BuildContext context) {
    final store = GhostBookStore.instance;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: ValueListenableBuilder<Map<String, double>>(
        valueListenable: store.downloading,
        builder: (context, progress, _) =>
            ValueListenableBuilder<Set<String>>(
              valueListenable: store.downloaded,
              builder: (context, _, _) {
                final value = progress[book.id];
                if (value != null) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Descargando… ${(value * 100).round()} %',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: value == 0 ? null : value,
                          minHeight: 4,
                        ),
                      ),
                    ],
                  );
                }
                if (store.isDownloaded(book)) {
                  return OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                    ),
                    onPressed: () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (dialogContext) => AlertDialog(
                          title: const Text('¿Quitar la descarga?'),
                          content: const Text(
                            'El libro se queda en tu Biblioteca, pero ya no '
                            'se podrá escuchar sin internet.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(false),
                              child: const Text('Cancelar'),
                            ),
                            FilledButton(
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(true),
                              child: const Text('Quitar'),
                            ),
                          ],
                        ),
                      );
                      if (ok == true) await store.removeDownload(book);
                    },
                    icon: const Icon(Icons.download_done_rounded),
                    label: const Text('Descargado · sin internet'),
                  );
                }
                return OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                  ),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.maybeOf(context);
                    try {
                      await store.downloadBook(book, chapters);
                      messenger?.showSnackBar(
                        SnackBar(
                          content: Text(
                            '"${book.title}" se puede escuchar sin internet.',
                          ),
                        ),
                      );
                    } on Object {
                      messenger?.showSnackBar(
                        const SnackBar(
                          content: Text(
                            'No se pudo terminar la descarga. Probá otra vez '
                            '(lo ya bajado no se repite).',
                          ),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.download_rounded),
                  label: Text('Descargar (${chapters.length} capítulos)'),
                );
              },
            ),
      ),
    );
  }
}
