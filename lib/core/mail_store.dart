import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:mail_client/core/changes.dart';
import 'package:mail_client/core/mail_json.dart';
import 'package:mail_client/core/models.dart';

/// The known lines of a folder, and whether the server has older ones.
typedef SavedList = ({List<MailSummary> lines, bool more});

/// Keeps mail on this device, to show it without a connection.
///
/// What cannot be read, or was never kept, is null: the server has it.
abstract interface class MailStore {
  /// What was kept of [folder].
  Future<SavedList?> list(String account, Folder folder);

  /// Replaces what was kept of [folder].
  Future<void> keepList(String account, Folder folder, SavedList list);

  /// The message behind [line].
  Future<MailMessage?> message(MailSummary line);

  /// Keeps the message behind [line].
  Future<void> keepMessage(MailSummary line, MailMessage message);

  /// Whether the file [name] of the message [line] is here.
  Future<bool> hasFile(MailSummary line, String name);

  /// The file [name] of the message [line].
  Future<Uint8List?> file(MailSummary line, String name);

  /// Keeps a file of the message [line]. Never use what a sender wrote as
  /// [name].
  Future<void> keepFile(MailSummary line, String name, Uint8List bytes);

  /// What was noted about [account] as [name].
  Future<Json?> note(String account, String name);

  /// Notes [note] about [account] as [name], which is no folder's name.
  Future<void> keepNote(String account, String name, Json note);

  /// What the server does not know yet, oldest first.
  Future<List<Change>> changes(String account);

  /// Keeps [change], or how it stands now.
  Future<void> keepChange(Change change);

  /// Forgets [change].
  Future<void> dropChange(Change change);

  /// Deletes all messages of [account] but those behind [lines].
  Future<void> prune(String account, Iterable<MailSummary> lines);

  /// Deletes everything about [account].
  Future<void> forget(String account);
}

// A server can use an id again for another message; the date tells them apart.
String _nameOf(MailSummary line) => sha1
    .convert(utf8.encode('${line.id} ${line.date.millisecondsSinceEpoch}'))
    .toString();

List<int> _encode(SavedList list) => utf8.encode(
  jsonEncode({
    'lines': [for (final line in list.lines) lineToJson(line)],
    'more': list.more,
  }),
);

// Text for some thousand lines takes a phone so long that the screen halts.
Future<List<int>> _encodeAside(SavedList list) =>
    Isolate.run(() => _encode(list));

const _longList = 500;

/// Where this PC keeps mail: a folder of its own for each
/// `MAIL_CLIENT_PROFILE`, like the accounts.
String mailPath([Map<String, String>? environment]) {
  final all = environment ?? Platform.environment;
  final data = all['XDG_DATA_HOME'] ?? '${all['HOME']}/.local/share';
  final profile = all['MAIL_CLIENT_PROFILE'] ?? 'accounts';
  return '$data/mail-client/mail/$profile';
}

/// The folder at [mailPath], made if it is not there.
Future<Directory> mailFolder([Map<String, String>? environment]) async {
  final root = Directory(mailPath(environment));
  await root.create(recursive: true);
  // Other users of this computer must not read it.
  await Process.run('chmod', ['700', root.path]);
  return root;
}

/// Mail in the files of a folder: lists as JSON, one folder per message.
class DiskMailStore implements MailStore {
  /// [_find] tells the folder; it is asked once, when that is needed.
  new(this._find);

  /// In [mailFolder].
  factory forProfile([Map<String, String>? environment]) =>
      DiskMailStore(() => mailFolder(environment));

  final Future<Directory> Function() _find;
  late final Future<Directory> _root = _find();
  Future<void> _last = Future.value();

  Future<String> _home(String account) async =>
      '${(await _root).path}/${Uri.encodeComponent(account)}';

  Future<String> _messages(String account) async =>
      '${await _home(account)}/messages';

  Future<String> _message(MailSummary line) async =>
      '${await _messages(line.account)}/${_nameOf(line)}';

  Future<String> _changes(String account) async =>
      '${await _home(account)}/changes';

  // One after the other, so that the newest state is the one that stays.
  Future<void> _inOrder(Future<void> Function() work) {
    final next = _last.then((_) => work());
    _last = next.then((_) {}, onError: (_) {});
    return next;
  }

  // For what the server has too: a full disk must not stop the user.
  Future<void> _ifPossible(Future<void> Function() work) => _inOrder(() async {
    try {
      await work();
    } on FileSystemException {
      return;
    }
  });

  // First beside it: a file is whole or not there, whenever the power fails.
  static Future<void> _write(String path, List<int> bytes) async {
    await File(path).parent.create(recursive: true);
    // The app and the command line may write the same file at the same time.
    final part = File('$path.$pid.part');
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(path);
  }

  static Future<T?> _read<T>(String path, T Function(Json json) convert) async {
    try {
      return convert(jsonDecode(await File(path).readAsString()) as Json);
    } on Object {
      return null;
    }
  }

  static Future<void> _delete(FileSystemEntity entity) async {
    if (entity.existsSync()) await entity.delete(recursive: true);
  }

  static Future<List<Directory>> _folders(String path) async {
    final directory = Directory(path);
    if (!directory.existsSync()) return [];
    return [
      await for (final entity in directory.list())
        if (entity is Directory) entity,
    ];
  }

  @override
  Future<SavedList?> list(String account, Folder folder) async => await _read(
    '${await _home(account)}/${folder.name}.json',
    (json) => (
      lines: [
        for (final line in (json['lines'] as List).cast<Json>())
          lineFromJson(line),
      ],
      more: json['more'] as bool,
    ),
  );

