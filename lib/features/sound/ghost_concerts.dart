// Conciertos en la página del artista, primero los de tu país.
// - MusicBrainz (libre, sin llave): fechas que sube la comunidad.
// - Ticketmaster (con una llave gratis tuya): fechas a la venta con su link.
// Código propio de GhostMusic.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_constants.dart';

/// Países para elegir. El tuyo sale solo del teléfono o la compu.
const Map<String, String> kGhostCountries = <String, String>{
  'AR': 'Argentina',
  'BO': 'Bolivia',
  'BR': 'Brasil',
  'CA': 'Canadá',
  'CL': 'Chile',
  'CO': 'Colombia',
  'CR': 'Costa Rica',
  'CU': 'Cuba',
  'DO': 'República Dominicana',
  'EC': 'Ecuador',
  'SV': 'El Salvador',
  'ES': 'España',
  'US': 'Estados Unidos',
  'GT': 'Guatemala',
  'HN': 'Honduras',
  'MX': 'México',
  'NI': 'Nicaragua',
  'PA': 'Panamá',
  'PY': 'Paraguay',
  'PE': 'Perú',
  'PR': 'Puerto Rico',
  'UY': 'Uruguay',
  'VE': 'Venezuela',
};

class GhostConcert {
  const GhostConcert({
    required this.date,
    required this.name,
    this.time = '',
    this.venue = '',
    this.city = '',
    this.countryCode = '',
    this.country = '',
    this.url,
  });

  final DateTime date;
  final String time;
  final String name;
  final String venue;
  final String city;
  final String countryCode;
  final String country;
  final Uri? url;

  String get place => [
    if (city.isNotEmpty) city,
    if (country.isNotEmpty) country,
  ].join(', ');

  bool sameAs(GhostConcert other) =>
      date.year == other.date.year &&
      date.month == other.date.month &&
      date.day == other.date.day &&
      (city.isEmpty ||
          other.city.isEmpty ||
          city.toLowerCase() == other.city.toLowerCase());
}

/// Se avisa cuando falla la conexión, para no decir "no hay fechas".
class GhostConcertsUnavailable implements Exception {
  const GhostConcertsUnavailable();
}

class GhostConcertsService {
  GhostConcertsService._();

  static final GhostConcertsService instance = GhostConcertsService._();

  static const _countryKey = 'ghost_concerts_country_v1';
  static const _ticketmasterKey = 'ghost_concerts_ticketmaster_key_v1';

  /// Llave puesta al compilar (opcional).
  static const _builtInKey = String.fromEnvironment('GHOST_TICKETMASTER_KEY');

  String _country = _deviceCountry();
  String _key = _builtInKey;
  Future<void>? _loading;
  final Map<String, (DateTime, List<GhostConcert>)> _cache = {};

  String get country => _country;
  bool get hasTicketmasterKey => _key.isNotEmpty;

  static String _deviceCountry() {
    final code = PlatformDispatcher.instance.locale.countryCode?.toUpperCase();
    return code != null && kGhostCountries.containsKey(code) ? code : 'SV';
  }

