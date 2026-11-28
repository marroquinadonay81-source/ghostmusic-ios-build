import 'dart:io';

/// Registro sencillo para revisar el Canvas en la PC de desarrollo.
/// Solo escribe si existe la carpeta C:\Ghosthmusic2.
void clipLog(String message) {
  try {
    if (!Platform.isWindows) return;
    final dir = Directory(r'C:\Ghosthmusic2');
    if (!dir.existsSync()) return;
    final now = DateTime.now().toIso8601String().substring(11, 23);
    File(r'C:\Ghosthmusic2\canvas_debug.log').writeAsStringSync(
      '[$now] $message\n',
      mode: FileMode.append,
      flush: true,
    );
  } on Object {
    // nada
  }
}
