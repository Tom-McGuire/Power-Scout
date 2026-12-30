import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:provider/provider.dart';

import 'cli/power_scout_cli_runner.dart';
import 'core/standards/electrical_standard.dart';
import 'core/theme/app_theme.dart';
import 'ui/view_models/power_scout_view_model.dart';
import 'ui/views/main_screen.dart';

class PowerScoutLaunchConfig {
  final String? dataDir;
  final int controlPort;
  final String controlHost;
  final String? controlToken;

  const PowerScoutLaunchConfig({
    this.dataDir,
    this.controlPort = SuiteControlPorts.powerScout,
    this.controlHost = '127.0.0.1',
    this.controlToken,
  });

  static PowerScoutLaunchConfig parse(List<String> args) {
    String? dataDir;
    int controlPort = SuiteControlPorts.powerScout;
    String controlHost = '127.0.0.1';
    String? controlToken;

    for (int i = 0; i < args.length; i++) {
      final arg = args[i];
      String? nextVal() => (i + 1 < args.length) ? args[++i] : null;

      if (arg == '--data-dir') {
        dataDir = nextVal();
      } else if (arg.startsWith('--data-dir=')) {
        dataDir = arg.substring('--data-dir='.length);
      } else if (arg == '--control-port') {
        final raw = nextVal();
        final parsed = raw != null ? int.tryParse(raw) : null;
        if (parsed != null && parsed > 0) controlPort = parsed;
      } else if (arg.startsWith('--control-port=')) {
        final parsed = int.tryParse(arg.substring('--control-port='.length));
        if (parsed != null && parsed > 0) controlPort = parsed;
      } else if (arg == '--control-host') {
        controlHost = nextVal() ?? controlHost;
      } else if (arg.startsWith('--control-host=')) {
        controlHost = arg.substring('--control-host='.length);
      } else if (arg == '--control-token') {
        controlToken = nextVal();
      } else if (arg.startsWith('--control-token=')) {
        controlToken = arg.substring('--control-token='.length);
      }
    }

    return PowerScoutLaunchConfig(
      dataDir: dataDir,
      controlPort: controlPort,
      controlHost: controlHost,
      controlToken: controlToken,
    );
  }
}

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final config = PowerScoutLaunchConfig.parse(args);
  if (config.dataDir != null && config.dataDir!.trim().isNotEmpty) {
    SuitePaths.setDataDirOverride(config.dataDir!.trim());
  }

  // Safely initialize shared suite database (for live Dark/Light mode sync)
  try {
    await SharedDeviceDatabase.instance.init();
    final mode = await SharedDeviceDatabase.instance.getThemeMode();
    AppTheme.isDark = (mode != 'light');
  } catch (e) {
    debugPrint('Shared device database fallback: $e');
  }

  // Initialize shared fixture power database (Issue #1: fixture_power.db)
  try {
    await SharedFixturePowerDatabase.instance.init();
  } catch (e) {
    debugPrint('Shared fixture power database fallback: $e');
  }

  runApp(PowerScoutApp(launchConfig: config));
}

class PowerScoutApp extends StatefulWidget {
  final PowerScoutLaunchConfig launchConfig;

  const PowerScoutApp({
    super.key,
    this.launchConfig = const PowerScoutLaunchConfig(),
  });

  @override
  State<PowerScoutApp> createState() => _PowerScoutAppState();
}

