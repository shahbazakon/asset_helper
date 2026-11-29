/// All-in-one asset manager for Flutter projects.
///
/// Most people use the command line:
///
/// ```sh
/// dart run asset_helper            # register folders in pubspec + generate constants
/// dart run asset_helper doctor     # explain "Unable to load asset" before it happens
/// dart run asset_helper optimize   # shrink images, find duplicates
/// dart run asset_helper clean      # find unused assets
/// ```
///
/// This library exposes the same building blocks for scripts and tests.
library;

export 'src/asset.dart';
export 'src/backup.dart';
export 'src/config.dart';
export 'src/doctor.dart';
export 'src/dart_strings.dart';
export 'src/duplicates.dart';
export 'src/generator.dart';
export 'src/image_info.dart';
export 'src/naming.dart';
export 'src/optimizer.dart';
export 'src/pubspec.dart';
export 'src/scanner.dart';
export 'src/usage.dart';
export 'src/version.dart';
