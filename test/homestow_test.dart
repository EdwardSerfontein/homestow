import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homestow/main.dart';
import 'package:homestow/src/backup.dart';
import 'package:homestow/src/model.dart';
import 'package:homestow/src/projects.dart';
import 'package:homestow/src/stow_links.dart';
import 'package:homestow/src/suite.dart';
import 'package:homestow/src/ui/backup_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

final _lib = DynamicLibrary.open('winsqlite3.dll');
final _open = _lib.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Pointer<Void>>),
    int Function(Pointer<Utf8>, Pointer<Pointer<Void>>)>('sqlite3_open');
final _exec = _lib.lookupFunction<
    Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Void>, Pointer<Void>, Pointer<Void>),
    int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Void>, Pointer<Void>,
        Pointer<Void>)>('sqlite3_exec');
final _close = _lib.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>(
    'sqlite3_close');

void makeDb(String path, String sql) => using((a) {
      File(path).parent.createSync(recursive: true);
      final db = a<Pointer<Void>>();
      expect(_open(path.toNativeUtf8(allocator: a), db), 0);
      expect(_exec(db.value, sql.toNativeUtf8(allocator: a), nullptr, nullptr, nullptr), 0);
      _close(db.value);
    });

class FakeSuite extends Suite {
  FakeSuite(String local)
      : super(environment: {'LOCALAPPDATA': local, 'USERPROFILE': local}, checkOpen: _isOpen);
  static bool _isOpen(String app) => app == 'Libstow';
  final did = <String>[];
  @override
  Future<void> open(StowApp app, [String? link]) async => did.add(link ?? app.title);
  @override
  Future<void> browse(String address) async => did.add(address);
  @override
  Future<void> reveal(String path) async => did.add('show $path');
}

