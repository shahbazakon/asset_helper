# asset_helper

[![pub package](https://img.shields.io/pub/v/asset_helper.svg)](https://pub.dev/packages/asset_helper)
[![pub points](https://img.shields.io/pub/points/asset_helper)](https://pub.dev/packages/asset_helper/score)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

One command for everything around Flutter assets.

```sh
dart run asset_helper
```

That single command scans your `assets/` folder, adds every missing folder to
`pubspec.yaml` for you, and generates type-safe constants so you write
`Image.asset(Assets.imagesLogo)` instead of `Image.asset('assets/images/logo.png')`
and never see `Unable to load asset` again.

| You want to… | Run |
|---|---|
| Generate constants + fix `pubspec.yaml` | `dart run asset_helper` |
| Understand why an asset does not load | `dart run asset_helper doctor` |
| Make the app smaller | `dart run asset_helper optimize --apply` |
| Find assets nobody uses | `dart run asset_helper clean` |
| Stop typing paths in existing code | `dart run asset_helper migrate --apply` |

No configuration is required. Pure Dart, no `build_runner`, no native binaries.

---

## Contents

1. [Quick start](#quick-start)
2. [Using the constants](#using-the-constants)
3. [Adding or renaming an asset](#adding-or-renaming-an-asset)
4. [Commands](#commands)
5. ["Unable to load asset" and other classic mistakes](#unable-to-load-asset-and-other-classic-mistakes)
6. [Images for every screen density (2.0x, 3.0x)](#images-for-every-screen-density-20x-30x)
7. [Fonts](#fonts)
8. [Keep the app small](#keep-the-app-small)
9. [Configuration](#configuration)
10. [Output styles](#output-styles)
11. [Using it in CI](#using-it-in-ci)
12. [Migrating](#migrating)
13. [How it compares](#how-it-compares)
14. [FAQ](#faq)

---

## Quick start

**1. Add the package** as a dev dependency (it never ships inside your app):

```sh
dart pub add --dev asset_helper
```

It works with Flutter 3.16 and newer (Dart 3.2 and up) on macOS, Linux and
Windows, and needs nothing installed besides the Dart or Flutter SDK you
already have.

**2. Put your files in an `assets/` folder** next to `pubspec.yaml`. Sub-folders
are fine:

```
my_app/
  pubspec.yaml
  assets/
    images/
      logo.png
      onboarding/
        step_1.png
    icons/
      home.svg
```

**3. Run it:**

```sh
dart run asset_helper
```

```
✓ pubspec.yaml: added - assets/icons/
✓ pubspec.yaml: added - assets/images/
✓ pubspec.yaml: added - assets/images/onboarding/
  → pubspec.yaml changed: do a hot restart (or stop and re-run the app), hot reload is not enough.
✓ 3 assets (241.0 KB) → lib/gen/assets.gen.dart

  Use it:  import 'package:my_app/gen/assets.gen.dart';
           Image.asset(Assets.imagesLogo)
```

The generated file looks like this:

```dart
class Assets {
  Assets._();

  /// `assets/icons/home.svg` · 1.2 KB · 24x24
  static const String iconsHome = 'assets/icons/home.svg';

  /// `assets/images/logo.png` · 47.1 KB · 512x512
  static const String imagesLogo = 'assets/images/logo.png';

  /// `assets/images/onboarding/step_1.png` · 192.7 KB · 1080x1920
  static const String imagesOnboardingStep1 = 'assets/images/onboarding/step_1.png';

  /// Every asset path, e.g. for precaching.
  static const List<String> all = [
    iconsHome,
    imagesLogo,
    imagesOnboardingStep1,
  ];
}
```

(The real file also carries a `// GENERATED CODE - DO NOT MODIFY BY HAND` header
and `// dart format off`, which Dart 3.7 and newer honour, so `dart format`
leaves it alone. On older SDKs the marker is ignored, and the formatter may
rewrap a line longer than your page width — nothing else, so a
`dart format --set-exit-if-changed` check only ever sees that.)

Hover a constant in your IDE and you see the path, file size and pixel size.
Rename a file and the constant stops compiling, which is exactly what you want.

> Already have paths typed all over your code? `dart run asset_helper migrate --apply`
> swaps them for the constants and adds the import.

## Using the constants

Every constant is a plain `String` with the asset path, so it works with every
widget and package, and it is a compile-time constant, so `const` widgets work too.

```dart
import 'package:my_app/gen/assets.gen.dart';

Image.asset(Assets.imagesLogo);
const Image(image: AssetImage(Assets.imagesLogo));          // const is fine
SvgPicture.asset(Assets.iconsHome);                         // flutter_svg
Lottie.asset(Assets.animationsConfetti);                    // lottie
await rootBundle.loadString(Assets.dataCountries);          // any file
Text('Hi', style: TextStyle(fontFamily: FontFamily.roboto)); // fonts, see below

// Precache everything on startup:
for (final path in Assets.all) {
  precacheImage(AssetImage(path), context);
}
```

Naming rule: the folder path and file name, in lowerCamelCase, without the
leading `assets/` and without the extension.

| File | Constant |
|---|---|
| `assets/images/logo.png` | `Assets.imagesLogo` |
| `assets/images/onboarding/step_1.png` | `Assets.imagesOnboardingStep1` |
| `assets/icons/arrow-back.svg` | `Assets.iconsArrowBack` |
| `assets/logo.png` and `assets/logo.svg` | `Assets.logoPng`, `Assets.logoSvg` (extension added only on a clash) |
| `assets/images/2.0x/logo.png` | no extra constant — it is a variant of `Assets.imagesLogo` |

Prefer `Assets.images.logo`? See [Output styles](#output-styles).

## Adding or renaming an asset

1. Drop the file into a folder under `assets/` (any depth).
2. Run `dart run asset_helper` again — or leave `dart run asset_helper watch`
   running while you work.
3. If `pubspec.yaml` changed, **hot restart** the app (press `R`, or stop and
   start it). Hot reload does not pick up pubspec changes. This is the most
   common reason an asset "does not work" right after you add it.

## Commands

All commands work from your project folder. `dart pub global activate asset_helper`
lets you type `asset_helper` instead of `dart run asset_helper`.

| Command | What it does |
|---|---|
| `dart run asset_helper` (or `gen`) | Register folders in `pubspec.yaml`, generate `lib/gen/assets.gen.dart`, print quick hints. |
| `dart run asset_helper watch` | Same, and keeps running: regenerates whenever an asset or `pubspec.yaml` changes. |
| `dart run asset_helper doctor` | Checks the project and explains every problem in one sentence. `--fix` applies the safe repairs, `--strict` fails on warnings too. |
| `dart run asset_helper optimize` | Shows how much smaller your assets could be. `--apply` writes. `--lossy`, `--webp`, `--max-dimension 2048` for bigger savings. |
| `dart run asset_helper clean` | Lists assets no code references. `--delete` removes them (backed up first). |
| `dart run asset_helper migrate` | Shows which `'assets/...'` strings in your code can become constants. `--apply` rewrites them. |
| `dart run asset_helper undo` | Restores the files changed by the last `optimize`, `clean` or `migrate`. |
| `dart run asset_helper init` | Writes a commented `asset_helper:` section with every default into `pubspec.yaml`. |

Global flags: `-p <folder>` to point at another project, `-q` quiet, `-v`
verbose, `--no-color`, `--version`, `--help` (also per command:
`dart run asset_helper optimize --help`).

`optimize`, `clean` and `migrate` show you what they would do and only write
with `--apply` or `--delete`. `gen`, `init` and `doctor --fix` write straight
away, because what they change is `pubspec.yaml` and generated code, and they
tell you each line they touched.

Anything a command replaces or deletes is copied to
`.dart_tool/asset_helper/backup/` first, including your Dart files and
`pubspec.yaml` when a rename rewrites them. `dart run asset_helper undo` puts
the last set back. The folder starts with a dot so that the analyzer skips the
copies; every Flutter project already ignores `.dart_tool/`.

## "Unable to load asset" and other classic mistakes

`dart run asset_helper doctor` catches these before you run the app:

| What you see | Cause | What doctor says |
|---|---|---|
| `Unable to load asset: "assets/images/icons/home.png"` | The sub-folder is not listed in `pubspec.yaml`. Flutter does **not** include sub-folders of a declared folder. | `error  1 asset folder is not declared in pubspec.yaml: assets/images/icons/` — `--fix` adds it. |
| Same error right after adding a file | You hot-reloaded; pubspec changes need a hot restart. | Printed after every pubspec change. |
| Same error, works on your Mac, fails on the device or CI | `Logo.png` in code, `logo.png` on disk. macOS ignores case, the asset bundle does not. | `error  "assets/images/Logo.png" is used in code but no such file exists … Did you mean "assets/images/logo.png"?` |
| `Unable to load asset: "/assets/logo.png"` | Asset keys never start with `/` or `./`. | `error  "/assets/logo.png" starts with a slash …` |
| `Error: unable to find directory entry in pubspec.yaml` at build time | A declared folder does not exist (typo or moved folder). | `error  pubspec.yaml declares "assets/imgs/" but it does not exist — Did you mean "assets/images/"?` |
| `No file or variants found for asset: assets/images.` | `- assets/images` without the trailing slash: Flutter reads it as a *file*. | `error  "assets/images" is a folder but is declared without a trailing slash` — `--fix` adds it. |
| Nothing happens at all, no error | `assets:` sits at the top level of the file instead of under `flutter:`. | `error  \`assets:\` is written at the top level of pubspec.yaml; Flutter only reads it under \`flutter:\`` |
| `Error on line 42, column 5: Mapping values are not allowed here` | Broken YAML indentation (or a tab). | `error  pubspec.yaml is not valid YAML at line 42 …` with the two-spaces hint. |
| `Invalid image data` / `Exception: Invalid image data` | An SVG passed to `Image.asset`. SVG needs `flutter_svg`. | `error  Image.asset() cannot render SVG files …` with the file and line. |
| Text shows the default font | Font file not declared under `flutter: fonts:` or wrong family name. | `warning  1 font file is not declared under \`flutter: fonts:\`` |
| App bundle larger than expected | `.DS_Store`, duplicate files, 4000px PNGs. | `warning  … .DS_Store will be bundled`, `… identical copies of logo.png`, `… large image` |
| Assets missing on one machine only | A symbolic link in an asset folder points nowhere. | `warning  1 symbolic link in your asset folders point nowhere` |
| A `keep:` or `exclude:` line does nothing | The pattern matches no file. | `note  The \`keep\` pattern "…" protects no file` |

## Images for every screen density (2.0x, 3.0x)

Flutter picks a higher-resolution variant automatically when it sits in a folder
named after the ratio, next to the 1x file:

```
assets/images/logo.png          ← 1x, this path is the one you reference
assets/images/2.0x/logo.png
assets/images/3.0x/logo.png
```

asset_helper generates a single `Assets.imagesLogo` for the three files and notes
`2 resolution variants` in its doc comment. `doctor` warns when a variant has
no 1x file (Flutter then falls back to the lowest resolution) or when a folder is
named `@2x`, `2x_hd` or `hdpi` (Flutter only understands `2.0x`, `3x`, `1.5x`, …).

## Fonts

Fonts are referenced by *family name*, not by path. Declare them in `pubspec.yaml`:

```yaml
flutter:
  fonts:
    - family: Roboto
      fonts:
        - asset: assets/fonts/Roboto-Regular.ttf
        - asset: assets/fonts/Roboto-Bold.ttf
          weight: 700
```

and asset_helper generates `FontFamily.roboto` in the same file, so a typo in the
family name becomes a compile error. `doctor` warns about font files that are
not declared and about declared files that do not exist. Flutter does not infer
"Bold" from a file name: add `weight: 700`.

## Keep the app small

```sh
dart run asset_helper optimize            # dry run: what would change
dart run asset_helper optimize --apply    # write it
```

```
Optimizing 80 of 91 assets · lossless …

  assets/images/Students.png                        947.6 KB →  569.3 KB  -40%  PNG recompress
  assets/images/img.png                             601.9 KB →  432.7 KB  -28%  PNG recompress
  assets/images/cloude.png                           23.4 KB →   10.3 KB  -56%  PNG palette (lossless)
  assets/icons/Goals.png                              3.8 KB →    1.5 KB  -59%  PNG palette (lossless)
  duplicate assets/images/default_profile.png → keeps assets/images/default_avatar.png  -2.5 KB

Dry run: 22 files smaller, 1 duplicate removable · saves 596.8 KB (11% of 5.50 MB).
  → Add --apply to write the changes (originals are kept in .dart_tool/asset_helper/backup/).
```

What the default (lossless) run does:

- **PNG**: re-encodes at maximum compression and, when an image has at most 256
  colours (icons, illustrations), stores it as a palette PNG. Pixels never change.
- **SVG**: removes comments, editor metadata and indentation.
- **JSON** (Lottie, data): removes whitespace.
- **Duplicates**: byte-identical files are detected; `--apply` keeps the copy
  `pubspec.yaml` already points at (a font, a launcher icon) or else the one with
  the shortest path, deletes the rest and rewrites every reference in your code
  (constants and path strings) to the kept one. A group where `pubspec.yaml`
  points at more than one copy is left alone.
- A file is only rewritten when it gets at least 5% **and** 512 bytes smaller,
  so small icons are not churned for a handful of bytes.
- GIF files (animated or not), animated PNGs and existing WebP files are never
  rewritten, and a JPEG that carries an EXIF rotation is left alone rather than
  coming out sideways.
- It is pure Dart and spreads the work over your CPU cores: a real 91-asset,
  5.5 MB project takes about 4 seconds (11% saved losslessly, 43% with
  `--lossy --webp`).

For bigger savings, opt in:

| Flag | Effect | Typical saving |
|---|---|---|
| `--lossy` | PNGs with more than 256 colours are quantized to 256; JPEGs are re-encoded at `--quality` (default 85). | 50–70% on PNG photos and illustrations |
| `--webp` | Converts PNG (and JPEG) to WebP, renames the file, updates constants, path strings and `pubspec.yaml`. Lossless on its own, lossy with `--lossy`; a photo only really shrinks with `--lossy`. A file whose `.webp` name is taken, or that has `2.0x` variants, is left as it is. | 25–35% lossless, up to 75% lossy |
| `--max-dimension 2048` | Downscales images whose longest side is larger. Flutter decodes images at their full size (`width × height × 4` bytes of RAM), so this helps memory as much as size. | depends |

On the same 91-asset project, `--lossy --webp` turns that 11% into 43%. The
example app in this repository went from 784 KB of assets to 181 KB (-77%) with
one command. When a `.webp` rename changes a path, the constants, the path
strings in your code and the file entries in `pubspec.yaml` are all updated for
you.

Then find what nobody uses:

```sh
dart run asset_helper clean              # list
dart run asset_helper clean --delete     # remove (backed up)
```

`clean` understands generated constants, path strings (raw strings included),
`pubspec.yaml` references (fonts, `flutter_launcher_icons`,
`flutter_native_splash`) and paths your code builds at runtime:
`'assets/avatars/$id.png'` and `'assets/flags/' + code` both mark every file
under that folder as used. Files asset_helper generated itself, such as
`test/assets_test.dart`, are not counted as usage. For anything else, list it
under `keep:`.

Changed your mind? `dart run asset_helper undo`.

## Configuration

Everything is optional. Put an `asset_helper:` section in `pubspec.yaml`
(or a separate `asset_helper.yaml`). `dart run asset_helper init` writes a
commented section with the keys below, leaving the rarer ones in as comments.

```yaml
asset_helper:
  output: lib/gen/assets.gen.dart   # the generated file
  class_name: Assets                # the generated class
  style: flat                       # flat | nested | legacy (see Output styles)
  pubspec: true                     # add missing asset folders to flutter: assets:
  comments: true                    # doc comments with path, size, dimensions
  fonts: true                       # generate FontFamily from flutter: fonts:
  sources:                          # folders to scan; default: assets/ plus the folders
    - assets                        #   already declared in pubspec.yaml
  exclude:                          # globs (or just an extension / folder) to ignore
    - "**/*.psd"
    - assets/raw
  include: []                       # when set, only matching files are assets
  keep:                             # never reported as unused by `clean`;
    - assets/translations           #   a bare word matches a folder or an extension
  tests: false                      # also write test/assets_test.dart
  package: false                    # package authors: emit packages/<name>/... paths
  preview: false                    # ![](file:///…) hover previews (machine-specific paths)
  optimize:
    lossy: false
    webp: false
    quality: 85
    max_dimension: null
    backup: true
```

Command-line flags override the file: `--output`, `--class-name`, `--style`,
`--no-pubspec`, `--no-comments`, `--tests`. They work with or without the `gen`
verb, so `dart run asset_helper --style nested` is enough.

The v1 keys (`output_dir`, `asset_class_name`, `include_comments`,
`use_new_naming_convention`, `asset_dirs`, `include_extensions`,
`exclude_extensions`) still work and print what to rename them to.

## Output styles

**flat** (default) — one class, `static const` strings, usable in `const` widgets:

```dart
Image.asset(Assets.imagesLogo);
const AssetImage(Assets.imagesLogo);
```

**nested** (`style: nested`) — FlutterGen-like dotted access, one class per folder
and a `values` list per folder. Members of the per-folder classes are getters, so
`Assets.images.logo` cannot be used in a `const` expression (that is a Dart
limitation, not a choice):

```dart
Image.asset(Assets.images.logo);
Assets.images.values;      // paths of the files directly in assets/images
Assets.all;                // every path
```

**legacy** (`style: legacy`) — the exact asset_helper 1.x names
(`Assets.iconsHomeSVG`, `Assets.imagesLogoPNG`), for projects that do not want
to rename anything yet. A test in this package pins all 91 constant names that
1.0.6 published with its own example, so an upgrade cannot rename them.

## Using it in CI

```yaml
- run: dart pub get
- run: dart run asset_helper gen --no-pubspec
- run: git diff --exit-code lib/gen/assets.gen.dart   # fails if someone forgot to regenerate
- run: dart run asset_helper doctor --strict          # fails on any error or warning
```

`tests: true` additionally writes `test/assets_test.dart` with one test per asset
file, so a deleted file fails your normal `flutter test` run.

## Migrating

**From asset_helper 1.x**

| 1.x | 2.0 |
|---|---|
| `flutter pub run asset_helper:generate` | `dart run asset_helper` (the old commands still work) |
| `flutter pub run asset_helper:clean` | `dart run asset_helper clean` |
| `flutter pub run asset_helper:analyze` | `dart run asset_helper doctor` |
| `lib/generated/assets.dart` | `lib/gen/assets.gen.dart` (or set `output: lib/generated/assets.dart`) |
| `Assets.iconsHomeSVG` | `Assets.iconsHome` (or set `style: legacy`) |

Fastest path: run `dart run asset_helper`, fix the import, then
`dart run asset_helper migrate --apply` to rewrite any remaining path strings.
Old constant names show up as compile errors, which your IDE fixes in seconds.

**From FlutterGen** — remove `flutter_gen_runner` and `build_runner` if nothing
else needs them, set `style: nested` to keep `Assets.images.logo`, and drop the
`.path` suffix (`Assets.images.logo.path` → `Assets.images.logo`). Typed helpers
like `.image()` become `Image.asset(...)`.

**From spider / assets_generator / flutter_asset_generator** — delete their
config, run `dart run asset_helper`, then `migrate --apply` for path strings.
Spider's generated tests are covered by `tests: true`.

## How it compares

| | asset_helper 2 | flutter_gen | assets_generator | spider | flutter_pruner |
|---|---|---|---|---|---|
| Generate constants | ✓ `static const`, flat or nested | ✓ nested getters | ✓ flat | ✓ groups | ✗ |
| Add folders to pubspec.yaml | ✓ merges, keeps comments | ✗ | ✓ replaces list | ✗ | ✗ |
| Doctor for "Unable to load asset" | ✓ 29 checks, `--fix` | ✗ | ✗ | ~ (config only) | ~ (reachability) |
| Unused assets | ✓ | ✗ | ✗ | ✗ | ✓ |
| Duplicate files | ✓ detect + remove + rewrite refs | ✗ | ✗ | ✗ | ✓ detect |
| Image / SVG / JSON compression | ✓ pure Dart | ✗ | ✗ | ✗ | ✗ |
| 2.0x / 3.0x aware | ✓ | ✗ | ✓ | ✗ | ✓ |
| Fonts constants | ✓ | ✓ | ✗ | ✓ | ✗ |
| Needs build_runner / analyzer | ✗ | build_runner | analyzer | ✗ | analyzer |

The full analysis, covering more than 20 packages, including the ones deliberately not copied
(runtime libraries such as `photo_manager` and `cross_file_manager` solve a
different problem), is in [doc/competitor_analysis.md](doc/competitor_analysis.md).

## FAQ

**Does the generated file need Flutter?** No, it is plain Dart (`String`
constants), so it also works in Dart packages and tests.

**I load files with a path built at runtime.** Use `keep:` in the config so
`clean` never lists them, e.g. `keep: [assets/translations]`.

**Where are my originals after `optimize --apply`?** In
`.dart_tool/asset_helper/backup/<timestamp>/`. `dart run asset_helper undo` restores
the latest set. Pass `--no-backup` to skip the copy.

**Can I use it from Dart code?** Yes: `import 'package:asset_helper/asset_helper.dart'`
exposes `AssetScanner`, `AssetCodeGenerator`, `Doctor`, `planOptimizations`,
`findDuplicates` and `scanUsage`.

**I publish a package, not an app.** Set `package: true`; paths are emitted as
`packages/<your_package>/assets/...` so apps depending on you can load them.

**Why does doctor complain about `.DS_Store`?** Flutter bundles every file
directly inside a declared folder, including the ones macOS leaves behind.
`doctor --fix` deletes them (keeping a copy in `.dart_tool/asset_helper/backup/`);
add `.DS_Store` to your `.gitignore`. Only machine leftovers count as junk:
`.gitkeep` is left alone, and a dotfile you declared yourself, such as the
`.env` of `flutter_dotenv`, is treated as a normal asset and gets a constant.

## License

MIT — see [LICENSE](LICENSE).
