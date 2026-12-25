// Saber si dos canciones son la misma aunque vengan de lugares distintos
// (Me gusta, una playlist, una descarga o un archivo de tu carpeta), y
// quedarse con la de mejor calidad. Código propio de GhostMusic.

import '../music/domain/entities/local_track.dart';

const Map<String, String> _plain = {
  'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a', 'ã': 'a', 'å': 'a',
  'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
  'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
  'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'õ': 'o', 'ø': 'o',
  'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
  'ñ': 'n', 'ç': 'c',
};

// Lo que va entre paréntesis y no cambia la canción. "Remix", "en vivo" o
// "acústico" sí la cambian, así que no están aquí.
final RegExp _decoration = RegExp(
  r'[\(\[][^\)\]]*\b(?:official|oficial|audio|video|videoclip|lyrics?|letra|'
  r'visuali[sz]er|explicit|hd|hq|4k|feat|ft|featuring|con|with|prod)\b'
  r'[^\)\]]*[\)\]]',
);
final RegExp _version = RegExp(
  r'\b(?:remix|mix|live|vivo|acoustic|acustic[ao]|instrumental|karaoke|'
  r'slowed|sped|speed|reverb|cover|edit|version|demo|remaster(?:ed)?|'
  r'extended|unplugged)\b',
);
final RegExp _featTail = RegExp(r'\s+(?:feat|ft|featuring)\.?\s.*$');
final RegExp _symbols = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
final RegExp _artistSplit = RegExp(
  r'\s*(?:,|&|;|/|\sfeat\.?\s|\sft\.?\s|\sfeaturing\s|\sx\s|\scon\s|\sy\s|\sand\s)\s*',
  caseSensitive: false,
);

String _flat(String value) {
  final buffer = StringBuffer();
  for (final rune in value.toLowerCase().runes) {
    final ch = String.fromCharCode(rune);
    buffer.write(_plain[ch] ?? ch);
  }
  return buffer.toString();
}

String _title(String value) {
  var text = _flat(value).replaceAllMapped(
    _decoration,
    // "(Official Live Video)" sigue siendo otra versión.
    (match) => _version.hasMatch(match[0]!) ? match[0]! : ' ',
  );
  text = text.replaceAll(_featTail, ' ');
  return text.replaceAll(_symbols, ' ').trim();
}

Set<String> _artists(Iterable<String> values) => {
  for (final value in values)
    for (final part in value.split(_artistSplit))
      if (_flat(part)
              .replaceAll(RegExp(r'\s*-\s*topic$'), '')
              .replaceAll(_symbols, '')
          case final name when name.isNotEmpty)
        name,
};

/// En Android la dirección de un archivo no dice de qué tipo es
/// ("content://…"): aquí se anota al leer tu música.
final Map<String, int> ghostContentQuality = <String, int>{};

/// 3 = sin pérdida (FLAC, WAV…), 2 = AAC/ALAC, 1 = MP3, Opus y lo demás,
/// 0 = no está en el equipo.
int ghostFileQuality(LocalTrack track) {
  final path = track.filePath.trim();
  if (path.isEmpty) return 0;
  return ghostContentQuality[path] ?? ghostNameQuality(path);
}

int ghostNameQuality(String name) {
  final path = name.trim().toLowerCase();
  final dot = path.lastIndexOf('.');
  final extension = dot < 0 ? '' : path.substring(dot + 1).split('?').first;
  return switch (extension) {
    'flac' || 'wav' || 'wave' || 'aif' || 'aiff' || 'alac' || 'ape' ||
    'dsf' || 'dff' || 'wv' => 3,
    'm4a' || 'aac' || 'mp4' => 2,
    _ => 1,
  };
}

class _Known<T> {
  _Known(this.value, this.artists, this.duration);

  T value;
  final Set<String> artists;
  final Duration? duration;
}

/// Grupos de "la misma canción": mismo nombre, un artista en común y casi la
/// misma duración.
class GhostSongGroups<T> {
  final Map<String, List<_Known<T>>> _byTitle = {};

  _Known<T>? _find(
    String title,
    Iterable<String> artists,
    Duration? duration,
  ) {
    final known = _byTitle[_title(title)];
    if (known == null) return null;
    final names = _artists(artists);
    _Known<T>? best;
    var bestGap = 1 << 30;
    for (final item in known) {
      final a = duration;
      final b = item.duration;
      final timed =
          a != null && b != null && a > Duration.zero && b > Duration.zero;
      final gap = timed ? (a - b).inMilliseconds.abs() ~/ 1000 : 7;
      if (timed && gap > 6) continue;
      if (!names.any(item.artists.contains)) {
        // Un archivo sin artista cuenta solo si dura lo mismo.
        final unknown = names.isEmpty || item.artists.isEmpty;
        if (!unknown || !timed || gap > 3) continue;
      }
      if (gap < bestGap) {
        best = item;
        bestGap = gap;
      }
    }
    return best;
  }

