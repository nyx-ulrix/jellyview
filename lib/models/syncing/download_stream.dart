import 'package:background_downloader/background_downloader.dart' as dl;

class DownloadStream {
  final String id;

  /// Set while a download exists for this item (queued, running or waiting); null when there is none.
  final String? task;
  final double progress;
  final String downloadSpeed;
  final bool isTranscoding;
  final dl.TaskStatus status;
  DownloadStream({
    required this.id,
    this.task,
    this.progress = -1,
    this.downloadSpeed = "",
    this.isTranscoding = false,
    required this.status,
  });

  DownloadStream.empty()
      : id = '',
        task = null,
        progress = -1,
        downloadSpeed = "",
        isTranscoding = false,
        status = dl.TaskStatus.notFound;

  bool get hasDownload =>
      (task != null && !status.isFinalState) ||
      (progress != -1.0 && status != dl.TaskStatus.notFound && status != dl.TaskStatus.complete);

  bool get isEnqueuedOrDownloading => status == dl.TaskStatus.enqueued || status == dl.TaskStatus.running;

  DownloadStream copyWith({
    String? id,
    String? task,
    double? progress,
    String? downloadSpeed,
    dl.TaskStatus? status,
  }) {
    return DownloadStream(
      id: id ?? this.id,
      task: task ?? this.task,
      progress: progress ?? this.progress,
      downloadSpeed: downloadSpeed ?? this.downloadSpeed,
      status: status ?? this.status,
    );
  }

  // Equal values don't rebuild anything: progress is polled every 2 seconds, changed or not.
  @override
  bool operator ==(Object other) =>
      other is DownloadStream &&
      other.id == id &&
      other.task == task &&
      other.progress == progress &&
      other.downloadSpeed == downloadSpeed &&
      other.isTranscoding == isTranscoding &&
      other.status == status;

  @override
  int get hashCode => Object.hash(id, task, progress, downloadSpeed, isTranscoding, status);

  @override
  String toString() {
    return 'DownloadStream(id: $id, task: $task, progress: $progress, status: $status)';
  }
}
