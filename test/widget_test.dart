import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:power_scout/core/theme/app_theme.dart';
import 'package:power_scout/ui/view_models/power_scout_view_model.dart';
import 'package:power_scout/ui/views/main_screen.dart';

void main() {
  testWidgets('Power Scout renders main screen and loads Demo Study', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final vm = PowerScoutViewModel();
    addTearDown(vm.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: vm,
        child: MaterialApp(
          theme: AppTheme.darkTheme(),
          home: const MainScreen(),
        ),
      ),
    );

    expect(find.text('POWER SCOUT'), findsOneWidget);
    expect(find.text('Welcome to Power Scout'), findsOneWidget);

    // Load Demo Study
    await tester.tap(find.text('Load Demo'));
    await tester.pumpAndSettle();

    expect(vm.stats.trendCount, 14400);
    expect(vm.allEvents.length, 2);
    expect(vm.findings, isNotEmpty);

    // Switch to Timeline view
    await tester.tap(find.text('Timeline'));
    await tester.pumpAndSettle();
    expect(find.text('RMS Voltage (V)'), findsOneWidget);
    expect(find.text('RMS Current (A)'), findsOneWidget);
  });
}
