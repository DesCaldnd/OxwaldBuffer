import 'package:buffer_core/buffer_core.dart';
import 'package:fixnum/fixnum.dart';

import 'sample_data.dart';

const mb = 1 << 20;
const gb = 1 << 30;

DateTime _at(int dayOffset, int h, int m) =>
    DateTime(sampleNow.year, sampleNow.month, sampleNow.day + dayOffset, h, m);

/// Replaces [item] in [files] (status / transfer tweaks for UI states).
void setItem(FakeBufferFiles files, FileItem item) => files.update((s) =>
    s.copyWith(items: [for (final i in s.items) i.id == item.id ? item : i]));

FileTransfer _t(TransferDirection d, TransferPhase p, int done, int total,
        {String? path, Object? failure}) =>
    FileTransfer(
        direction: d,
        phase: p,
        bytesDone: done,
        totalBytes: total,
        savedPath: path,
        failure: failure);

/// The files feed of the mockups (S16): uploading, new, downloading,
/// downloaded, paused, failed, no key, expiring soon, expired.
FakeBufferFiles sampleFiles({bool all = true, int usedBytes = 1229 * mb}) {
  final f = FakeBufferFiles(clock: () => sampleNow);
  List<int> b(int n) => List<int>.filled(n, 0);
  // Sizes are small in memory; the UI shows info.plaintextSize.
  FileItem add(String name, int size, String mime, String sender, DateTime at,
      {FileItemStatus status = FileItemStatus.available,
      bool self = false,
      Duration ttl = const Duration(days: 7)}) {
    final i = f.addRemote(name, b(1),
        mime: mime,
        sender: sender,
        receivedAt: at,
        status: status,
        fromSelf: self,
        ttl: ttl);
    final info = i.info.deepCopy()
      ..header.plaintextSize = Int64(size)
      ..freeze();
    final fixed = FileItem(
        info: info, status: i.status, meta: i.meta, fromSelf: i.fromSelf);
    setItem(f, fixed);
    return fixed;
  }

  final up = add('Отпуск-2026.zip', 50 * mb, 'application/zip',
      'MacBook Pro Ивана', _at(0, 14, 40),
      self: true);
  setItem(
      f,
      up.copyWith(
          status: FileItemStatus.uploading,
          transfer: _t(TransferDirection.upload, TransferPhase.running,
              31 * mb, 50 * mb)));
  add('report-q3.pdf', (4.2 * mb).round(), 'application/pdf', 'Pixel 8',
      _at(0, 14, 32));
  final down = add('IMG_2041.HEIC', (8.6 * mb).round(), 'image/heic',
      'ThinkPad', _at(0, 14, 10));
  setItem(
      f,
      down.copyWith(
          transfer: _t(TransferDirection.download, TransferPhase.running,
              (3.9 * mb).round(), (8.6 * mb).round())));
  final done = add('beach.jpg', (3.1 * mb).round(), 'image/jpeg',
      'iPhone Ивана', _at(0, 13, 2));
  setItem(
      f,
      done.copyWith(
          transfer: _t(TransferDirection.download, TransferPhase.completed,
              (3.1 * mb).round(), (3.1 * mb).round(),
              path: '/Downloads/Remote Buffer/beach.jpg')));
  if (all) {
    final paused = add('presentation.key', 64 * mb, '', 'MacBook Air',
        _at(-1, 19, 20),
        ttl: const Duration(days: 7));
    setItem(
        f,
        paused.copyWith(
            transfer: _t(TransferDirection.download,
                TransferPhase.waitingForNetwork, 22 * mb, 64 * mb)));
    final failed = add(
        'contract.docx',
        (1.2 * mb).round(),
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'MacBook Pro Ивана',
        _at(-1, 17, 5),
        self: true);
    setItem(
        f,
        failed.copyWith(
            status: FileItemStatus.uploadFailed,
            transfer: _t(TransferDirection.upload, TransferPhase.failed, 0,
                (1.2 * mb).round(),
                failure: const FileTransferInterruptedException('reset'))));
    add('secret', 12 * mb, '', 'Pixel 8', _at(-1, 11, 48),
        status: FileItemStatus.noKey);
    final soonAt = _at(-4, 21, 14);
    add('song.mp3', (7.4 * mb).round(), 'audio/mpeg', 'Pixel 8', soonAt,
        ttl: sampleNow.add(const Duration(hours: 3)).difference(soonAt));
    add('trip.mp4', 96 * mb, 'video/mp4', 'iPhone Ивана', _at(-4, 10, 2),
        status: FileItemStatus.expired, ttl: const Duration(days: 3));
  }
  f.update((s) => s.copyWith(
      quota: FilesQuota(usedBytes: usedBytes, quotaBytes: 2 * gb)));
  return f;
}
