import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homestow/main.dart';
import 'package:homestow/src/suite.dart';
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
      await t.pumpWidget(HomestowApp(key: ValueKey(size), suite: suite, background: false));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: '$size');
    }
    t.view.physicalSize = const Size(1000, 760);
    await t.pumpAndSettle();
    await t.tap(find.text('Libstow'));
    await t.tap(find.text('Findstow'));
    await t.tap(find.text('Sea & Sky'));
    await t.sendKeyEvent(LogicalKeyboardKey.digit5);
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
}