  Future<void> load() => _loading ??= () async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final country = prefs.getString(_countryKey);
      if (country != null && kGhostCountries.containsKey(country)) {
        _country = country;
      }
      final key = prefs.getString(_ticketmasterKey)?.trim() ?? '';
      if (key.isNotEmpty) _key = key;
    } on Object {
      // Se queda con el país del equipo.
    }
  }();

  Future<void> setCountry(String code) async {
    _country = code;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_countryKey, code);
  }

  Future<void> setTicketmasterKey(String key) async {
    _key = key.trim().isEmpty ? _builtInKey : key.trim();
    _cache.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ticketmasterKey, key.trim());
  }

  /// Fechas que vienen, de la más cercana a la más lejana.
  Future<List<GhostConcert>> upcoming(String artist) async {
    await load();
    final name = artist.trim();
    if (name.isEmpty) return const <GhostConcert>[];
    final cacheKey = name.toLowerCase();
    final cached = _cache[cacheKey];
    if (cached != null &&
        DateTime.now().difference(cached.$1) < const Duration(hours: 3)) {
      return cached.$2;
    }
    var failures = 0;
    Future<List<GhostConcert>> guard(Future<List<GhostConcert>> work) async {
      try {
        return await work.timeout(const Duration(seconds: 15));
      } on Object {
        failures++;
        return const <GhostConcert>[];
      }
    }

    final results = await Future.wait([
      if (_key.isNotEmpty) guard(_ticketmaster(name)),
      guard(_musicBrainz(name)),
    ]);
    if (failures == results.length) throw const GhostConcertsUnavailable();
    final today = DateUtils.dateOnly(DateTime.now());
    final found = <GhostConcert>[];
    for (final concert in results.expand((list) => list)) {
      if (concert.date.isBefore(today)) continue;
      // La misma fecha en los dos lados sale una vez (gana la que tiene
      // boletos, que va primero).
      if (found.any(concert.sameAs)) continue;
      found.add(concert);
    }
    found.sort((a, b) => a.date.compareTo(b.date));
    // Si una de las dos no respondió, se vuelve a intentar la próxima vez.
    if (failures == 0) _cache[cacheKey] = (DateTime.now(), found);
    return found;
  }

  static String _plain(String value) => value
      .toLowerCase()
      .replaceAll(RegExp('[áàäâã]'), 'a')
      .replaceAll(RegExp('[éèëê]'), 'e')
      .replaceAll(RegExp('[íìïî]'), 'i')
      .replaceAll(RegExp('[óòöôõ]'), 'o')
      .replaceAll(RegExp('[úùüû]'), 'u')
      .replaceAll('ñ', 'n')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

  Future<List<GhostConcert>> _ticketmaster(String artist) async {
    Uri uri(String path, Map<String, String> query) => Uri.https(
      'app.ticketmaster.com',
      '/discovery/v2/$path',
      {...query, 'apikey': _key},
    );
    final search = await _getJson(
      uri('attractions.json', {
        'keyword': artist,
        'classificationName': 'music',
        'size': '10',
      }),
    );
    String? id;
    for (final item in _list(_map(search['_embedded'])['attractions'])) {
      // Solo el nombre exacto: nada de bandas tributo.
      if (_plain('${_map(item)['name'] ?? ''}') == _plain(artist)) {
        id = '${_map(item)['id'] ?? ''}';
        break;
      }
    }
    if (id == null || id.isEmpty) return const <GhostConcert>[];
    final events = await _getJson(
      uri('events.json', {
        'attractionId': id,
        'sort': 'date,asc',
        'size': '150',
      }),
    );
    final result = <GhostConcert>[];
    for (final raw in _list(_map(events['_embedded'])['events'])) {
      final event = _map(raw);
      final dates = _map(event['dates']);
      final start = _map(dates['start']);
      final date = DateTime.tryParse('${start['localDate'] ?? ''}');
      if (date == null || _map(dates['status'])['code'] == 'cancelled') {
        continue;
      }
      final venues = _list(_map(event['_embedded'])['venues']);
      final venue = venues.isEmpty ? const {} : _map(venues.first);
      final code = '${_map(venue['country'])['countryCode'] ?? ''}';
      final time = '${start['localTime'] ?? ''}';
      result.add(
        GhostConcert(
          date: date,
          time: time.length >= 5 ? time.substring(0, 5) : '',
          name: '${event['name'] ?? artist}',
          venue: '${venue['name'] ?? ''}',
          city: '${_map(venue['city'])['name'] ?? ''}',
          countryCode: code,
          country:
              kGhostCountries[code] ??
              '${_map(venue['country'])['name'] ?? ''}',
          url: _webUri(event['url']),
        ),
      );
    }
    return result;
  }

  Future<List<GhostConcert>> _musicBrainz(String artist) async {
    final search = await _getJson(
      Uri.https('musicbrainz.org', '/ws/2/artist', {
        'query': 'artist:"${artist.replaceAll('"', ' ')}"',
        'fmt': 'json',
        'limit': '5',
      }),
    );
    String? id;
    for (final item in _list(search['artists'])) {
      if (_plain('${_map(item)['name'] ?? ''}') == _plain(artist)) {
        id = '${_map(item)['id'] ?? ''}';
        break;
      }
    }
    if (id == null || id.isEmpty) return const <GhostConcert>[];
    Future<Map<Object?, Object?>> page(int offset) async {
      // MusicBrainz pide como mucho una consulta por segundo.
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      return _getJson(
        Uri.https('musicbrainz.org', '/ws/2/event', {
          'artist': id,
          'inc': 'place-rels area-rels',
          'fmt': 'json',
          'limit': '100',
          'offset': '$offset',
        }),
      );
    }

    var events = await page(0);
    // Vienen de la más vieja a la más nueva: lo próximo está al final.
    final total = events['event-count'];
    if (total is int && total > 100) events = await page(total - 100);
    final result = <GhostConcert>[];
    for (final raw in _list(events['events'])) {
      final event = _map(raw);
      if (event['cancelled'] == true) continue;
      final date = DateTime.tryParse(
        '${_map(event['life-span'])['begin'] ?? ''}',
      );
      if (date == null) continue;
      var venue = '';
      var city = '';
      for (final rawRelation in _list(event['relations'])) {
        final relation = _map(rawRelation);
        final place = _map(relation['place']);
        if (place.isNotEmpty) {
          venue = '${place['name'] ?? ''}';
          final area = '${_map(place['area'])['name'] ?? ''}';
          if (area.isNotEmpty) city = area;
        }
        final area = '${_map(relation['area'])['name'] ?? ''}';
        if (city.isEmpty && area.isNotEmpty) city = area;
      }
      final name = '${event['name'] ?? artist}';
      final code = _countryIn('$name $city');
      result.add(
        GhostConcert(
          date: date,
          name: name,
          venue: venue,
          city: city,
          countryCode: code ?? '',
          country: code == null ? '' : kGhostCountries[code]!,
          url: _webUri('https://musicbrainz.org/event/${event['id']}'),
        ),
      );
    }
    return result;
  }

  /// MusicBrainz no siempre dice el país: se reconoce por el nombre o por la
  /// capital.
  static String? _countryIn(String text) {
    final plain = ' ${text.toLowerCase()} ';
    const cities = <String, String>{
      'san salvador': 'SV',
      'santa tecla': 'SV',
      'bogotá': 'CO',
      'bogota': 'CO',
      'medellín': 'CO',
      'medellin': 'CO',
      'cali': 'CO',
      'barranquilla': 'CO',
      'mexico city': 'MX',
      'ciudad de méxico': 'MX',
      'guadalajara': 'MX',
      'monterrey': 'MX',
      'guatemala city': 'GT',
      'tegucigalpa': 'HN',
      'san pedro sula': 'HN',
      'managua': 'NI',
      'panama city': 'PA',
      'san josé, costa rica': 'CR',
      'lima': 'PE',
      'quito': 'EC',
      'buenos aires': 'AR',
      'santiago de chile': 'CL',
      'caracas': 'VE',
      'santo domingo': 'DO',
      'madrid': 'ES',
      'barcelona': 'ES',
    };
    bool has(String word) => RegExp(
      '[^\\p{L}]${RegExp.escape(word)}[^\\p{L}]',
      unicode: true,
    ).hasMatch(plain);
    for (final entry in kGhostCountries.entries) {
      if (has(entry.value.toLowerCase())) return entry.key;
    }
    for (final entry in cities.entries) {
      if (has(entry.key)) return entry.value;
    }
    return null;
  }

  static Uri? _webUri(Object? value) {
    final uri = Uri.tryParse('${value ?? ''}');
    return uri != null && (uri.isScheme('https') || uri.isScheme('http'))
        ? uri
        : null;
  }

  static Map<Object?, Object?> _map(Object? value) =>
      value is Map ? value : const <Object?, Object?>{};

  static List<Object?> _list(Object? value) =>
      value is List ? value : const <Object?>[];

  static Future<Map<Object?, Object?>> _getJson(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..userAgent = 'GhostMusic/${AppConstants.appVersion} (app de musica)';
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close();
      if (response.statusCode != 200) {
        await response.drain<void>();
        throw HttpException('HTTP ${response.statusCode}');
      }
      return _map(jsonDecode(await response.transform(utf8.decoder).join()));
    } finally {
      client.close(force: true);
    }
  }
}

