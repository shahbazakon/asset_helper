// Kept for projects still running `flutter pub run asset_helper:clean`.
import 'dart:io';

import 'package:asset_helper/src/cli/cli.dart';

Future<void> main(List<String> args) async => exit(await runCli(['clean', ...args]));
