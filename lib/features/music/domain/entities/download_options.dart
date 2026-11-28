enum DownloadMediaType { audio }

class DownloadOptions {
  const DownloadOptions({
    required this.outputDirectory,
    this.fileName,
    this.restrictFileNames = true,
    this.taskId,
    this.title,
    this.artist,
    this.duration,
  });

  final String outputDirectory;
  final String? fileName;
  final bool restrictFileNames;
  final String? taskId;
  final String? title;
  final String? artist;
  final Duration? duration;

  DownloadOptions copyWith({
    String? outputDirectory,
    String? fileName,
    bool? restrictFileNames,
    String? taskId,
    String? title,
    String? artist,
    Duration? duration,
  }) {
    return DownloadOptions(
      outputDirectory: outputDirectory ?? this.outputDirectory,
      fileName: fileName ?? this.fileName,
      restrictFileNames: restrictFileNames ?? this.restrictFileNames,
      taskId: taskId ?? this.taskId,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      duration: duration ?? this.duration,
    );
  }
}