  @override
  Future<void> keepList(String account, Folder folder, SavedList list) =>
      _ifPossible(
        () async => await _write(
          '${await _home(account)}/${folder.name}.json',
          list.lines.length > _longList
              ? await _encodeAside(list)
              : _encode(list),
        ),
      );

  @override
  Future<Json?> note(String account, String name) async =>
      await _read('${await _home(account)}/$name.json', (json) => json);

  @override
  Future<void> keepNote(String account, String name, Json note) => _ifPossible(
    () async => await _write(
      '${await _home(account)}/$name.json',
      utf8.encode(jsonEncode(note)),
    ),
  );

  @override
  Future<MailMessage?> message(MailSummary line) async =>
      await _read('${await _message(line)}/message.json', messageFromJson);

  @override
  Future<void> keepMessage(MailSummary line, MailMessage message) =>
      _ifPossible(
        () async => await _write(
          '${await _message(line)}/message.json',
          utf8.encode(jsonEncode(messageToJson(message))),
        ),
      );

  @override
  Future<bool> hasFile(MailSummary line, String name) async =>
      File('${await _message(line)}/$name').existsSync();

  @override
  Future<Uint8List?> file(MailSummary line, String name) async {
    try {
      return await File('${await _message(line)}/$name').readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> keepFile(MailSummary line, String name, Uint8List bytes) =>
      _ifPossible(
        () async => await _write('${await _message(line)}/$name', bytes),
      );

  @override
  Future<List<Change>> changes(String account) async {
    final folders = await _folders(await _changes(account));
    folders.sort((a, b) => a.path.compareTo(b.path));
    return [for (final folder in folders) ?await _change(folder.path)];
  }

  Future<Change?> _change(String path) async {
    final json = await _read('$path/change.json', (json) => json);
    final names = switch (json?['draft']) {
      {'files': final List<dynamic> names} => names.cast<String>(),
      _ => const <String>[],
    };
    final files = [
      for (final (index, name) in names.indexed)
        AttachedFile(name, await File('$path/$index').readAsBytes()),
    ];
    return json == null ? null : Change.fromJson(json, files);
  }

  @override
  Future<void> keepChange(Change change) {
    final json = utf8.encode(jsonEncode(change.toJson()));
    return _inOrder(() async {
      final path = '${await _changes(change.account)}/${change.id}';
      if (change is SendChange) {
        for (final (index, file) in change.draft.attachments.indexed) {
          final target = '$path/$index';
          if (!File(target).existsSync()) await _write(target, file.bytes);
        }
      }
      // Last: what has no change.json is not a change.
      await _write('$path/change.json', json);
    });
  }

  @override
  Future<void> dropChange(Change change) => _ifPossible(
    () async => await _delete(
      Directory('${await _changes(change.account)}/${change.id}'),
    ),
  );

  @override
  Future<void> prune(String account, Iterable<MailSummary> lines) {
    final names = lines.map(_nameOf).toSet();
    return _ifPossible(() async {
      for (final folder in await _folders(await _messages(account))) {
        if (!names.contains(folder.uri.pathSegments.reversed.elementAt(1))) {
          await _delete(folder);
        }
      }
    });
  }

  @override
  Future<void> forget(String account) =>
      _inOrder(() async => await _delete(Directory(await _home(account))));
}

/// Mail that is kept until the program ends.
class MemoryMailStore implements MailStore {
  final _lists = <(String, Folder), SavedList>{};
  final _messages = <String, Map<String, MailMessage>>{};
  final _files = <String, Map<(String, String), Uint8List>>{};
  final _changes = <String, Map<String, Change>>{};
  final _notes = <(String, String), Json>{};

  @override
  Future<SavedList?> list(String account, Folder folder) async =>
      _lists[(account, folder)];

  @override
  Future<void> keepList(String account, Folder folder, SavedList list) async =>
      _lists[(account, folder)] = list;

  @override
  Future<MailMessage?> message(MailSummary line) async =>
      _messages[line.account]?[_nameOf(line)];

  @override
  Future<void> keepMessage(MailSummary line, MailMessage message) async =>
      (_messages[line.account] ??= {})[_nameOf(line)] = message;

  @override
  Future<bool> hasFile(MailSummary line, String name) async =>
      await file(line, name) != null;

  @override
  Future<Uint8List?> file(MailSummary line, String name) async =>
      _files[line.account]?[(_nameOf(line), name)];

  @override
  Future<void> keepFile(MailSummary line, String name, Uint8List bytes) async =>
      (_files[line.account] ??= {})[(_nameOf(line), name)] = bytes;

  @override
  Future<Json?> note(String account, String name) async =>
      _notes[(account, name)];

  @override
  Future<void> keepNote(String account, String name, Json note) async =>
      _notes[(account, name)] = note;

  @override
  Future<List<Change>> changes(String account) async => [
    ...?_changes[account]?.values,
  ];

  @override
  Future<void> keepChange(Change change) async =>
      (_changes[change.account] ??= {})[change.id] = change;

  @override
  Future<void> dropChange(Change change) async =>
      _changes[change.account]?.remove(change.id);

  @override
  Future<void> prune(String account, Iterable<MailSummary> lines) async {
    final names = lines.map(_nameOf).toSet();
    _messages[account]?.removeWhere((name, _) => !names.contains(name));
    _files[account]?.removeWhere((key, _) => !names.contains(key.$1));
  }

  @override
  Future<void> forget(String account) async {
    _lists.removeWhere((key, _) => key.$1 == account);
    _notes.removeWhere((key, _) => key.$1 == account);
    _messages.remove(account);
    _files.remove(account);
    _changes.remove(account);
  }
}