  T? find(String title, Iterable<String> artists, Duration? duration) =>
      _find(title, artists, duration)?.value;

  /// Guarda [value] si la canción es nueva y devuelve true. Si ya estaba, la
  /// cambia solo cuando [better] dice que la nueva es mejor.
  bool add(
    T value, {
    required String title,
    required Iterable<String> artists,
    required Duration? duration,
    bool Function(T current)? better,
  }) {
    final known = _find(title, artists, duration);
    if (known != null) {
      if (better != null && better(known.value)) known.value = value;
      return false;
    }
    (_byTitle[_title(title)] ??= []).add(
      _Known(value, _artists(artists), duration),
    );
    return true;
  }
}

/// Un archivo tuyo sin artista en sus etiquetas devuelve una lista vacía.
Iterable<String> ghostTrackArtists(LocalTrack track) =>
    track.artists.isNotEmpty
    ? track.artists
    : track.isExternal
    ? const <String>[]
    : [track.artist];

final RegExp _fileToken = RegExp(r'\s*\[[0-9a-fA-F]{8,}\]');
final RegExp _copyNumber = RegExp(r'\s+(?:\(\d{1,2}\)|\d)$');
final RegExp _trackNumber = RegExp(r'^\d{1,3}(?:\s*[.\-_)]\s*|\s+)');

/// Otros nombres con los que se puede reconocer un archivo cuando sus
/// etiquetas vienen raras: "01 Judas", "Lady Gaga - Judas", "Judas 2"…
Iterable<(String, Iterable<String>)> _namesFromFile(LocalTrack track) sync* {
  final path = track.filePath;
  if (path.startsWith('content:')) return;
  var name = path.split(RegExp(r'[/\\]')).last;
  final dot = name.lastIndexOf('.');
  if (dot > 0) name = name.substring(0, dot);
  name = name.replaceAll(_fileToken, '').trim();
  final artists = ghostTrackArtists(track);
  final options = <String>{
    name,
    name.replaceFirst(_copyNumber, ''),
    name.replaceFirst(_trackNumber, ''),
    name.replaceFirst(_trackNumber, '').replaceFirst(_copyNumber, ''),
  };
  for (final option in options) {
    if (option.isEmpty) continue;
    yield (option, artists);
    final dash = option.indexOf(' - ');
    if (dash <= 0) continue;
    final left = option.substring(0, dash).trim();
    final right = option.substring(dash + 3).trim();
    if (left.isEmpty || right.isEmpty) continue;
    yield (right, [left]);
    yield (left, [right]);
  }
}

/// Una sola vez cada canción, con el archivo de mejor calidad que haya. A
/// igual calidad se queda la que viene primero.
List<LocalTrack> ghostWithoutRepeats(Iterable<LocalTrack> tracks) {
  final groups = GhostSongGroups<int>();
  final result = <LocalTrack>[];
  for (final track in tracks) {
    final artists = ghostTrackArtists(track);
    final at = groups.find(track.title, artists, track.duration);
    if (at == null) {
      groups.add(
        result.length,
        title: track.title,
        artists: artists,
        duration: track.duration,
      );
      result.add(track);
    } else if (ghostFileQuality(track) > ghostFileQuality(result[at])) {
      result[at] = track;
    }
  }
  return result;
}

/// Los archivos que tenés en el equipo, para encontrar el de una canción.
class GhostLocalSongIndex {
  GhostLocalSongIndex(
    Iterable<LocalTrack> files, {
    Map<String, LocalTrack?> checked = const {},
  }) : _checked = checked {
    final usable = files
        .where((file) => file.filePath.trim().isNotEmpty)
        .toList(growable: false);
    void add(LocalTrack file, String title, Iterable<String> artists) {
      final quality = ghostFileQuality(file);
      _groups.add(
        file,
        title: title,
        artists: artists,
        duration: file.duration,
        better: (current) => quality > ghostFileQuality(current),
      );
    }

    for (final file in usable) {
      add(file, file.title, ghostTrackArtists(file));
    }
    for (final file in usable) {
      for (final (title, artists) in _namesFromFile(file)) {
        add(file, title, artists);
      }
    }
  }

  /// Descargas revisadas: con su dirección de ahora, o null si el archivo ya
  /// no está.
  final Map<String, LocalTrack?> _checked;

  LocalTrack? current(LocalTrack track) =>
      _checked.containsKey(track.id) ? _checked[track.id] : track;

  final GhostSongGroups<LocalTrack> _groups = GhostSongGroups<LocalTrack>();

  LocalTrack? find(
    String title,
    Iterable<String> artists,
    Duration? duration,
  ) => _groups.find(title, artists, duration);

  /// El archivo de [title] solo si es mejor que [current].
  LocalTrack? betterThan(
    LocalTrack? current,
    String title,
    Iterable<String> artists,
    Duration? duration,
  ) {
    final found = find(title, artists, duration);
    if (found == null) return null;
    if (current == null) return found;
    return ghostFileQuality(found) > ghostFileQuality(current) ? found : null;
  }
}
