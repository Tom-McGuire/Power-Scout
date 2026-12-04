import 'dart:async';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:provider/provider.dart';

import 'core/theme/app_theme.dart';
import 'ui/view_models/power_scout_view_model.dart';
import 'ui/views/main_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Safely initialize shared suite database (for live Dark/Light mode sync)
  try {
    await SharedDeviceDatabase.instance.init();
    final mode = await SharedDeviceDatabase.instance.getThemeMode();
    AppTheme.isDark = (mode != 'light');
  } catch (e) {
    debugPrint('Shared device database fallback: $e');
  }

  runApp(const PowerScoutApp());
}

class PowerScoutApp extends StatefulWidget {
  const PowerScoutApp({super.key});

  @override
  State<PowerScoutApp> createState() => _PowerScoutAppState();
}

class _PowerScoutAppState extends State<PowerScoutApp>
    with WidgetsBindingObserver {
  late final PowerScoutViewModel _viewModel;
  StreamSubscription<void>? _dbSub;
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
    _viewModel.shutdown();
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dbSub?.cancel();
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
