import 'dart:async';
import 'dart:io';

/// Keeps the app and the command `sync` from working on the same mail: both
/// could send what waits for a connection.
class AppLock {
  /// The lock is a file in the folder that `find` tells. Without one there is
  /// nobody else.
  const new([this._find]);

  final Future<Directory> Function()? _find;

  // Dart closes a file nobody refers to, and that gives the lock back.
  static final _held = <RandomAccessFile>[];

  Future<RandomAccessFile> _open(Future<Directory> Function() find) async =>
      await File('${(await find()).path}/app.lock').open(mode: FileMode.append);

  /// The app is open from now on, until the program ends. Waits for `sync` to
  /// finish what must not be done twice.
  Future<void> hold() async {
    if (_find case final find?) {
      try {
        final file = await _open(find);
        _held.add(file);
        // Another window may be open too.
        await file.lock(FileLock.blockingShared);
      } on FileSystemException {
        // Mail can be read without it.
        return;
      }
    }
  }

  /// Does [work] while the app cannot start to; false when it is open.
  Future<bool> alone(Future<void> Function() work) async {
    final find = _find;
    if (find == null) {
      await work();
      return true;
    }
    final file = await _open(find);
    try {
      await file.lock();
    } on FileSystemException {
      await file.close();
      return false;
    }
    try {
      await work();
    } finally {
      await file.close();
    }
    return true;
  }

  /// Waits for [work], but not longer than until the app is opened; whether it
  /// was done. Looks [every] so often.
  Future<bool> untilOpened(
    Future<void> work, {
    Duration every = const Duration(seconds: 2),
  }) async {
    final opened = Completer<bool>();
    final timer = Timer.periodic(every, (timer) async {
      if (await alone(() async {})) return;
      timer.cancel();
      if (!opened.isCompleted) opened.complete(false);
    });
    try {
      return await Future.any([work.then((_) => true), opened.future]);
    } finally {
      timer.cancel();
    }
  }
}