/// Lista de conciertos de la página del artista.
class GhostConcertsSection extends StatefulWidget {
  const GhostConcertsSection({
    required this.artistName,
    this.horizontalPadding = 20,
    super.key,
  });

  final String artistName;
  final double horizontalPadding;

  @override
  State<GhostConcertsSection> createState() => _GhostConcertsSectionState();
}

class _GhostConcertsSectionState extends State<GhostConcertsSection> {
  final _service = GhostConcertsService.instance;
  late Future<List<GhostConcert>> _future = _service.upcoming(
    widget.artistName,
  );
  bool _showAll = false;

  static const _months = [
    'ENE', 'FEB', 'MAR', 'ABR', 'MAY', 'JUN',
    'JUL', 'AGO', 'SEP', 'OCT', 'NOV', 'DIC',
  ];

  void _reload() => setState(() {
    _future = _service.upcoming(widget.artistName);
  });

  Future<void> _open(Uri uri) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Object {
      opened = false;
    }
    if (!opened) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('No se pudo abrir el enlace')),
      );
    }
  }

  Future<void> _pickCountry() async {
    final code = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        builder: (context, controller) => ListView(
          controller: controller,
          children: [
            for (final entry in kGhostCountries.entries)
              ListTile(
                title: Text(entry.value),
                trailing: entry.key == _service.country
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () => Navigator.of(context).pop(entry.key),
              ),
          ],
        ),
      ),
    );
    if (code == null) return;
    await _service.setCountry(code);
    if (mounted) setState(() {});
  }

  Future<void> _askKey() async {
    final controller = TextEditingController();
    final key = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Más fechas con Ticketmaster'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Creá una cuenta gratis en developer.ticketmaster.com, copiá tu '
              '"Consumer Key" y pegala aquí. Solo se hace una vez.',
            ),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'Consumer Key'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => unawaited(
              _open(Uri.parse('https://developer.ticketmaster.com/')),
            ),
            child: const Text('Abrir la página'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    if (key == null || key.trim().isEmpty) return;
    await _service.setTicketmasterKey(key);
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final soft = scheme.onSurface.withValues(alpha: 0.6);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.horizontalPadding,
        22,
        widget.horizontalPadding,
        6,
      ),
      child: FutureBuilder<List<GhostConcert>>(
        future: _future,
        builder: (context, snapshot) {
          final country = _service.country;
          final countryName = kGhostCountries[country] ?? country;
          final loading = snapshot.connectionState != ConnectionState.done;
          final concerts = snapshot.data ?? const <GhostConcert>[];
          final here = concerts
              .where((concert) => concert.countryCode == country)
              .toList();
          final others = concerts
              .where((concert) => concert.countryCode != country)
              .toList();
          final visible = _showAll ? others : others.take(4).toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Conciertos',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.place_rounded, size: 18),
                    label: Text(countryName),
                    onPressed: () => unawaited(_pickCountry()),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (loading)
                const Padding(
                  padding: EdgeInsets.all(18),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (snapshot.hasError)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'No se pudieron buscar las fechas.',
                        style: TextStyle(color: soft),
                      ),
                    ),
                    TextButton(
                      onPressed: _reload,
                      child: const Text('Reintentar'),
                    ),
                  ],
                )
              else ...[
                if (here.isNotEmpty)
                  for (final concert in here)
                    _row(context, concert, highlighted: true)
                else
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      concerts.isEmpty
                          ? 'No encontré fechas nuevas de ${widget.artistName}.'
                          : 'No encontré fecha en $countryName.',
                      style: TextStyle(color: soft),
                    ),
                  ),
                if (visible.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 10, bottom: 4),
                    child: Text(
                      'En otros países',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  for (final concert in visible) _row(context, concert),
                ],
                if (others.length > visible.length)
                  TextButton(
                    onPressed: () => setState(() => _showAll = true),
                    child: Text('Ver las ${others.length} fechas'),
                  ),
              ],
              if (!loading)
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      onPressed: () => unawaited(
                        _open(
                          Uri.https('www.google.com', '/search', {
                            'q':
                                '${widget.artistName} concierto $countryName '
                                '${DateTime.now().year}',
                          }),
                        ),
                      ),
                      icon: const Icon(Icons.search_rounded, size: 20),
                      label: Text('Buscar en $countryName'),
                    ),
                    if (!_service.hasTicketmasterKey)
                      TextButton.icon(
                        onPressed: () => unawaited(_askKey()),
                        icon: const Icon(
                          Icons.confirmation_number_outlined,
                          size: 20,
                        ),
                        label: const Text('Más fechas'),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _row(
    BuildContext context,
    GhostConcert concert, {
    bool highlighted = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final soft = scheme.onSurface.withValues(alpha: 0.6);
    final title = concert.place.isNotEmpty ? concert.place : concert.name;
    final subtitle = [
      if (concert.venue.isNotEmpty)
        concert.venue
      else if (title != concert.name)
        concert.name,
      if (concert.time.isNotEmpty) concert.time,
      if (concert.date.year != DateTime.now().year) '${concert.date.year}',
    ].join(' · ');
    final url = concert.url;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        color: highlighted
            ? scheme.primary.withValues(alpha: 0.14)
            : scheme.onSurface.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: url == null ? null : () => unawaited(_open(url)),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 52,
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        _months[concert.date.month - 1],
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: scheme.primary,
                        ),
                      ),
                      Text(
                        '${concert.date.day}',
                        style: TextStyle(
                          fontSize: 20,
                          height: 1.1,
                          fontWeight: FontWeight.w700,
                          color: scheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: scheme.onSurface,
                        ),
                      ),
                      if (subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: soft),
                        ),
                    ],
                  ),
                ),
                if (url != null)
                  Icon(Icons.open_in_new_rounded, size: 18, color: soft),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
