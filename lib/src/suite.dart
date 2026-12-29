import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'native.dart';
import 'sqlite.dart';

enum StowApp {
  reelstow('Reelstow', 'Download video, music and podcasts', 0xFF4F7CFF),
  sitestow('Sitestow', 'Save websites and articles to read offline', 0xFF0F9D7A),
  libstow('Libstow', 'Wikipedia and other books, offline', 0xFF2E5EAA),
  findstow('Findstow', 'Search everything you keep', 0xFF8A4FD8),
  talestow('Talestow', 'Write stories', 0xFF265C52);

  const StowApp(this.title, this.about, this.colour);
  final String title, about;
  final int colour;
  String get page => 'https://github.com/EdwardSerfontein/$name';
}

class AppStatus {
  const AppStatus({this.installed = false, this.open = false, this.version = '', this.note = ''});
  final bool installed, open;
  final String version;

  /// What is in it or going on, in a few words. Empty when there is nothing to tell.
  final String note;
}

/// Something to go on with, opened by [link] in its app.
class Recent {
  const Recent(this.app, this.title, this.detail, this.link, this.at);
  final StowApp app;
  final String title, detail, link;
  final DateTime at;
}

class Snapshot {
  const Snapshot(this.apps, this.recent);
  final Map<StowApp, AppStatus> apps;
  final List<Recent> recent;
}

String _s(int n, String one, [String? many]) => '$n ${n == 1 ? one : many ?? '${one}s'}';

String _link(String start, Map<String, Object?> query) =>
    '$start?${query.entries.map((e) => '${e.key}=${Uri.encodeComponent('${e.value}')}').join('&')}';

/// The apps keep times in seconds or in milliseconds.
DateTime _time(Object? n) {
  final v = n is int ? n : 0;
  return DateTime.fromMillisecondsSinceEpoch(v < 100000000000 ? v * 1000 : v);
}

/// What the Stow apps keep on this computer. It is only read.
class Suite {
  Suite({Map<String, String>? environment, this.checkOpen = isOpen})
      : _env = environment ?? Platform.environment;
  final Map<String, String> _env;
  final bool Function(String) checkOpen;

  String get _local => _env['LOCALAPPDATA'] ?? '.';

  String home(String app) => switch (_env['${app.toUpperCase()}_HOME']) {
        final h? when h.isNotEmpty => h,
        _ => p.join(_local, app)
      };

  File program(StowApp app) =>
      File(p.join(_local, 'Programs', app.title, '${app.name}.exe'));

  /// Opens an app, or something in it. When it is open already it comes forward.
  Future<void> open(StowApp app, [String? link]) async {
    final exe = program(app);
    await Process.start(exe.path, [?link],
        workingDirectory: exe.parent.path, mode: ProcessStartMode.detached);
  }

  /// Opens a web page in the browser.
  Future<void> browse(String address) =>
      Process.start('rundll32', ['url.dll,FileProtocolHandler', address],
          mode: ProcessStartMode.detached);

  Snapshot read() {
    final recent = <Recent>[], apps = <StowApp, AppStatus>{};
    for (final app in StowApp.values) {
      final exe = program(app);
      if (!exe.existsSync()) {
        apps[app] = const AppStatus();
        continue;
      }
      final open = checkOpen(app.title);
      var note = '';
      try {
        final (n, r) = switch (app) {
          StowApp.reelstow => _reelstow(open),
          StowApp.sitestow => _sitestow(),
          StowApp.libstow => _libstow(open),
          StowApp.findstow => _findstow(),
          StowApp.talestow => _talestow(),
        };
        note = n;
        recent.addAll(r.take(2));
      } on Object {
        // Its data is being written, or is from a version with other data: opening still works.
      }
      apps[app] =
          AppStatus(installed: true, open: open, version: versionOf(exe), note: note);
    }
    recent.sort((a, b) => b.at.compareTo(a.at));
    return Snapshot(apps, recent.take(4).toList());
  }

  int _count(File db, String sql) => switch (readRows(db, sql)) {
        [[final int n, ...], ...] => n,
        _ => 0,
      };

  (String, List<Recent>) _reelstow(bool open) {
    final db = File(p.join(home('Reelstow'), 'reelstow.db'));
    final podcasts = File(p.join(home('Reelstow'), 'podcasts.db'));
    final going = _count(db,
        "SELECT COUNT(*) FROM downloads WHERE status IN ('queued','downloading','processing')");
    final paused = _count(db, "SELECT COUNT(*) FROM downloads WHERE status='paused'");
    final failed = _count(db, "SELECT COUNT(*) FROM downloads WHERE status='failed'");
    const fresh = 'FROM episodes e JOIN shows s ON s.id=e.show_id '
        'WHERE e.played=0 AND e.published>s.added_at';
    final episodes = _count(podcasts, 'SELECT COUNT(*) $fresh');
    return (
      [
        if (going > 0) open ? '$going downloading' : _s(going, 'download waiting', 'downloads waiting'),
        if (paused > 0) '$paused paused',
        if (failed > 0) '$failed failed',
        if (episodes > 0) _s(episodes, 'new episode'),
      ].join(' · '),
      [
        for (final r in readRows(podcasts,
            'SELECT e.id, e.title, s.title, e.published $fresh ORDER BY e.published DESC LIMIT 2'))
          Recent(StowApp.reelstow, '${r[1]}', 'New episode · ${r[2]}',
              _link('reelstow://episode', {'id': r[0]}), _time(r[3]))
      ]
    );
  }