class _PowerScoutAppState extends State<PowerScoutApp>
    with WidgetsBindingObserver {
  late final PowerScoutViewModel _viewModel;
  StreamSubscription<void>? _dbSub;
  SuiteControlServer? _controlServer;
  String _themeMode = AppTheme.isDark ? 'dark' : 'light';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _viewModel = PowerScoutViewModel();
    _syncTheme();
    _dbSub = SharedDeviceDatabase.instance.onDatabaseChanged.listen(
      (_) => _syncTheme(),
    );
    _startControlServer();
  }

  Future<void> _startControlServer() async {
    final cfg = widget.launchConfig;
    final server = SuiteControlServer(
      appId: 'power-scout',
      version: powerScoutAppVersion,
      port: cfg.controlPort,
      host: cfg.controlHost,
      mode: 'gui',
      authToken: cfg.controlToken,
      runtimeRegistry: SuiteRuntimeRegistry(),
      onStatus: () => {
        'study_name': _viewModel.meta.siteName,
        'standard_id': _viewModel.standard.id,
        'standard_label': _viewModel.standard.shortLabel,
        'active_tab': _viewModel.activeTab.name,
        'trend_count': _viewModel.stats.trendCount,
        'event_count': _viewModel.allEvents.where((e) => !e.isCanceled).length,
        'finding_count': _viewModel.findings.length,
        'critical_count': _viewModel.criticalCount,
        'warning_count': _viewModel.warningCount,
        'is_busy': _viewModel.isBusy,
        'is_dirty': _viewModel.isDirty,
        'saved_project_path': _viewModel.savedProjectPath,
        'data_dir': SuitePaths.rootDataDir(),
      },
      onCapabilities: () => {
        'app_id': 'power-scout',
        'version': powerScoutAppVersion,
        'control_port': cfg.controlPort,
        'actions': ['open_study', 'load_demo', 'set_standard'],
        'standards': ElectricalStandard.presets.map((s) => s.id).toList(),
      },
      onResults: () => {
        'study_name': _viewModel.meta.siteName,
        'standard_id': _viewModel.standard.id,
        'trend_count': _viewModel.stats.trendCount,
        'critical_count': _viewModel.criticalCount,
        'warning_count': _viewModel.warningCount,
        'findings': _viewModel.findings
            .map(
              (f) => {
                'timestamp_ms': f.timestampMs,
                'category': f.category,
                'severity': f.severity.name,
                'headline': f.headline,
                'what_happened': f.whatHappened,
              },
            )
            .toList(),
        'events_count': _viewModel.allEvents.where((e) => !e.isCanceled).length,
      },
      onAction: (actionName, params) async {
        switch (actionName) {
          case 'load_demo':
            _viewModel.loadDemoStudy();
            return {'loaded': true, 'study_name': _viewModel.meta.siteName};
          case 'open_study':
            final path = params['path']?.toString();
            if (path == null || path.isEmpty) {
              throw ArgumentError('Missing required param "path".');
            }
            _viewModel.openProjectFile(path);
            return {'opened': path, 'study_name': _viewModel.meta.siteName};
          case 'set_standard':
            final id = params['standard_id']?.toString();
            if (id == null || id.isEmpty) {
              throw ArgumentError('Missing required param "standard_id".');
            }
            _viewModel.setStandard(ElectricalStandard.byId(id));
            return {'standard_id': _viewModel.standard.id};
          default:
            throw UnsupportedError('Unknown action: $actionName');
        }
      },
      onShutdown: () async {
        await _teardownServices();
        exit(0);
      },
    );

    try {
      await server.start();
      _controlServer = server;
    } catch (e) {
      debugPrint('SuiteControlServer failed to bind on ${cfg.controlPort}: $e');
    }
  }

  Future<void> _teardownServices() async {
    try {
      await _controlServer?.stop();
      _controlServer = null;
    } catch (_) {}
    try {
      SharedFixturePowerDatabase.instance.close();
    } catch (_) {}
    try {
      SharedDeviceDatabase.instance.close();
    } catch (_) {}
    _viewModel.shutdown();
  }

  Future<void> _syncTheme() async {
    try {
      if (!SharedDeviceDatabase.instance.isInitialized) return;
      final mode = await SharedDeviceDatabase.instance.getThemeMode();
      if (mounted && mode != _themeMode) {
        setState(() {
          _themeMode = mode;
          AppTheme.isDark = (mode == 'dark');
        });
      }
    } catch (_) {}
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await _teardownServices();
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dbSub?.cancel();
    _controlServer?.stop();
    _viewModel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: _viewModel,
      child: MaterialApp(
        title: 'Power Scout',
        debugShowCheckedModeBanner: false,
        themeMode: AppTheme.isDark ? ThemeMode.dark : ThemeMode.light,
        theme: AppTheme.lightTheme(),
        darkTheme: AppTheme.darkTheme(),
        home: KeyedSubtree(
          key: ValueKey(_themeMode),
          child: const MainScreen(),
        ),
      ),
    );
  }
}
