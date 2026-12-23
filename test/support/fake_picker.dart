import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:mail_client/core/models.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

final class _File extends PlatformFile {
  new(this._file);

  final AttachedFile _file;

  @override
  String get name => _file.name;

  @override
  Uri get uri => Uri(scheme: 'memory', path: name);

  @override
  Future<Uint8List> readAsBytes() async => _file.bytes;

  // The app uses nothing else of it.
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Stands in for the system's file dialogs.
class FakePicker extends FilePickerPlatform with MockPlatformInterfaceMixin {
  /// Takes the place of the real dialogs.
  new() {
    FilePickerPlatform.instance = this;
  }

  /// What the user picks; empty for a cancelled dialog.
  List<AttachedFile> picks = [];

  /// Whether the user picks a place to save to.
  bool saves = true;

  /// What was saved, under the names the dialog showed.
  final saved = <AttachedFile>[];

  /// Thrown when picking, while set.
  Exception? failure;

  /// Keeps the dialog for picking open while set.
  Completer<void>? gate;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    dynamic Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    await gate?.future;
    if (failure case final failure?) throw failure;
    return [for (final file in picks) _File(file)];
  }

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    dynamic Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    if (!saves) return null;
    saved.add(AttachedFile(fileName, bytes));
    return Uri(scheme: 'memory', path: fileName);
  }
}
