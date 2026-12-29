import 'dart:ffi';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import 'sqlite.dart';
import 'suite.dart';

class BackupResult {
  const BackupResult(this.file, this.files, this.bytes, this.problems);
  final String file;
  final int files, bytes;

  /// What couldn't be included, in words.
  final List<String> problems;
}

const _about = '''
This is a backup of the Stow apps, made by Homestow.

Talestow\\Books        your books. Copy a book's folder into Talestow's books folder.
Sitestow\\Reading list saved articles. Copy it back to where it was (see "Places" below).
Homestow              your projects.
Every other folder    what an app keeps in %LOCALAPPDATA%\\<App>: lists, highlights, notes,
                      transcripts, history and settings.

To put an app's data back: close the app, open %LOCALAPPDATA%\\<App>, delete the files with the
same names there (and those ending in .db-wal and .db-shm), and copy the files from here.

Not in here, because they are large and can be downloaded again: Libstow's books, copied
websites, videos, music and podcast episodes. The lists of them are.
''';

/// Copies a database as it is at this moment, also while its app is writing.
void copyDatabase(File db, String to) => using((a) {
      final lib = DynamicLibrary.open('winsqlite3.dll');
      final open = lib.lookupFunction<
          Int32 Function(Pointer<Utf8>, Pointer<Pointer<Void>>, Int32, Pointer<Utf8>),
          int Function(Pointer<Utf8>, Pointer<Pointer<Void>>, int,
              Pointer<Utf8>)>('sqlite3_open_v2');
      final exec = lib.lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Void>, Pointer<Void>, Pointer<Void>),
          int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Void>, Pointer<Void>,
              Pointer<Void>)>('sqlite3_exec');
      final wait = lib.lookupFunction<Int32 Function(Pointer<Void>, Int32),
          int Function(Pointer<Void>, int)>('sqlite3_busy_timeout');
      final close = lib.lookupFunction<Int32 Function(Pointer<Void>),
          int Function(Pointer<Void>)>('sqlite3_close_v2');
      final handle = a<Pointer<Void>>();
      try {
        const readOnly = 1;
        var code = open(db.path.toNativeUtf8(allocator: a), handle, readOnly, nullptr);
        if (code == 0) {
          wait(handle.value, 10000);
          code = exec(
              handle.value,
              "VACUUM INTO '${to.replaceAll("'", "''")}'".toNativeUtf8(allocator: a),
              nullptr,
              nullptr,
              nullptr);
        }
        if (code != 0) throw FileSystemException('SQLite error $code', db.path);
      } finally {
        if (handle.value != nullptr) close(handle.value);
      }
    });

