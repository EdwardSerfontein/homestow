import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'stow_links.dart';
import 'suite.dart';

String _str(Object? o) => o is String ? o : '';
Iterable<Map<String, dynamic>> _maps(Object? o) =>
    o is List ? o.whereType<Map<String, dynamic>>() : const [];

/// Something kept in a project: a scene, a page, an article, a moment in a podcast, a file…
class Kept {
  Kept({required this.title, this.from = '', this.text = '', this.link = '', DateTime? at})
      : at = at ?? DateTime.now();
  final String title, from, text, link;
  final DateTime at;

  /// The app it opens in, by its link.
  StowApp? get app {
    final scheme = Uri.tryParse(link)?.scheme;
    return StowApp.values.where((a) => a.name == scheme).firstOrNull;
  }

  /// The file it is, for notes and songs from Findstow.
  String? get file => stowValue(link, 'file://open', 'path');

  /// From a `homestow://add?title=…&from=…&text=…&link=…` link.
  static Kept? parse(String link) {
    final title = stowValue(link, 'homestow://add', 'title');
    if (title == null) return null;
    String v(String name) => stowValue(link, 'homestow://add', name) ?? '';
    return Kept(title: title, from: v('from'), text: v('text'), link: v('link'));
  }

  Kept.fromJson(Map<String, dynamic> j)
      : title = _str(j['title']),
        from = _str(j['from']),
        text = _str(j['text']),
        link = _str(j['link']),
        at = DateTime.tryParse(_str(j['at'])) ?? DateTime(2026);
  Map<String, dynamic> toJson() => {
        'title': title,
        if (from.isNotEmpty) 'from': from,
        if (text.isNotEmpty) 'text': text,
        if (link.isNotEmpty) 'link': link,
        'at': at.toIso8601String(),
      };

  bool same(Kept o) => o.link == link && o.text == text && o.title == title;
}

class Project {
  Project(this.name, {String? id, this.book = '', List<Kept>? items})
      : id = id ?? Random.secure().nextInt(1 << 32).toRadixString(36),
        items = items ?? [];
  final String id;
  String name;

  /// The folder name of a book in Talestow whose scenes and pins belong to it.
  String book;
  final List<Kept> items;

  /// False when it is in there already.
  bool add(Kept k) {
    if (items.any(k.same)) return false;
    items.insert(0, k);
    return true;
  }
}

/// The projects, in one file that only Homestow writes.
class Projects {
  Projects(String folder) : _file = File(p.join(folder, 'projects.json'));
  final File _file;
  final all = <Project>[];

  /// Reads the file, or the copy before the last change when it is damaged.
  /// Returns what to tell the person, if anything.
  String? load() {
    all.clear();
    final old = File('${_file.path}.bak');
    if (!_file.existsSync() && !old.existsSync()) return null;
    for (final f in [_file, old]) {
      try {
        final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
        all.addAll([
          for (final m in _maps(j['projects']))
            Project(_str(m['name']),
                id: _str(m['id']),
                book: _str(m['book']),
                items: [for (final i in _maps(m['items'])) Kept.fromJson(i)])
        ]);
        return f == _file ? null : 'The list of projects was damaged. The copy before it is shown.';
      } on Object {
        continue;
      }
    }
    // Kept, so that saving doesn't write over it.
    final aside = '${_file.path}.damaged-${DateTime.now().millisecondsSinceEpoch}';
    if (_file.existsSync()) _file.renameSync(aside);
    return 'The list of projects can\'t be read. It is kept as $aside';
  }

  void save() {
    _file.parent.createSync(recursive: true);
    final fresh = File('${_file.path}.new');
    fresh.writeAsStringSync(
        const JsonEncoder.withIndent(' ').convert({
          'app': 'Homestow',
          'projects': [
            for (final x in all)
              {
                'id': x.id,
                'name': x.name,
                if (x.book.isNotEmpty) 'book': x.book,
                'items': x.items,
              }
          ],
        }),
        flush: true);
    if (_file.existsSync()) _file.copySync('${_file.path}.bak');
    fresh.renameSync(_file.path);
  }
}
