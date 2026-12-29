import 'dart:async';
import 'dart:isolate';
import 'dart:ui' show AppExitType;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'src/model.dart';
import 'src/projects.dart';
import 'src/stow_links.dart';
import 'src/suite.dart';
import 'src/ui/backup_dialog.dart';
import 'src/ui/projects_ui.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  final model = Model(Suite());
  // Links from the other apps, while Homestow is open and when it starts.
  const MethodChannel('homestow/native').setMethodCallHandler((call) async {
    if (call.method == 'open' && call.arguments is String) model.take(call.arguments as String);
  });
  args.forEach(model.take);
  runApp(HomestowApp(model: model));
}

class HomestowApp extends StatelessWidget {
  const HomestowApp({super.key, required this.model, this.background = true});
  final Model model;

  /// Off in tests: read at once, and not every few seconds.
  final bool background;

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) => ThemeData(
        useMaterial3: true,
        colorScheme:
            ColorScheme.fromSeed(seedColor: const Color(0xFFB05428), brightness: b));
    return MaterialApp(
        title: 'Homestow',
        debugShowCheckedModeBanner: false,
        theme: theme(Brightness.light),
        darkTheme: theme(Brightness.dark),
        home: HomePage(model: model, background: background));
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.model, required this.background});
  final Model model;
  final bool background;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Snapshot? _now;
  Timer? _timer;
  bool _reading = false;
  late final AppLifecycleListener _life;
  final _box = TextEditingController();
  Model get model => widget.model;
  Suite get suite => model.suite;

  @override
  void initState() {
    super.initState();
    model.addListener(_changed);
    model.incoming.addListener(_incoming);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _changed();
      _incoming();
    });
    _life = AppLifecycleListener(onResume: _start, onHide: () => _timer?.cancel());
    _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _life.dispose();
    _box.dispose();
    model.removeListener(_changed);
    model.incoming.removeListener(_incoming);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    final problem = model.problem;
    if (problem == null) return;
    model.problem = null;
    say(context, problem);
  }

  void _incoming() {
    final kept = model.incoming.value;
    if (kept == null || !mounted) return;
    model.incoming.value = null;
    Navigator.of(context).popUntil((r) => r.isFirst);
    keepIn(context, model, kept);
  }

  void _start() {
    _timer?.cancel();
    if (widget.background) {
      _timer = Timer.periodic(const Duration(seconds: 10), (_) => _read());
    }
    _read();
  }

  Future<void> _read() async {
    if (!widget.background) {
      _now = suite.read();
      return;
    }
    if (_reading) return;
    _reading = true;
    try {
      final now = await _readAside(suite);
      if (mounted) setState(() => _now = now);
    } finally {
      _reading = false;
    }
  }

  /// In an isolate, since a busy database can take a moment.
  static Future<Snapshot> _readAside(Suite suite) => Isolate.run(suite.read);

  Future<void> _open(StowApp app, [String? link]) async {
    try {
      if (_now?.apps[app]?.installed != true) {
        return await suite.browse(app.page);
      }
      await suite.open(app, link);
    } on Exception catch (e) {
      if (mounted) say(context, '${app.title} didn\'t open: $e');
      return;
    }
    if (model.closeAfter) {
      // Closing at once would keep the app from coming to the front.
      await Future<void>.delayed(const Duration(seconds: 2));
      await ServicesBinding.instance.exitApplication(AppExitType.required);
    } else if (widget.background) {
      Timer(const Duration(seconds: 3), _read);
    }
  }

  /// What the box can do with what is typed in it, the likeliest first.
  List<(String, StowApp, String)> get _choices {
    final typed = _box.text.trim();
    if (typed.isEmpty) return [];
    if (!isWebLink(typed) || typed.contains(RegExp(r'\s'))) {
      return [
        ('Search everything', StowApp.findstow, stowLink('findstow://search', {'q': typed}))
      ];
    }
    final video =
        ('Download with Reelstow', StowApp.reelstow, stowLink('reelstow://add', {'url': typed}));
    final article =
        ('Save the article', StowApp.sitestow, stowLink('sitestow://save', {'url': typed}));
    return isVideoLink(typed) ? [video, article] : [article, video];
  }

  Future<void> _send((String, StowApp, String) choice) async {
    final (_, app, link) = choice;
    if (_now?.apps[app]?.installed != true) {
      return say(context, '${app.title} isn\'t installed.');
    }
    setState(_box.clear);
    await _open(app, link);
  }

  Future<void> _newProject() async {
    final name = await askName(context, 'New project');
    if (name == null || !mounted) return;
    final project = Project(name);
    model.change(() => model.projects.all.add(project));
    showProject(context, model, project);
  }

  Widget _boxed(BuildContext context) {
    final choices = _choices;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      TextField(
        controller: _box,
        autofocus: true,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) {
          if (_choices.firstOrNull case final first?) _send(first);
        },
        decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            border: OutlineInputBorder(),
            hintText: 'Search everything, or paste a web address'),
      ),
      if (choices.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (i, c) in choices.indexed)
              i == 0
                  ? FilledButton(onPressed: () => _send(c), child: Text(c.$1))
                  : OutlinedButton(onPressed: () => _send(c), child: Text(c.$1)),
          ]),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final now = _now;
    final text = Theme.of(context).textTheme;
    return CallbackShortcuts(
      bindings: {
        for (final (i, app) in StowApp.values.indexed)
          for (final key in [
            LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i),
            LogicalKeyboardKey(LogicalKeyboardKey.numpad1.keyId + i),
          ])
            SingleActivator(key, control: true): () => _open(app),
      },
      child: Focus(
        child: Scaffold(
          body: now == null
              ? const Center(child: CircularProgressIndicator())
              : LayoutBuilder(builder: (context, box) {
                  final columns = (box.maxWidth / 310).floor().clamp(1, 3);
                  SliverGrid grid(double height, List<Widget> children) => SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          mainAxisExtent: MediaQuery.textScalerOf(context).scale(height),
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12),
                      delegate: SliverChildListDelegate(children));
                  return CustomScrollView(slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.all(24),
                      sliver: SliverMainAxisGroup(slivers: [
                        SliverToBoxAdapter(
                          child: Row(children: [
                            Text('Homestow', style: text.headlineMedium),
                            const SizedBox(width: 16),
                            const Expanded(
                                child: Text('Close after opening an app',
                                    textAlign: TextAlign.end)),
                            const SizedBox(width: 8),
                            Switch(
                                value: model.closeAfter,
                                onChanged: (v) =>
                                    model.saveSettings(() => model.closeAfter = v)),
                          ]),
                        ),
                        const SliverToBoxAdapter(child: SizedBox(height: 16)),
                        SliverToBoxAdapter(child: _boxed(context)),
                        const SliverToBoxAdapter(child: SizedBox(height: 16)),
                        grid(140, [
                          for (final (i, app) in StowApp.values.indexed)
                            _AppCard(
                                app: app,
                                number: i + 1,
                                status: now.apps[app]!,
                                onOpen: () => _open(app)),
                        ]),
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 28, bottom: 12),
                            child: Row(children: [
                              Expanded(child: Text('Projects', style: text.titleLarge)),
                              TextButton.icon(
                                  onPressed: _newProject,
                                  icon: const Icon(Icons.add),
                                  label: const Text('New project')),
                            ]),
                          ),
                        ),
                        SliverToBoxAdapter(
                          child: model.projects.all.isEmpty
                              ? const Text('A project gathers scenes, articles, book pages and '
                                  'podcast moments about one thing.')
                              : Wrap(spacing: 8, runSpacing: 8, children: [
                                  for (final x in model.projects.all)
                                    ActionChip(
                                        avatar: const Icon(Icons.folder_outlined, size: 18),
                                        label: Text(x.name),
                                        onPressed: () => showProject(context, model, x)),
                                ]),
                        ),
                        if (now.recent.isNotEmpty) ...[
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 28, bottom: 12),
                              child: Text('Carry on with', style: text.titleLarge),
                            ),
                          ),
                          SliverList.list(children: [
                            for (final r in now.recent)
                              Card(
                                margin: const EdgeInsets.only(bottom: 8),
                                clipBehavior: Clip.antiAlias,
                                child: ListTile(
                                  leading: Image.asset('assets/${r.app.name}.png', width: 32),
                                  title: Text(r.title,
                                      maxLines: 1, overflow: TextOverflow.ellipsis),
                                  subtitle: Text(r.detail,
                                      maxLines: 1, overflow: TextOverflow.ellipsis),
                                  trailing: IconButton(
                                      tooltip: 'Add to a project',
                                      onPressed: () => keepIn(
                                          context,
                                          model,
                                          Kept(title: r.title, from: r.detail, link: r.link)),
                                      icon: const Icon(Icons.create_new_folder_outlined)),
                                  onTap: () => _open(r.app, r.link),
                                ),
                              ),
                          ]),
                        ],
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 24),
                            child: Row(children: [
                              Expanded(
                                  child: Text(model.lastBackup == null
                                      ? 'Not backed up yet'
                                      : 'Backed up ${ago(model.lastBackup!)}')),
                              const SizedBox(width: 12),
                              OutlinedButton.icon(
                                  onPressed: () => showDialog<void>(
                                      context: context,
                                      barrierDismissible: false,
                                      builder: (_) => BackupDialog(model: model)),
                                  icon: const Icon(Icons.save_outlined),
                                  label: const Text('Back up…')),
                            ]),
                          ),
                        ),
                      ]),
                    ),
                  ]);
                }),
        ),
      ),
    );
  }
}

class _AppCard extends StatelessWidget {
  const _AppCard(
      {required this.app, required this.number, required this.status, required this.onOpen});
  final StowApp app;
  final int number;
  final AppStatus status;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), text = theme.textTheme;
    final state = !status.installed
        ? 'Not installed. Get it from GitHub.'
        : status.note;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Tooltip(
        waitDuration: const Duration(milliseconds: 700),
        message: status.installed
            ? '${app.title} ${status.version} (Ctrl+$number)'
            : app.page,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Opacity(
                    opacity: status.installed ? 1 : 0.4,
                    child: Image.asset('assets/${app.name}.png', width: 40)),
                const SizedBox(width: 12),
                Expanded(child: Text(app.title, style: text.titleLarge)),
                if (status.open)
                  Text('Open',
                      style: text.labelLarge?.copyWith(color: theme.colorScheme.primary)),
              ]),
              const SizedBox(height: 10),
              Text(app.about, maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 4),
              Flexible(
                child: Text(state,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