/// Puts everything that can't be downloaded again in one .zip in [into].
BackupResult backUp(Suite suite, String into) {
  final folder = Directory(into);
  if (!folder.existsSync()) throw FileSystemException('The folder isn\'t there', into);
  final now = DateTime.now();
  String two(int n) => '$n'.padLeft(2, '0');
  final name = 'Stow backup ${now.year}-${two(now.month)}-${two(now.day)} '
      '${two(now.hour)}.${two(now.minute)}.${two(now.second)}.zip';
  final part = File(p.join(into, '$name.part'));
  final aside = Directory.systemTemp.createTempSync('homestow');
  final problems = <String>[], places = <String>[];
  final expected = <String, int>{};
  final zip = ZipFileEncoder()..create(part.path);
  try {
    void add(File f, String as) {
      final entry = as.replaceAll(r'\', '/');
      if (expected.containsKey(entry)) return;
      try {
        // Read first, so that a file that can't be read leaves nothing half done in the zip.
        final bytes = f.readAsBytesSync();
        zip.addArchiveFile(ArchiveFile.bytes(entry, bytes)
          ..lastModTime = f.lastModifiedSync().millisecondsSinceEpoch ~/ 1000);
        expected[entry] = bytes.length;
      } on FileSystemException catch (e) {
        problems.add('${f.path}: ${e.osError?.message ?? e.message}');
      }
    }

    void addFolder(Directory d, String as, {Set<String> skip = const {}}) {
      final List<FileSystemEntity> inside;
      try {
        inside = d.listSync(followLinks: false);
      } on FileSystemException catch (e) {
        problems.add('${d.path}: ${e.osError?.message ?? e.message}');
        return;
      }
      for (final f in inside) {
        final base = p.basename(f.path);
        if (f is File) add(f, p.join(as, base));
        if (f is Directory && !skip.contains(base)) addFolder(f, p.join(as, base));
      }
    }

    void addDatabase(String app, String file) {
      final db = File(p.join(suite.home(app), file));
      if (!db.existsSync()) return;
      final copy = File(p.join(aside.path, '$app-$file'));
      try {
        copyDatabase(db, copy.path);
        add(copy, p.join(app, file));
      } on FileSystemException catch (e) {
        problems.add('${db.path}: ${e.message}');
      }
    }

    void addPlain(String app, String file) {
      final f = File(p.join(suite.home(app), file));
      if (f.existsSync()) add(f, p.join(app, file));
    }

    // What matters most goes first.
    addPlain('Talestow', 'settings.json');
    final books = suite.books;
    if (books.existsSync()) {
      places.add('Books: ${books.path}');
      // Talestow's own backups are copies of the same books.
      addFolder(books, p.join('Talestow', 'Books'), skip: {'Backups'});
    } else if (suite.program(StowApp.talestow).existsSync()) {
      problems.add('Your books: the folder ${books.path} isn\'t there.');
    }
    addPlain('Homestow', 'projects.json');
    addPlain('Homestow', 'settings.json');
    addDatabase('Sitestow', 'reading.db');
    addDatabase('Sitestow', 'sitestow.db');
    final articles = Directory(p.join(_sitestowFolder(suite), 'Reading list'));
    if (articles.existsSync()) {
      places.add('Reading list: ${articles.path}');
      addFolder(articles, p.join('Sitestow', 'Reading list'));
    }
    addDatabase('Libstow', 'libstow.db');
    addPlain('Libstow', 'library.xml');
    addDatabase('Reelstow', 'reelstow.db');
    addDatabase('Reelstow', 'podcasts.db');
    addDatabase('Findstow', 'findstow.db');
    if (expected.isEmpty) throw StateError('There is nothing to back up yet.');
    final about = File(p.join(aside.path, 'about.txt'))
      ..writeAsStringSync([
        _about,
        'Places',
        ...places,
        if (problems.isNotEmpty) ...['', 'Not included, because of a problem', ...problems],
      ].join('\n').replaceAll('\n', '\r\n'));
    add(about, 'Read me.txt');
    zip.closeSync();
    _check(part, expected);
    part.renameSync(p.join(into, name));
    return BackupResult(p.join(into, name), expected.length - 1,
        File(p.join(into, name)).lengthSync(), problems);
  } catch (_) {
    try {
      zip.closeSync();
    } on Object {
      // Closed already, or the disk is full.
    }
    if (part.existsSync()) part.deleteSync();
    rethrow;
  } finally {
    aside.deleteSync(recursive: true);
  }
}

/// Reads the whole backup back from the disk.
void _check(File zip, Map<String, int> expected) {
  final input = InputFileStream(zip.path);
  try {
    final found = {
      for (final f in ZipDecoder().decodeStream(input, verify: true).files)
        f.name: f.readBytes()?.length
    };
    for (final e in expected.entries) {
      if (found[e.key] != e.value) {
        throw FileSystemException('The backup didn\'t read back right: ${e.key}', zip.path);
      }
    }
  } finally {
    input.closeSync();
  }
}

String _sitestowFolder(Suite suite) {
  final rows = readRows(File(p.join(suite.home('Sitestow'), 'sitestow.db')),
      "SELECT value FROM settings WHERE key='base_folder'");
  final chosen = rows.isEmpty ? '' : '${rows.first.first ?? ''}';
  return chosen.isNotEmpty ? chosen : p.join(suite.documents, 'Sitestow');
}
