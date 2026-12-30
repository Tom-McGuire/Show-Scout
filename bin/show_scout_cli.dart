import 'dart:io';

import 'package:show_scout/cli/show_scout_cli_runner.dart';

Future<void> main(List<String> args) async {
  final runner = ShowScoutCliRunner();
  runner.installSignalHandlers();
  try {
    exitCode = await runner.run(args);
  } finally {
    await runner.disposeSignalHandlers();
  }
}
