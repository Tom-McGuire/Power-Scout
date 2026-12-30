import 'dart:io';

import 'package:power_scout/cli/power_scout_cli_runner.dart';

Future<void> main(List<String> args) async {
  final runner = PowerScoutCliRunner();
  runner.installSignalHandlers();
  try {
    exitCode = await runner.run(args);
  } finally {
    await runner.disposeSignalHandlers();
  }
}
