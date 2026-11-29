import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// Persistent cache dedicated to artwork shown throughout Ghost.
///
/// Flutter's [ImageCache] only retains decoded pixels in memory. This cache
/// keeps the compressed response on disk as well, so an evicted album cover or
/// artist portrait does not need another network round trip while scrolling.
class GhostArtworkCacheManager extends CacheManager {
  factory GhostArtworkCacheManager() => _instance;

  GhostArtworkCacheManager._()
    : super(
        Config(
          _cacheKey,
          stalePeriod: const Duration(days: 60),
          maxNrOfCacheObjects: 800,
        ),
      );

  static const _cacheKey = 'ghostArtworkCacheV1';
  static final GhostArtworkCacheManager _instance =
      GhostArtworkCacheManager._();
}

/// An [ImageProvider] backed by Ghost's persistent artwork cache.
@immutable
class CachedArtworkImageProvider
    extends ImageProvider<CachedArtworkImageProvider> {
  CachedArtworkImageProvider(
    this.url, {
    this.scale = 1,
    BaseCacheManager? cacheManager,
  }) : cacheManager = cacheManager ?? GhostArtworkCacheManager();

  final String url;
  final double scale;
  final BaseCacheManager cacheManager;

  @override
  Future<CachedArtworkImageProvider> obtainKey(ImageConfiguration _) =>
      SynchronousFuture<CachedArtworkImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    CachedArtworkImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, decode),
      scale: key.scale,
      debugLabel: key.url,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<String>('URL', url),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    CachedArtworkImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    try {
      // Primero intentar servir directo desde disco (funciona 100% sin internet
      // y evita revalidaciones de red que dejan colgadas las portadas offline).
      final cached = await key.cacheManager.getFileFromCache(key.url);
      if (cached != null && await cached.file.exists()) {
        final cachedLen = await cached.file.length();
        if (cachedLen > 0) {
          try {
            return await decode(
              await ui.ImmutableBuffer.fromFilePath(cached.file.path),
            );
          } catch (_) {
            await key.cacheManager.removeFile(key.url);
          }
        } else {
          await key.cacheManager.removeFile(key.url);
        }
      }

      final file = await key.cacheManager.getSingleFile(key.url);
      if (await file.length() == 0) {
        await key.cacheManager.removeFile(key.url);
        throw StateError('Cached artwork is empty: ${key.url}');
      }
      return await decode(await ui.ImmutableBuffer.fromFilePath(file.path));
    } catch (_) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CachedArtworkImageProvider &&
          other.url == url &&
          other.scale == scale &&
          identical(other.cacheManager, cacheManager);

  @override
  int get hashCode => Object.hash(url, scale, identityHashCode(cacheManager));
}
