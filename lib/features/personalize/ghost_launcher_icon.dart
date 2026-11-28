import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ghost_profile.dart';
import 'ghost_window_icon.dart';

/// Pone el ícono que eligió el usuario en la pantalla de inicio del teléfono.
///
/// Android no deja cambiar el ícono del cajón de apps por una foto cualquiera,
/// así que se crea un acceso directo con ese ícono. Si el usuario vuelve a
/// cambiar su ícono, el acceso directo se actualiza solo.
class GhostLauncherIcon {
  GhostLauncherIcon._();

  static const MethodChannel _channel = MethodChannel(
    'ghostmusic/launcher_icon',
  );

  static bool get available =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<bool> isSupported() async {
    if (!available) return false;
    try {
      return await _channel.invokeMethod<bool>('isSupported') ?? false;
    } on Object {
      return false;
    }
  }

  /// Pide al teléfono crear (o actualizar) el acceso directo.
  /// Devuelve 'requested', 'updated' o 'unsupported'.
  static Future<String> pin(GhostProfile profile) async {
    if (!available) return 'unsupported';
    final png = await renderPng(profile);
    final result = await _channel.invokeMethod<String>('pinShortcut', {
      'png': png,
      'label': 'GhostMusic',
    });
    return result ?? 'unsupported';
  }

  /// En Windows cambia el ícono de la ventana y de la barra de tareas.
  static Future<void> updateDesktopIcon(GhostProfile profile) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    try {
      await GhostWindowIcon.apply(await renderPng(profile, size: 256));
    } on Object {
      // No pasa nada si no se pudo.
    }
  }

  /// Si ya hay un acceso directo, le cambia el ícono sin preguntar.
  static Future<void> updateIfPinned(GhostProfile profile) async {
    await updateDesktopIcon(profile);
    if (!available) return;
    try {
      final png = await renderPng(profile);
      await _channel.invokeMethod<String>('updateIfPinned', {
        'png': png,
        'label': 'GhostMusic',
      });
    } on Object {
      // No pasa nada si no se pudo.
    }
  }

  /// Dibuja el ícono en un PNG cuadrado de 432 px (tamaño adaptativo).
  static Future<Uint8List> renderPng(
    GhostProfile profile, {
    double size = 432,
  }) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final rect = Rect.fromLTWH(0, 0, size, size);

    final photo = profile.photoPath;
    final icon = profile.musicIcon;
    if (photo != null && File(photo).existsSync()) {
      final image = await _decode(await File(photo).readAsBytes());
      _drawCover(canvas, image, rect);
    } else if (icon != null && icon.asset == null) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset.zero,
            Offset(size, size),
            [icon.start, icon.end],
          ),
      );
      final painter = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(icon.icon.codePoint),
          style: TextStyle(
            fontSize: size * 0.40,
            fontFamily: icon.icon.fontFamily,
            package: icon.icon.fontPackage,
            color: Colors.white,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(
        canvas,
        Offset((size - painter.width) / 2, (size - painter.height) / 2),
      );
    } else {
      if (icon != null) {
        canvas.drawRect(
          rect,
          Paint()
            ..shader = ui.Gradient.linear(
              Offset.zero,
              Offset(size, size),
              [icon.start, icon.end],
            ),
        );
      }
      final asset = icon?.asset ?? ghostDefaultIconAsset;
      final data = await rootBundle.load(asset);
      final image = await _decode(data.buffer.asUint8List());
      _drawCover(canvas, image, rect);
    }

    final picture = recorder.endRecording();
    final image = await picture.toImage(size.toInt(), size.toInt());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    return bytes!.buffer.asUint8List();
  }

  static Future<ui.Image> _decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: 512,
    );
    final frame = await codec.getNextFrame();
    return frame.image;
  }

  static void _drawCover(Canvas canvas, ui.Image image, Rect target) {
    final w = image.width.toDouble();
    final h = image.height.toDouble();
    final side = math.min(w, h);
    final src = Rect.fromLTWH((w - side) / 2, (h - side) / 2, side, side);
    canvas.drawImageRect(
      image,
      src,
      target,
      Paint()..filterQuality = FilterQuality.high,
    );
  }
}
