import 'package:file_picker/file_picker.dart';
import 'package:mail_client/core/file_names.dart';
import 'package:mail_client/core/models.dart';

/// Lets the user choose files to send. Empty when they change their mind.
Future<List<AttachedFile>> pickFiles() async => [
  for (final file in await FilePicker.pickFiles(dialogTitle: 'Attach files'))
    AttachedFile(file.name, await file.readAsBytes()),
];

/// Lets the user choose where [file] goes; false when they change their mind.
Future<bool> saveFile(AttachedFile file) async {
  final place = await FilePicker.saveFile(
    dialogTitle: 'Save the file',
    fileName: safeFileName(file.name),
    bytes: file.bytes,
  );
  return place != null;
}
