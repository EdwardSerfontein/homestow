import 'package:material_ui/material_ui.dart';

import '../model.dart';
import '../projects.dart';
import '../stow_links.dart';
import '../suite.dart';

void say(BuildContext context, String text, {SnackBarAction? action}) =>
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text), action: action, persist: false));

Future<String?> askName(BuildContext context, String title, [String now = '']) async {
  final box = TextEditingController(text: now)
    ..selection = TextSelection(baseOffset: 0, extentOffset: now.length);
  final name = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
          controller: box,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Name'),
          onSubmitted: (v) => Navigator.pop(context, v)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(context, box.text), child: const Text('OK')),
      ],
    ),
  );
  final clean = name?.trim() ?? '';
  return clean.isEmpty ? null : clean;
}

/// Asks which project [kept] belongs in, and puts it there.
Future<void> keepIn(BuildContext context, Model model, Kept kept) async {
  final chosen = await showDialog<Object>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Add to a project'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: SizedBox(
            width: 420,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(kept.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium),
              if (kept.from.isNotEmpty)
                Text(kept.from, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall),
              if (kept.text.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(kept.text, maxLines: 4, overflow: TextOverflow.ellipsis),
              ],
            ]),
          ),
        ),
        for (final x in model.projects.all)
          ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: const Icon(Icons.folder_outlined),
              title: Text(x.name),
              onTap: () => Navigator.pop(context, x)),
        ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: const Icon(Icons.add),
            title: const Text('New project…'),
            onTap: () => Navigator.pop(context, true)),
      ],
    ),
  );
  if (chosen == null || !context.mounted) return;
  Project project;
  if (chosen is Project) {
    project = chosen;
  } else {
    final name = await askName(context, 'New project');
    if (name == null || !context.mounted) return;
    project = Project(name);
    model.projects.all.add(project);
  }
  var added = false;
  model.change(() => added = project.add(kept));
  say(context, added ? 'Added to ${project.name}' : 'That is in ${project.name} already',
      action: SnackBarAction(
          label: 'Show', onPressed: () => showProject(context, model, project)));
}

void showProject(BuildContext context, Model model, Project project) {
  if (!context.mounted) return;
  Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ProjectPage(model: model, project: project)));
}

/// Everything in a project, by the app it is in.
class ProjectPage extends StatelessWidget {
  const ProjectPage({super.key, required this.model, required this.project});
  final Model model;
  final Project project;

  Future<void> _book(BuildContext context) async {
    final books = model.suite.bookTitles();
    final chosen = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(title: const Text('Book in Talestow'), children: [
        if (books.isEmpty)
          const Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Text('There are no books in Talestow yet.')),
        for (final e in books.entries)
          ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: Text(e.value),
              trailing: e.key == project.book ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(context, e.key)),
        if (project.book.isNotEmpty)
          ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: const Text('No book'),
              onTap: () => Navigator.pop(context, '')),
      ]),
    );
    if (chosen != null) model.change(() => project.book = chosen);
  }

  Future<void> _menu(BuildContext context, String what) async {
    if (what == 'rename') {
      final name = await askName(context, 'Rename', project.name);
      if (name != null) model.change(() => project.name = name);
      return;
    }
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${project.name}?'),
        content: const Text('Only this list goes. The scenes, articles, pages and files in it '
            'stay in their apps.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
    Navigator.pop(context);
    model.change(() => model.projects.all.remove(project));
  }

  void _remove(BuildContext context, Kept k) {
    final at = project.items.indexOf(k);
    model.change(() => project.items.remove(k));
    say(context, 'Removed from ${project.name}',
        action: SnackBarAction(
            label: 'Undo', onPressed: () => model.change(() => project.items.insert(at, k))));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final (scenes, pins) = project.book.isEmpty
            ? (const <Kept>[], const <Kept>[])
            : model.suite.bookItems(project.book);
        final groups = <String, List<Widget>>{};
        void tile(String group, Kept k, {bool own = true}) =>
            (groups[group] ??= []).add(KeptTile(
                model: model, kept: k, onRemove: own ? () => _remove(context, k) : null));
        for (final k in scenes) {
          tile('Scenes', k, own: false);
        }
        for (final k in pins) {
          tile('Pinned in Talestow', k, own: false);
        }
        for (final app in StowApp.values) {
          for (final k in project.items.where((k) => k.app == app)) {
            tile('From ${app.title}', k);
          }
        }
        for (final k in project.items.where((k) => k.app == null)) {
          tile(k.file == null ? 'Links' : 'Files', k);
        }
        final book = model.suite.bookTitles()[project.book];
        return Scaffold(
          appBar: AppBar(title: Text(project.name), actions: [
            TextButton.icon(
                onPressed: () => _book(context),
                icon: const Icon(Icons.menu_book_outlined),
                label: Text(project.book.isEmpty
                    ? 'Choose its book'
                    : book ?? '${project.book} (not found)')),
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (v) => _menu(context, v),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rename', child: Text('Rename…')),
                PopupMenuItem(value: 'delete', child: Text('Delete…')),
              ],
            ),
          ]),
          body: groups.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                        'Nothing here yet.\n\nChoose “Add to a project” on a search result in '
                        'Findstow, an article in Sitestow, a page in Libstow or an episode in '
                        'Reelstow. A book you choose above adds its scenes and pins.',
                        textAlign: TextAlign.center),
                  ),
                )
              : ListView(padding: const EdgeInsets.all(24), children: [
                  for (final g in groups.entries) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(g.key, style: Theme.of(context).textTheme.titleMedium),
                    ),
                    ...g.value,
                    const SizedBox(height: 20),
                  ],
                ]),
        );
      });
}

class KeptTile extends StatelessWidget {
  const KeptTile({super.key, required this.model, required this.kept, this.onRemove});
  final Model model;
  final Kept kept;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 8),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: kept.app != null
              ? Image.asset('assets/${kept.app!.name}.png', width: 32)
              : Icon(isWebLink(kept.link) ? Icons.link : Icons.insert_drive_file_outlined),
          title: Text(kept.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: kept.from.isEmpty && kept.text.isEmpty
              ? null
              : Text([kept.from, kept.text].where((s) => s.isNotEmpty).join('\n'),
                  maxLines: 4, overflow: TextOverflow.ellipsis),
          trailing: onRemove == null
              ? null
              : IconButton(
                  tooltip: 'Remove from the project',
                  onPressed: onRemove,
                  icon: const Icon(Icons.close)),
          onTap: () async {
            final problem = await model.openKept(kept);
            if (problem != null && context.mounted) say(context, problem);
          },
        ),
      );
}
