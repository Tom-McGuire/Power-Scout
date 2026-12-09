import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:power_scout/core/standards/electrical_standard.dart';
import 'package:power_scout/core/theme/app_theme.dart';
import 'package:power_scout/domain/models/power_models.dart';
import 'package:power_scout/ui/view_models/power_scout_view_model.dart';
import 'package:power_scout/ui/views/main_screen.dart';
import 'package:power_scout/ui/views/widgets/import_preview_dialog.dart';
import 'package:power_scout/ui/views/widgets/timeline/oscilloscope_event_dialog.dart';
import 'package:power_scout/ui/views/widgets/user_manual_dialog.dart';

void main() {
  group('PowerScoutViewModel state & interactions', () {
    late PowerScoutViewModel vm;

    setUp(() {
      vm = PowerScoutViewModel();
    });

    tearDown(() => vm.dispose());

    test('loads Demo Study, switches standards, zooms, filters & manages notes', () {
      expect(vm.stats.hasData, isFalse);

      vm.loadDemoStudy();
      expect(vm.stats.hasData, isTrue);
      expect(vm.stats.trendCount, 14400);
      expect(vm.harmonicSpectrum.hasHarmonics, isTrue);
      expect(vm.harmonicSpectrum.hasSupraharmonics, isTrue);

      // Phase toggling never allows 0 active phases
      vm.togglePhase('L1');
      vm.togglePhase('L2');
      vm.togglePhase('L3');
      expect(vm.enabledPhases, {'N'});
      vm.togglePhase('N'); // blocked because last phase
      expect(vm.enabledPhases, {'N'});
      vm.togglePhase('L1');
      expect(vm.enabledPhases, {'N', 'L1'});

      // Band toggles
      expect(vm.showToleranceBands, isTrue);
      vm.toggleToleranceBands();
      expect(vm.showToleranceBands, isFalse);
      expect(vm.showMinMaxEnvelope, isTrue);
      vm.toggleMinMaxEnvelope();
      expect(vm.showMinMaxEnvelope, isFalse);

      // Zoom & reset
      final origStart = vm.viewStartMs;
      final origEnd = vm.viewEndMs;
      vm.zoomToRange(origStart + 60000, origStart + 360000);
      expect(vm.viewEndMs - vm.viewStartMs, 300000);
      vm.resetZoom();
      expect(vm.viewStartMs, origStart);
      expect(vm.viewEndMs, origEnd);

      // Standard switching recalculates findings
      vm.setStandard(ElectricalStandard.ansi120);
      expect(vm.standard.id, ElectricalStandard.ansi120.id);
      expect(vm.isDirty, isTrue);

      // Incident check
      final dip = vm.allEvents.first;
      vm.checkIncidentTime(dip.startMs, windowMinutes: 5);
      expect(vm.incidentResult?.hasAnomalies, isTrue);
      expect(vm.activeTab, PowerScoutTab.timeline);
      vm.clearIncidentCheck();
      expect(vm.incidentResult, isNull);

      // Timeline annotations
      vm.addAnnotation(timestampMs: dip.startMs, title: 'Mixer dropped');
      expect(vm.annotations.length, 1);
      vm.deleteAnnotation(vm.annotations.first.id);
      expect(vm.annotations, isEmpty);

      // Event filter & table pagination
      vm.setEventTypeFilter('DIP');
      expect(vm.eventTypeFilter, 'DIP');
      vm.loadTablePage(2);
      expect(vm.tablePage, 2);
      expect(vm.tableRows.length, PowerScoutViewModel.tablePageSize);

      // Clear resets workspace
      vm.clearProject();
      expect(vm.stats.hasData, isFalse);
    });
  });

  group('Power Scout UI Widget Coverage', () {
    testWidgets('navigates all 5 tabs in Demo Study with zero overflows (Dark & Light mode)',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final vm = PowerScoutViewModel()..loadDemoStudy();
      addTearDown(vm.dispose);

      // Test Dark Mode across all 5 tabs
      AppTheme.isDark = true;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: vm,
          child: MaterialApp(
            theme: AppTheme.darkTheme(),
            home: const MainScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Overview (includes ITIC curve)
      expect(find.textContaining('ITIC / CBEMA'), findsOneWidget);

      // 2. Timeline
      await tester.tap(find.text('Timeline'));
      await tester.pumpAndSettle();
      expect(find.text('RMS Voltage (V)'), findsOneWidget);
      expect(find.textContaining('+ Add Note'), findsOneWidget);

      // 3. Events (with type filter chips)
      await tester.tap(find.textContaining('Events ('));
      await tester.pumpAndSettle();
      expect(find.textContaining('ALL ('), findsOneWidget);

      // 4. Harmonics (H1-H50 + Supraharmonics toggle)
      await tester.tap(find.text('Harmonics'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Harmonics H1–H50'), findsOneWidget);
      await tester.tap(find.textContaining('Supraharmonics 2–30 kHz'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Peak switching noise'), findsOneWidget);

      // 5. Data Table
      await tester.tap(find.text('Data Table'));
      await tester.pumpAndSettle();
      expect(find.text('TIMESTAMP'), findsOneWidget);

      // 6. Verify Light Mode renders cleanly
      AppTheme.isDark = false;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: vm,
          child: MaterialApp(
            theme: AppTheme.lightTheme(),
            home: const MainScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      AppTheme.isDark = true;
    });

    testWidgets('OscilloscopeEventDialog opens in WaveShape ΔV mode and switches tabs cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final vm = PowerScoutViewModel()..loadDemoStudy();
      addTearDown(vm.dispose);

      final wsEvent = vm.allEvents.firstWhere((e) => e.eventType == 'WAVESHAPE');
      final wavePts = vm.loadWaveformForEvent(wsEvent);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: Scaffold(
            body: OscilloscopeEventDialog(
              event: wsEvent,
              waveformPoints: wavePts,
              hcyclePoints: const [],
              transientPoints: const [],
              nominalFrequencyHz: 50.0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Auto-selects WaveShape Deviation explainer on WAVESHAPE events
      expect(find.textContaining('WaveShape Deviation = Actual Voltage'), findsOneWidget);

      // Switch to Sine Wave + toggle Ideal Sine
      await tester.tap(find.textContaining('Sine Wave ('));
      await tester.pumpAndSettle();
      expect(find.text('Ideal Sine'), findsOneWidget);

      // Switch to 1MHz Transient tab
      await tester.tap(find.textContaining('1MHz Transient'));
      await tester.pumpAndSettle();
      expect(find.textContaining('No 1 MHz Transient capture'), findsOneWidget);
    });

    testWidgets('UserManualDialog and ImportPreviewDialog render and interact cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: const Scaffold(body: UserManualDialog()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('POWER SCOUT — USER MANUAL & FIELD GUIDE'), findsOneWidget);
      await tester.tap(find.text('Fluke File Reference'));
      await tester.pumpAndSettle();
      expect(find.textContaining('*_trend.txt'), findsOneWidget);

      final previews = [
        ImportFilePreview(
          filePath: '/tmp/Logger.029_trend.txt',
          filename: 'Logger.029_trend.txt',
          sizeBytes: 204800,
          category: FlukeFileCategory.trend,
          selected: true,
          detectedPhases: const ['L1', 'L2', 'L3', 'N'],
          estimatedRows: 600,
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: Scaffold(body: ImportPreviewDialog(previews: previews)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Logger.029_trend.txt'), findsOneWidget);
      expect(find.text('Import 1 File(s)'), findsOneWidget);
    });
  });
}