void main() {
  late Directory home;
  late FakeSuite suite;

  void install(StowApp app) {
    final exe = suite.program(app)..parent.createSync(recursive: true);
    exe.writeAsStringSync('');
  }

  setUp(() {
    home = Directory.systemTemp.createTempSync('homestow');
    suite = FakeSuite(home.path);
  });
  tearDown(() => home.deleteSync(recursive: true));

  void fill() {
    StowApp.values.where((a) => a != StowApp.findstow).forEach(install);
    makeDb(p.join(home.path, 'Reelstow', 'reelstow.db'),
        "CREATE TABLE downloads(status TEXT); INSERT INTO downloads VALUES('downloading'),('paused'),('completed')");
    makeDb(p.join(home.path, 'Reelstow', 'podcasts.db'), '''
      CREATE TABLE shows(id INTEGER, title TEXT, added_at INTEGER);
      CREATE TABLE episodes(id INTEGER, show_id INTEGER, title TEXT, published INTEGER, played INTEGER);
      INSERT INTO shows VALUES(1,'Tides',1000);
      INSERT INTO episodes VALUES(7,1,'New one',1700000300,0),(8,1,'Heard',1700000400,1),(9,1,'Old',500,0)''');
    makeDb(p.join(home.path, 'Sitestow', 'sitestow.db'),
        'CREATE TABLE projects(id INTEGER); INSERT INTO projects VALUES(1)');
    makeDb(p.join(home.path, 'Sitestow', 'reading.db'), '''
      CREATE TABLE articles(id INTEGER, title TEXT, site TEXT, progress REAL, opened_at INTEGER, added_at INTEGER, archived INTEGER);
      INSERT INTO articles VALUES(3,'Lamps','a.org',0.4,1700000200,1,0),(4,'Done','',1.0,1700000900,1,0),(5,'Put away','',0,1700000900,1,1)''');
    makeDb(p.join(home.path, 'Libstow', 'libstow.db'), '''
      CREATE TABLE books(id TEXT, info TEXT, state TEXT); CREATE TABLE updates(book_id TEXT);
      CREATE TABLE history(book_id TEXT, path TEXT, title TEXT, at INTEGER);
      INSERT INTO books VALUES('b1','{"title":"Wikibooks"}','ready'),('b2','{"title":"Wikipedia"}','downloading');
      INSERT INTO history VALUES('b1','Sea & Sky','Books/Sea & Sky',1700000100),('gone','X','X',1700000999),
        ('b1','A','A',1700000001),('b1','B','B',1700000002)''');
    final book = Directory(p.join(home.path, 'Documents', 'Talestow', 'The Light'))
      ..createSync(recursive: true);
    final now = DateTime.now();
    final day = '${now.year}-${'${now.month}'.padLeft(2, '0')}-${'${now.day}'.padLeft(2, '0')}';
    File(p.join(book.path, 'book.json')).writeAsStringSync(
        '{"title":"The Light","lastScene":"bbbbbbbb","days":{"$day":120},"chapters":[{"scenes":'
        '[{"id":"aaaaaaaa","title":"One"},{"id":"bbbbbbbb","title":"Two"}]}]}');
    Directory(p.join(home.path, 'Documents', 'Talestow', 'Backups')).createSync();
  }

  test('reads what each app is doing', () {
    fill();
    final s = suite.read();
    expect({for (final e in s.apps.entries) e.key.name: e.value.note}, {
      'reelstow': '1 download waiting · 1 paused · 1 new episode',
      'sitestow': '2 articles to read · 1 copied site',
      'libstow': '1 book · 1 downloading',
      'findstow': '',
      'talestow': '1 book · 120 words today',
    });
    expect(s.apps[StowApp.findstow]!.installed, isFalse);
    expect(s.apps[StowApp.libstow]!.open, isTrue);
    expect([for (final r in s.recent) r.link], [
      'talestow://scene?book=The%20Light&id=bbbbbbbb',
      'reelstow://episode?id=7',
      'sitestow://article?id=3',
      'libstow://page?book=b1&path=Sea%20%26%20Sky',
    ]);
    expect(s.recent.last.title, 'Sea & Sky');
    expect(s.recent[2].detail, 'Article · a.org · 40% read');
  });

  test('damaged, missing or empty data never stops an app from opening', () {
    StowApp.values.forEach(install);
    for (final (app, file) in [
      ('Reelstow', 'reelstow.db'), ('Sitestow', 'reading.db'), ('Libstow', 'libstow.db'),
      ('Talestow', 'settings.json')
    ]) {
      File(p.join(home.path, app, file))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('{not data');
    }
    final s = suite.read();
    expect(s.apps.values.every((a) => a.installed && a.note.isEmpty), isTrue);
    expect(s.recent, isEmpty);
    File(p.join(home.path, 'Talestow', 'settings.json'))
        .writeAsStringSync(r'{"library":"Q:\\Gone"}');
    expect(suite.read().apps[StowApp.talestow]!.note, contains(r'Q:\Gone'));
  });

  testWidgets('opens apps and places, by mouse and keyboard, at any size', (t) async {
    fill();
    for (final size in const [Size(1000, 760), Size(360, 500), Size(1900, 1000)]) {
      t.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(HomestowApp(key: ValueKey(size), model: Model(suite), background: false));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: '$size');
    }
    t.view.physicalSize = const Size(1000, 1300);
    await t.pumpAndSettle();
    await t.tap(find.text('Libstow'));
    await t.pump();
    await t.tap(find.text('Findstow'));
    await t.tap(find.text('Sea & Sky'));
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.digit5);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(suite.did, [
      'Libstow',
      'https://github.com/EdwardSerfontein/findstow',
      'libstow://page?book=b1&path=Sea%20%26%20Sky',
      'Talestow'
    ]);
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    expect(File(p.join(home.path, 'Homestow', 'settings.json')).readAsStringSync(),
        '{"closeAfter":true}');
  });

  test('links: what is a video, what is a web address, and reading them back', () {
    for (final v in [
      'https://www.youtube.com/watch?v=x', 'https://youtu.be/abc', 'https://vimeo.com/12345',
      'https://www.youtube.com/@someone', 'https://a.org/talk.mp3', 'https://soundcloud.com/a/b',
    ]) {
      expect(isVideoLink(v), isTrue, reason: v);
    }
    for (final v in [
      'https://www.youtube.com/', 'https://notyoutube.com/watch', 'https://a.org/mp4', 'x', '',
      'file:///C:/a.mp4', 'https://vimeo.com/about',
    ]) {
      expect(isVideoLink(v), isFalse, reason: v);
    }
    for (final v in ['javascript:alert(1)', 'file:///C:/x', 'lamp', 'http://x', 'a b']) {
      expect(isWebLink(v), isFalse, reason: v);
    }
    const url = 'https://a.org/?q=sea & sky#é';
    final link = stowLink('sitestow://save', {'url': url});
    expect(stowValue(link, 'sitestow://save', 'url'), url);
    expect(stowValue(link, 'reelstow://add', 'url'), isNull);
    expect(stowValue('sitestow://save?url=%ZZ', 'sitestow://save', 'url'), '%ZZ');
    expect(isWebLink('%ZZ'), isFalse);
    final kept = Kept.parse(stowLink('homestow://add',
        {'title': 'Tëst', 'text': 'x' * 9000, 'link': 'libstow://page?book=b&path=A%2520B'}))!;
    expect((kept.title, kept.text.length, kept.app), ('Tëst', 1500, StowApp.libstow));
    expect(kept.link, 'libstow://page?book=b&path=A%2520B');
    expect(Kept.parse('homestow://add?link=x'), isNull);
    expect(Kept(title: 'n', link: stowLink('file://open', {'path': r'C:\My notes\é.md'})).file,
        r'C:\My notes\é.md');
  });

  test('projects are saved, and survive a damaged file', () {
    final dir = p.join(home.path, 'Homestow');
    final a = Projects(dir);
    expect(a.load(), isNull);
    a.all.add(Project('Ou Krismis', book: 'The Light'));
    expect(a.all.single.add(Kept(title: 'A', link: 'https://a.org')), isTrue);
    expect(a.all.single.add(Kept(title: 'A', link: 'https://a.org')), isFalse);
    a.save();
    a.all.single.name = 'Changed';
    a.save();
    final b = Projects(dir)..load();
    expect((b.all.single.name, b.all.single.book, b.all.single.items.single.link),
        ('Changed', 'The Light', 'https://a.org'));
    final file = File(p.join(dir, 'projects.json'))..writeAsStringSync('{broken');
    expect(b.load(), contains('damaged'));
    expect(b.all.single.name, 'Ou Krismis');
    file.writeAsStringSync('{broken');
    File('${file.path}.bak').writeAsStringSync('');
    expect(b.load(), contains('kept as'));
    expect(Directory(dir).listSync().any((f) => f.path.contains('damaged')), isTrue);
  });

  void addPins() {
    final f = File(p.join(home.path, 'Documents', 'Talestow', 'The Light', 'book.json'));
    final j = jsonDecode(f.readAsStringSync()) as Map;
    (((j['chapters'] as List)[0] as Map)['scenes'] as List)[0]['pins'] = [
      {'title': 'Lamps', 'from': 'Wikibooks', 'text': 'Oil.', 'link': 'libstow://page?book=b1&path=L'}
    ];
    f.writeAsStringSync(jsonEncode(j));
  }

  test('a backup has everything that matters, also while an app is writing', () {
    fill();
    makeDb(p.join(home.path, 'Sitestow', 'sitestow.db'),
        "CREATE TABLE settings(key TEXT, value TEXT); INSERT INTO settings VALUES('base_folder','${p.join(home.path, 'Sites')}')");
    final article = File(p.join(home.path, 'Sites', 'Reading list', 'Lamps é', 'index.html'))
      ..createSync(recursive: true)
      ..writeAsStringSync('<p>Oil');
    File(p.join(home.path, 'Sites', 'big copy', 'x.html')).createSync(recursive: true);
    File(p.join(home.path, 'Documents', 'Talestow', 'Backups', 'old.zip')).createSync();
    final scene = File(p.join(
        home.path, 'Documents', 'Talestow', 'The Light', 'Manuscript', 'One [aaaaaaaa].md'))
      ..createSync(recursive: true)
      ..writeAsStringSync('Dark.');
    final to = Directory(p.join(home.path, 'To'))..createSync();
    // A row that is only in the write-ahead log so far, with the database still open.
    final path = p.join(home.path, 'Libstow', 'libstow.db');
    late BackupResult done;
    using((a) {
      final db = a<Pointer<Void>>();
      expect(_open(path.toNativeUtf8(allocator: a), db), 0);
      expect(
          _exec(
              db.value,
              "PRAGMA journal_mode=WAL; INSERT INTO books VALUES('b3','{}','ready')"
                  .toNativeUtf8(allocator: a),
              nullptr,
              nullptr,
              nullptr),
          0);
      done = backUp(suite, to.path);
      _close(db.value);
    });
    expect(done.problems, isEmpty);
    expect(to.listSync().single.path, done.file);
    final files = {
      for (final f in ZipDecoder().decodeBytes(File(done.file).readAsBytesSync()).files)
        f.name: f.readBytes()!
    };
    expect(files.keys, containsAll([
      'Read me.txt', 'Talestow/Books/The Light/book.json', 'Reelstow/podcasts.db',
      'Libstow/libstow.db', 'Sitestow/reading.db', 'Sitestow/sitestow.db',
    ]));
    expect(files.keys.where((k) => k.contains('old.zip') || k.contains('big copy')), isEmpty);
    expect(files['Talestow/Books/The Light/Manuscript/One [aaaaaaaa].md'],
        scene.readAsBytesSync());
    expect(files['Sitestow/Reading list/Lamps é/index.html'], article.readAsBytesSync());
    // Put back, the copied database works and has the newest row.
    final back = File(p.join(home.path, 'back', 'Libstow', 'libstow.db'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(files['Libstow/libstow.db']!);
    final again = Suite(
        environment: {'LOCALAPPDATA': home.path, 'LIBSTOW_HOME': back.parent.path},
        checkOpen: (_) => false);
    expect(again.read().apps[StowApp.libstow]!.note, startsWith('2 books'));
  });

  test('a backup says what it had to leave out, and never leaves half a file', () {
    install(StowApp.talestow);
    File(p.join(home.path, 'Talestow', 'settings.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync(r'{"library":"Q:\\Gone"}');
    File(p.join(home.path, 'Reelstow', 'reelstow.db'))
      ..createSync(recursive: true)
      ..writeAsStringSync('not a database at all, but long enough to be looked at' * 20);
    final to = Directory(p.join(home.path, 'To'))..createSync();
    final done = backUp(suite, to.path);
    expect(done.problems, hasLength(2));
    expect(done.problems.join(), allOf(contains(r'Q:\Gone'), contains('reelstow.db')));
    expect(() => backUp(suite, p.join(home.path, 'nowhere')), throwsA(isA<FileSystemException>()));
    final empty = FakeSuite(p.join(home.path, 'empty'));
    expect(() => backUp(empty, to.path), throwsStateError);
    expect(to.listSync(), hasLength(1));
  });

  testWidgets('one box, projects and backup in the window', (t) async {
    fill();
    addPins();
    install(StowApp.findstow);
    t.view
      ..physicalSize = const Size(1000, 1300)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final model = Model(suite);
    await t.pumpWidget(HomestowApp(model: model, background: false));
    await t.pumpAndSettle();
    final box = find.byType(TextField);
    Future<void> enter(String s) async {
      await t.enterText(box, s);
      await t.pump();
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
    }

    await enter('5 lamps');
    await enter('https://youtu.be/abc');
    await enter('https://a.org/lamps');
    await t.enterText(box, 'https://b.org/talk');
    await t.pump();
    await t.tap(find.text('Download with Reelstow'));
    await t.pumpAndSettle();
    expect(suite.did, [
      'findstow://search?q=5%20lamps',
      'reelstow://add?url=https%3A%2F%2Fyoutu.be%2Fabc',
      'sitestow://save?url=https%3A%2F%2Fa.org%2Flamps',
      'reelstow://add?url=https%3A%2F%2Fb.org%2Ftalk',
    ]);
    suite.did.clear();

    // Another app sends something: a new project is made for it.
    model.take(stowLink('homestow://add',
        {'title': 'Sea', 'from': 'a.org', 'text': 'Waves.', 'link': 'sitestow://article?id=3'}));
    await t.pumpAndSettle();
    await t.tap(find.text('New project…'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Ou Krismis');
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    await t.tap(find.text('Show'));
    await t.pumpAndSettle();
    expect(find.text('From Sitestow'), findsOneWidget);
    await t.tap(find.text('Sea'));
    expect(suite.did.single, 'sitestow://article?id=3');

    await t.tap(find.text('Choose its book'));
    await t.pumpAndSettle();
    await t.tap(find.text('The Light'));
    await t.pumpAndSettle();
    expect(find.text('Scenes'), findsOneWidget);
    expect(find.text('Pinned in Talestow'), findsOneWidget);
    expect(find.textContaining('pinned to One'), findsOneWidget);
    await t.tap(find.byTooltip('Remove from the project'));
    await t.pumpAndSettle();
    expect(model.projects.all.single.items, isEmpty);
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    final saved = Projects(p.join(home.path, 'Homestow'))..load();
    expect(saved.all.single.items.single.text, 'Waves.');
    await t.tap(find.byTooltip('More'));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete…'));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete'));
    await t.pumpAndSettle();
    expect(model.projects.all, isEmpty);

    // Files: read ones open, programs are only shown.
    final note = File(p.join(home.path, 'n.md'))..createSync();
    final exe = File(p.join(home.path, 'n.exe'))..createSync();
    suite.did.clear();
    for (final f in [note, exe]) {
      expect(await model.openKept(Kept(title: 'f', link: stowLink('file://open', {'path': f.path}))),
          isNull);
    }
    expect(suite.did, [note.path, 'show ${exe.path}']);
    expect(await model.openKept(Kept(title: 'x', link: 'javascript:1')), contains('nothing to open'));

    final to = Directory(p.join(home.path, 'To'))..createSync();
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: BackupDialog(model: model, choose: () async => to.path))));
    await t.tap(find.text('Choose…'));
    await t.pumpAndSettle();
    await t.runAsync(() async {
      await t.tap(find.text('Back up'));
      for (var i = 0; i < 100 && model.lastBackup == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    });
    await t.pumpAndSettle();
    expect(find.text('Backed up'), findsOneWidget);
    expect(to.listSync().single.path, endsWith('.zip'));
    expect(Model(suite).backupTo, to.path);
    expect(t.takeException(), isNull);
  });
}
