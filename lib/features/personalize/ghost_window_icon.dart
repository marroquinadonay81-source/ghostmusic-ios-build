import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Cambia el ícono de la ventana de GhostMusic en Windows (barra de tareas y
/// esquina de la ventana) por el ícono que eligió el usuario.
class GhostWindowIcon {
  GhostWindowIcon._();

  static const _wmSetIcon = 0x0080;
  static const _iconSmall = 0;
  static const _iconBig = 1;
  static const _imageIcon = 1;
  static const _lrLoadFromFile = 0x0010;

  static int _lastBig = 0;
  static int _lastSmall = 0;

  /// [png] debe ser un PNG cuadrado de 256 x 256.
  static Future<void> apply(Uint8List png) async {
    if (!Platform.isWindows) return;
    try {
      final dir = await getApplicationSupportDirectory();
      // Nombre nuevo cada vez para que Windows no use el ícono viejo en caché.
      final stamp = DateTime.now().millisecondsSinceEpoch;
      for (final old in dir.listSync().whereType<File>()) {
        if (p.basename(old.path).startsWith('ghost_window_icon_')) {
          try {
            old.deleteSync();
          } on Object {
            // En uso: se borra la próxima vez.
          }
        }
      }
      final file = File(p.join(dir.path, 'ghost_window_icon_$stamp.ico'));
      await file.writeAsBytes(_pngToIco(png), flush: true);
      _setIcon(file.path);
    } on Object {
      // Si no se puede, la ventana se queda con el ícono normal.
    }
  }

  static Uint8List _pngToIco(Uint8List png) {
    final header = ByteData(22)
      ..setUint16(0, 0, Endian.little) // reservado
      ..setUint16(2, 1, Endian.little) // tipo: ícono
      ..setUint16(4, 1, Endian.little) // una imagen
      ..setUint8(6, 0) // ancho 256
      ..setUint8(7, 0) // alto 256
      ..setUint8(8, 0)
      ..setUint8(9, 0)
      ..setUint16(10, 1, Endian.little)
      ..setUint16(12, 32, Endian.little)
      ..setUint32(14, png.length, Endian.little)
      ..setUint32(18, 22, Endian.little);
    return (BytesBuilder()
          ..add(header.buffer.asUint8List())
          ..add(png))
        .toBytes();
  }

  static void _setIcon(String path) {
    final user32 = DynamicLibrary.open('user32.dll');
    final findWindow = user32.lookupFunction<
      IntPtr Function(Pointer<Utf16>, Pointer<Utf16>),
      int Function(Pointer<Utf16>, Pointer<Utf16>)
    >('FindWindowW');
    final loadImage = user32.lookupFunction<
      IntPtr Function(IntPtr, Pointer<Utf16>, Uint32, Int32, Int32, Uint32),
      int Function(int, Pointer<Utf16>, int, int, int, int)
    >('LoadImageW');
    final sendMessage = user32.lookupFunction<
      IntPtr Function(IntPtr, Uint32, IntPtr, IntPtr),
      int Function(int, int, int, int)
    >('SendMessageW');
    final destroyIcon = user32.lookupFunction<
      Int32 Function(IntPtr),
      int Function(int)
    >('DestroyIcon');

    final className = 'FLUTTER_RUNNER_WIN32_WINDOW'.toNativeUtf16();
    final title = 'GhostMusic'.toNativeUtf16();
    final file = path.toNativeUtf16();
    try {
      var hwnd = findWindow(className, title);
      if (hwnd == 0) hwnd = findWindow(className, nullptr);
      if (hwnd == 0) return;
      final big = loadImage(0, file, _imageIcon, 256, 256, _lrLoadFromFile);
      final small = loadImage(0, file, _imageIcon, 32, 32, _lrLoadFromFile);
      if (big != 0) sendMessage(hwnd, _wmSetIcon, _iconBig, big);
      if (small != 0) sendMessage(hwnd, _wmSetIcon, _iconSmall, small);
      if (_lastBig != 0) destroyIcon(_lastBig);
      if (_lastSmall != 0) destroyIcon(_lastSmall);
      _lastBig = big;
      _lastSmall = small;
    } finally {
      malloc.free(className);
      malloc.free(title);
      malloc.free(file);
    }
  }
}
