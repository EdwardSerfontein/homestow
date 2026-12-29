import 'dart:isolate';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../backup.dart';
import '../model.dart';
import '../suite.dart';

String ago(DateTime then) {
  final now = DateTime.now();
  final days =
      DateTime(now.year, now.month, now.day).difference(DateTime(then.year, then.month, then.day)).inDays;
  return switch (days) { <= 0 => 'today', 1 => 'yesterday', _ => '$days days ago' };
}

class BackupDialog extends StatefulWidget {
  const BackupDialog({super.key, required this.model, this.choose = getDirectoryPath});
  final Model model;
  final Future<String?> Function() choose;

  @override
  State<BackupDialog> createState() => _BackupDialogState();
}

class _BackupDialogState extends State<BackupDialog> {
  bool _busy = false;
  BackupResult? _done;
  String? _problem;
  Model get model => widget.model;

  Future<void> _choose() async {
    final to = await widget.choose();
    if (to != null) setState(() => model.saveSettings(() => model.backupTo = to));
  }

  static Future<BackupResult> _aside(Suite suite, String to) =>
      Isolate.run(() => backUp(suite, to));

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final done = await _aside(model.suite, model.backupTo);
      model.saveSettings(() => model.lastBackup = DateTime.now());
      if (mounted) setState(() => _done = done);
    } on Object catch (e) {
      if (mounted) setState(() => _problem = 'No backup was made. $e');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final done = _done, scheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(done == null ? 'Back up everything' : 'Backed up'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: done != null
                    ? [
                        Text('${done.files} files, ${(done.bytes / 1e6).toStringAsFixed(1)} MB, '
                            'checked by reading them back.'),
                        const SizedBox(height: 8),
                        SelectableText(done.file),
                        if (done.problems.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          Text('Not included:', style: TextStyle(color: scheme.error)),
                          for (final x in done.problems.take(20)) Text(x),
                        ],
                      ]
                    : [
                        const Text('Puts your books, saved articles, highlights, projects, '
                            'podcasts, transcripts, lists and settings in one file.\n\n'
                            'Not in it, because they can be downloaded again: Libstow\'s books, '
                            'copied websites, videos and music.'),
                        const SizedBox(height: 16),
                        Row(children: [
                          Expanded(
                              child: Text(model.backupTo.isEmpty
                                  ? 'Choose a folder, best on another drive.'
                                  : 'To ${model.backupTo}')),
                          TextButton(
                              onPressed: _busy ? null : _choose, child: const Text('Choose…')),
                        ]),
                        if (_busy) ...[
                          const SizedBox(height: 16),
                          const LinearProgressIndicator(),
                        ],
                        if (_problem != null) ...[
                          const SizedBox(height: 16),
                          Text(_problem!, style: TextStyle(color: scheme.error)),
                        ],
                      ]),
          ),
        ),
        actions: [
          if (done != null)
            TextButton(
                onPressed: () => model.suite.reveal(done.file),
                child: const Text('Show in folder')),
          TextButton(
              onPressed: _busy ? null : () => Navigator.pop(context),
              child: const Text('Close')),
          if (done == null)
            FilledButton(
                onPressed: _busy || model.backupTo.isEmpty ? null : _run,
                child: const Text('Back up')),
        ],
      ),
    );
  }
}
