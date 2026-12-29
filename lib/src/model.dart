import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'projects.dart';
import 'stow_links.dart';
import 'suite.dart';

/// Homestow's own settings and projects.
class Model extends ChangeNotifier {
  Model(this.suite) : projects = Projects(suite.home('Homestow')) {
    try {
      final j = jsonDecode(_file.readAsStringSync()) as Map;
      closeAfter = j['closeAfter'] == true;
      if (j['backupTo'] case final String s) backupTo = s;
      if (j['lastBackup'] case final String s) lastBackup = DateTime.tryParse(s);
    } on Object {
      // Not saved yet.
    }
    problem = projects.load();
  }

  final Suite suite;
  final Projects projects;
  bool closeAfter = false;
  String backupTo = '';
  DateTime? lastBackup;

  /// Something to tell the person once.
  String? problem;

  /// Something another app wants kept in a project.
  final incoming = ValueNotifier<Kept?>(null);

  File get _file => File(p.join(suite.home('Homestow'), 'settings.json'));

  void take(String link) {
    final kept = Kept.parse(link);
    if (kept != null) incoming.value = kept;
  }

  void _write(void Function() work) {
    try {
      work();
    } on FileSystemException catch (e) {
      problem = 'This couldn\'t be saved: ${e.osError?.message ?? e.message}';
    }
    notifyListeners();
  }

  void saveSettings(void Function() change) {
    change();
    _write(() {
      _file.parent.createSync(recursive: true);
      _file.writeAsStringSync(jsonEncode({
        'closeAfter': closeAfter,
        if (backupTo.isNotEmpty) 'backupTo': backupTo,
        if (lastBackup != null) 'lastBackup': lastBackup!.toIso8601String(),
      }));
    });
  }

  void change(void Function() work) {
    work();
    _write(projects.save);
  }

  /// Opens something kept. Returns what went wrong, if anything did.
  Future<String?> openKept(Kept k) async {
    try {
      if (k.app case final app?) {
        if (!suite.program(app).existsSync()) return '${app.title} isn\'t installed.';
        await suite.open(app, k.link);
      } else if (k.file case final file?) {
        if (!File(file).existsSync()) return 'The file is no longer there: $file';
        // Only what is read, seen or heard is opened; anything else is shown in its folder.
        const known = {'.md', '.txt', '.html', '.htm', '.mp3', '.m4a', '.flac', '.ogg', '.opus',
          '.wav', '.mp4', '.mkv', '.webm', '.mov', '.avi', '.wma', '.wmv', '.aac'};
        known.contains(p.extension(file).toLowerCase())
            ? await suite.browse(file)
            : await suite.reveal(file);
      } else if (isWebLink(k.link)) {
        await suite.browse(k.link);
      } else {
        return 'There is nothing to open for this.';
      }
      return null;
    } on ProcessException catch (e) {
      return 'It didn\'t open: ${e.message}';
    }
  }
}
