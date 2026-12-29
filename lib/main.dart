import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show AppExitType;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'src/suite.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(HomestowApp(suite: Suite()));
}

class HomestowApp extends StatelessWidget {
  const HomestowApp({super.key, required this.suite, this.background = true});
  final Suite suite;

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
        home: HomePage(suite: suite, background: background));
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.suite, required this.background});
  final Suite suite;
  final bool background;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Snapshot? _now;
  Timer? _timer;
  bool _reading = false, _closeAfter = false;
  late final AppLifecycleListener _life;
  File get _settings => File(p.join(widget.suite.home('Homestow'), 'settings.json'));

  @override
  void initState() {
    super.initState();
    try {
      _closeAfter = (jsonDecode(_settings.readAsStringSync()) as Map)['closeAfter'] == true;
    } on Object {
      // Not saved yet.
    }
    _life = AppLifecycleListener(onResume: _start, onHide: () => _timer?.cancel());
    _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _life.dispose();
    super.dispose();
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
      _now = widget.suite.read();
      return;
    }
    if (_reading) return;
    _reading = true;
    try {
      final now = await _readAside(widget.suite);
      if (mounted) setState(() => _now = now);
    } finally {
      _reading = false;
    }
  }

  /// In an isolate, since a busy database can take a moment.
  static Future<Snapshot> _readAside(Suite suite) => Isolate.run(suite.read);

  void _say(String text) => ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _open(StowApp app, [String? link]) async {
    try {
      if (_now?.apps[app]?.installed != true) {
        return await widget.suite.browse(app.page);
      }
      await widget.suite.open(app, link);
    } on Exception catch (e) {
      if (mounted) _say('${app.title} didn\'t open: $e');
      return;
    }
    if (_closeAfter) {
      // Closing at once would keep the app from coming to the front.
      await Future<void>.delayed(const Duration(seconds: 2));
      await ServicesBinding.instance.exitApplication(AppExitType.required);
    } else if (widget.background) {
      Timer(const Duration(seconds: 3), _read);
    }
  }

  void _setCloseAfter(bool on) {
    setState(() => _closeAfter = on);
    try {
      _settings.parent.createSync(recursive: true);
      _settings.writeAsStringSync(jsonEncode({'closeAfter': on}));
    } on FileSystemException catch (e) {
      _say('This choice couldn\'t be saved: ${e.message}');
    }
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
            SingleActivator(key): () => _open(app),
      },
      child: Focus(
        autofocus: true,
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
                            Switch(value: _closeAfter, onChanged: _setCloseAfter),
                          ]),
                        ),
                        const SliverToBoxAdapter(child: SizedBox(height: 16)),
                        grid(140, [
                          for (final (i, app) in StowApp.values.indexed)
                            _AppCard(
                                app: app,
                                number: i + 1,
                                status: now.apps[app]!,
                                onOpen: () => _open(app)),
                        ]),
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
                                  onTap: () => _open(r.app, r.link),
                                ),
                              ),
                          ]),
                        ],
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
            ? '${app.title} ${status.version} (key $number)'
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