  (String, List<Recent>) _sitestow() {
    final db = File(p.join(home('Sitestow'), 'reading.db'));
    final sites = _count(File(p.join(home('Sitestow'), 'sitestow.db')),
        'SELECT COUNT(*) FROM projects');
    final unread = _count(db, 'SELECT COUNT(*) FROM articles WHERE archived=0');
    return (
      [
        if (unread > 0) _s(unread, 'article to read', 'articles to read'),
        if (sites > 0) _s(sites, 'copied site'),
      ].join(' · '),
      [
        for (final r in readRows(
            db,
            'SELECT id, title, site, CAST(progress*100 AS INTEGER), COALESCE(opened_at, added_at) '
            'FROM articles WHERE archived=0 AND progress<0.97 ORDER BY 5 DESC LIMIT 2'))
          Recent(
              StowApp.sitestow,
              '${r[1]}',
              ['Article', if ('${r[2]}'.isNotEmpty) r[2], if (r[3] case final int n when n > 0) '$n% read']
                  .join(' · '),
              _link('sitestow://article', {'id': r[0]}),
              _time(r[4]))
      ]
    );
  }

  (String, List<Recent>) _libstow(bool open) {
    final db = File(p.join(home('Libstow'), 'libstow.db'));
    final ready = _count(db, "SELECT COUNT(*) FROM books WHERE state='ready'");
    final coming =
        _count(db, "SELECT COUNT(*) FROM books WHERE state IN ('downloading','queued')");
    final paused = _count(db, "SELECT COUNT(*) FROM books WHERE state='paused'");
    final updates = _count(db, 'SELECT COUNT(*) FROM updates');
    final names = {
      for (final r in readRows(db, "SELECT id, info FROM books WHERE state='ready'"))
        r[0]: '${(jsonDecode('${r[1]}') as Map)['title']}'
    };
    return (
      [
        if (ready > 0) _s(ready, 'book'),
        if (coming > 0)
          open ? '$coming downloading' : _s(coming, 'download waiting', 'downloads waiting'),
        if (paused > 0) '$paused paused',
        if (updates > 0) _s(updates, 'update'),
      ].join(' · '),
      [
        for (final r in readRows(
            db, 'SELECT book_id, path, title, MAX(at) FROM history GROUP BY book_id, path '
            'ORDER BY 4 DESC LIMIT 6'))
          if (names[r[0]] case final book?)
            Recent(StowApp.libstow, '${r[2]}'.split('/').last, 'Page · $book',
                _link('libstow://page', {'book': r[0], 'path': r[1]}), _time(r[3]))
      ]
    );
  }

  (String, List<Recent>) _findstow() {
    final db = File(p.join(home('Findstow'), 'findstow.db'));
    final notes = _count(db, "SELECT COUNT(*) FROM files WHERE kind='note'");
    final songs = _count(db, "SELECT COUNT(*) FROM files WHERE kind='media'");
    return (
      [
        if (notes > 0) _s(notes, 'note'),
        if (songs > 0) _s(songs, 'song or video', 'songs and videos'),
      ].join(' · '),
      []
    );
  }

  /// Talestow's folder with books: from its settings, else its folder in Documents.
  Directory get _books {
    final folder = home('Talestow'), settings = File(p.join(folder, 'settings.json'));
    if (settings.existsSync()) {
      final chosen = (jsonDecode(settings.readAsStringSync()) as Map)['library'];
      if (chosen is String && chosen.isNotEmpty) return Directory(chosen);
    }
    if ((_env['TALESTOW_HOME'] ?? '').isNotEmpty) return Directory(p.join(folder, 'Books'));
    final profile = _env['USERPROFILE'] ?? '.';
    return [
      for (final base in [_env['OneDrive'], profile])
        if (base != null) Directory(p.join(base, 'Documents', 'Talestow'))
    ].firstWhere((d) => d.existsSync(), orElse: () => Directory(p.join(profile, 'Documents', 'Talestow')));
  }

  (String, List<Recent>) _talestow() {
    final folder = _books;
    if (!folder.existsSync()) return ('The books folder isn\'t there: ${folder.path}', []);
    final now = DateTime.now();
    final day = '${now.year}-${'${now.month}'.padLeft(2, '0')}-${'${now.day}'.padLeft(2, '0')}';
    final recent = <Recent>[];
    var books = 0, today = 0;
    for (final d in folder.listSync().whereType<Directory>()) {
      final file = File(p.join(d.path, 'book.json'));
      if (!file.existsSync()) continue;
      books++;
      final Object? j;
      try {
        j = jsonDecode(file.readAsStringSync());
      } on FormatException {
        continue; // Talestow mends it from its backup
      }
      if (j is! Map) continue;
      if ((j['days'] as Map?)?[day] case final int n when n > 0) today += n;
      final scenes = [
        for (final c in (j['chapters'] as List? ?? []))
          for (final s in ((c as Map)['scenes'] as List? ?? [])) s as Map
      ];
      final lastId = j['lastScene'];
      final last = scenes.where((s) => s['id'] == lastId).firstOrNull ??
          scenes.firstOrNull;
      if (last == null) continue;
      final title = '${last['title'] ?? ''}'.trim();
      recent.add(Recent(
          StowApp.talestow,
          title.isEmpty ? 'Untitled scene' : title,
          'Scene · ${j['title'] ?? p.basename(d.path)}',
          _link('talestow://scene', {'book': p.basename(d.path), 'id': last['id']}),
          file.lastModifiedSync()));
    }
    recent.sort((a, b) => b.at.compareTo(a.at));
    return (
      [
        if (books > 0) _s(books, 'book'),
        if (today > 0) '${_s(today, 'word')} today',
      ].join(' · '),
      recent
    );
  }
}
