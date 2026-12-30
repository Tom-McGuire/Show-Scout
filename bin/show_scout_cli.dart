import 'dart:async';
import 'dart:io';

import 'package:show_scout/cli/show_scout_cli_runner.dart';

Future<void> main(List<String> args) async {
  final runner = ShowScoutCliRunner();
  runner.installSignalHandlers();
  try {
    exitCode = await runZoned(
      () => runner.run(args),
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => stderr.writeln(line),
      ),
    );
  } finally {
    await runner.disposeSignalHandlers();
  }
}
