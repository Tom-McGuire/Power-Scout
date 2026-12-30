import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:network_suite_shared/network_suite_shared_core.dart';
import 'package:path/path.dart' as p;
import 'package:power_scout/cli/power_scout_cli_runner.dart';
import 'package:power_scout/data/database/pscout_database.dart';
import 'package:power_scout/data/services/demo_study_generator.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('power_scout_cli_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  Future<({int code, Map<String, dynamic> json, String rawOut, String rawErr})>
  runCli(List<String> args) async {
    final outBuf = StringBuffer();
    final errBuf = StringBuffer();
    final runner = PowerScoutCliRunner(
      outSink: outBuf,
      errSink: errBuf,
      hasTerminal: false,
    );
    final code = await runner.run(args);
    final rawOut = outBuf.toString().trim();
    Map<String, dynamic> decoded = {};
    if (rawOut.startsWith('{')) {
      decoded = jsonDecode(rawOut) as Map<String, dynamic>;
    }
    return (
      code: code,
      json: decoded,
      rawOut: rawOut,
      rawErr: errBuf.toString().trim(),
    );
  }

  test('version and capabilities return valid JSON envelopes', () async {
    final ver = await runCli(['version']);
    expect(ver.code, 0);
    expect(ver.json['ok'], isTrue);
    expect(ver.json['appId'], 'power-scout');
    expect(ver.json['data']['version'], powerScoutAppVersion);

    final caps = await runCli(['capabilities']);
    expect(caps.code, 0);
    expect(caps.json['ok'], isTrue);
    expect(caps.json['data']['defaultControlPort'], SuiteControlPorts.powerScout);
    final commandNames = (caps.json['data']['commands'] as List)
        .map((c) => (c as Map)['name'])
        .toList();
    expect(
      commandNames,
      containsAll(['classify', 'analyze', 'events', 'correlate', 'export', 'gui']),
    );
  });

  test('classify, analyze, events, correlate, and export end-to-end', () async {
    // Write minimal synthetic Fluke trend + event files
    final trendFile = File(p.join(tempDir.path, 'SiteA_(SN 12345)_trend.txt'));
    trendFile.writeAsStringSync(
      'Start,Stop,V1_RMS Avg [V],V1_RMS Min [V],V1_RMS Max [V],I1_RMS Avg [A],Frequency Avg [Hz],V1_THD Avg [%],PF Total Avg [],P Total Avg [W]\n'
      '2026-05-12 10:00:00.000,2026-05-12 10:00:01.000,231.0,230.5,231.5,12.0,50.01,2.1,0.96,2660\n'
      '2026-05-12 10:00:01.000,2026-05-12 10:00:02.000,230.8,230.2,231.2,12.1,50.00,2.2,0.96,2680\n',
    );
    final eventFile = File(p.join(tempDir.path, 'SiteA_(SN 12345)_event.txt'));
    eventFile.writeAsStringSync(
      'ID,Start,Stop,type,channel,value,depth,severity,order\n'
      '1,2026-05-12 10:00:01.200,2026-05-12 10:00:01.350,DIP,1,175.0,55.0,HIGH,0\n',
    );

    // 1. classify
    final cls = await runCli(['classify', '--path', tempDir.path]);
    expect(cls.code, 0);
    expect(cls.json['ok'], isTrue);
    expect(cls.json['data']['count'], 2);

    // 2. analyze + --save-study
    final studyPath = p.join(tempDir.path, 'site_a.pscout');
    final ana = await runCli([
      'analyze',
      '--input',
      tempDir.path,
      '--standard',
      'auto',
      '--save-study',
      studyPath,
    ]);
    expect(ana.code, 0);
    expect(ana.json['ok'], isTrue);
    expect(ana.json['data']['verdict'], 'CRITICAL');
    expect(ana.json['data']['standard']['id'], 'en50160_230_50');
    expect(File(studyPath).existsSync(), isTrue);

    // 3. events
    final ev = await runCli(['events', '--study', studyPath, '--type', 'DIP']);
    expect(ev.code, 0);
    expect(ev.json['data']['count'], 1);
    expect(ev.json['data']['events'][0]['event_type'], 'DIP');

    // 4. correlate
    final corr = await runCli([
      'correlate',
      '--study',
      studyPath,
      '--at',
      '2026-05-12T10:00:01.250',
      '--window-sec',
      '60',
    ]);
    expect(corr.code, 0);
    expect(corr.json['data']['correlated'], isTrue);
    expect((corr.json['data']['nearby_events'] as List).length, 1);

    // 5. export markdown + csv
    final mdOut = p.join(tempDir.path, 'report.md');
    final expMd = await runCli([
      'export',
      '--study',
      studyPath,
      '--format',
      'markdown',
      '--out',
      mdOut,
    ]);
    expect(expMd.code, 0);
    expect(File(mdOut).existsSync(), isTrue);
    expect(File(mdOut).readAsStringSync(), contains('CRITICAL ISSUES DETECTED'));

    final expCsv = await runCli([
      'export',
      '--study',
      studyPath,
      '--format',
      'csv',
    ]);
    expect(expCsv.code, 0);
    expect(expCsv.json['data']['content'], contains('PQ_EVENT'));
  });

  test('gui status connects to live SuiteControlServer on ephemeral port', () async {
    final dbPath = p.join(tempDir.path, 'demo.pscout');
    final db = PscoutDatabase()..openNewWorkingSession();
    DemoStudyGenerator.populateDemoStudy(db);
    db.saveToFile(dbPath);
    db.close();

    final server = SuiteControlServer(
      appId: 'power-scout',
      version: powerScoutAppVersion,
      port: 0,
      onStatus: () => {'study_name': 'Demo Venue', 'trend_count': 14400},
      onResults: () => {'critical_count': 2},
    );
    await server.start();
    try {
      final res = await runCli([
        '--control-port',
        '${server.boundPort}',
        'gui',
        'status',
      ]);
      expect(res.code, 0);
      expect(res.json['ok'], isTrue);
      expect(res.json['data']['study_name'], 'Demo Venue');

      final res2 = await runCli([
        '--control-port',
        '${server.boundPort}',
        'gui',
        'results',
      ]);
      expect(res2.code, 0);
      expect(res2.json['data']['critical_count'], 2);
    } finally {
      await server.stop();
    }
  });
}
