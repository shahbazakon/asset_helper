# Changelog

## 2.0.0

A rewrite that turns asset_helper into one tool for everything around Flutter
assets. Breaking changes are listed at the end with a migration guide.

### Added
- **One zero-config command.** `dart run asset_helper` scans your asset folders,
  adds every missing folder (sub-folders included) to `flutter: assets:` in
  `pubspec.yaml` without touching your comments, and generates the constants.
- **`doctor`** finds what causes `Unable to load asset` before you run the app:
  undeclared sub-folders, a missing trailing slash, `assets:` written outside
  `flutter:`, declared paths that do not exist, path strings in code with a typo
  (with a "did you mean" suggestion), leading slashes, SVG files passed to
  `Image.asset`, case mismatches that only fail on Linux/CI, `.DS_Store` files
  that would ship inside the app, resolution variants without a 1x file,
  unregistered or missing font files, duplicate files, oversized images and a
  stale generated file. `doctor --fix` applies the safe repairs.
- **`optimize`** shrinks assets in pure Dart: lossless PNG recompression and
  exact palette conversion, SVG and JSON minification, and removal of
  byte-identical duplicate files (references in code are rewritten to the kept
  copy). Opt in to `--lossy` (256-colour PNG, JPEG re-encode), `--webp`
  (conversion with reference rewriting) and `--max-dimension`. Dry run by
  default, `--apply` writes, originals are kept in `.dart_tool/asset_helper/backup/`.
- **`clean`** lists assets no code references, understands generated constants,
  path strings, `pubspec.yaml` references (fonts, launcher icons) and paths built
  with `$interpolation`; `--delete` removes them with a backup; `keep:` globs
  protect files loaded dynamically.
- **`undo`** restores the files changed by the last `optimize` or `clean`.
- **`migrate`** replaces `'assets/...'` string literals in your code with the
  generated constants and adds the import.
- **`watch`** regenerates whenever an asset or `pubspec.yaml` changes.
- **`init`** writes a commented config block with every default.
- `FontFamily` constants generated from `flutter: fonts:`.
- `Assets.all` (and `values` per folder in nested style) for precaching.
- Doc comments with path, size and pixel dimensions on every constant; optional
  `preview: true` hover previews.
- Resolution variants (`2.0x/`, `3.0x/`) are folded into their base asset
  instead of producing extra constants.
- `style: nested` for FlutterGen-like `Assets.images.logo` access,
  `style: legacy` for the exact v1 names.
- `package: true` emits `packages/<name>/...` paths for package authors,
  `tests: true` writes `test/assets_test.dart`, `exclude:` / `include:` globs,
  `sources:` to pick the folders to scan.
- Global executable: `dart pub global activate asset_helper` then `asset_helper`.
- Pure Dart: no dependency on the Flutter SDK or `package:analyzer`, so
  `dart run asset_helper` starts fast and works in any Dart or Flutter project.

### Fixed
- Generated constants were instance fields (`final String x = ...`), so
  `Assets.iconsHomeSVG` as shown in the README did not compile. They are
  `static const` now.
- An asset whose name contains `'`, `$` or `\` produced a generated file that
  did not compile, or a constant holding the wrong path. Every emitted value is
  escaped now.
- In `style: nested`, two folders whose names camel-case to the same identifier
  (`assets/foo/bar` and `assets/foo_bar`) produced two classes with one name.
- A folder declared without its trailing slash (`- assets/images`) is repaired
  in place. Before, every run claimed to have added it, nothing changed, and
  `watch` regenerated in an endless loop.
- `doctor` reported that one mistake twice, as both a missing slash and an
  undeclared folder.
- Renaming an entry in `pubspec.yaml` kept its position, its block style and,
  for map-form entries, its `flavors:` and `transformers:` keys. Before, a
  rename could turn the list into flow style with a trailing slash, which
  breaks `flutter build`.
- `.env` and other dotfiles the user declared were treated as junk: never
  generated, and `doctor --fix` deleted them. Only machine leftovers
  (`.DS_Store`, `Thumbs.db`, `*~`) count as junk now, `.gitkeep` is left alone,
  and `--fix` backs up every file it deletes.
- `optimize --webp` overwrote a `.webp` file that was already there, and two
  files that convert to the same name destroyed one another. Both are refused
  now, and an asset with `2.0x` variants is never renamed.
- Removing a duplicate pointed the references at the kept copy's old path when
  that copy was itself converted to WebP.
- Duplicate removal now keeps the copy `pubspec.yaml` references, and leaves a
  group alone when more than one copy is referenced from there.
- `migrate` rewrote raw strings, triple-quoted strings and paths quoted inside
  other strings, and added an import to `part` files. It reads the code's string
  literals properly now, keeps CRLF line endings, and makes a backup.
- `undo` restores the Dart files, `pubspec.yaml` and the generated file a
  command rewrote, not only the asset files.
- Two commands run in the same second shared one backup directory, so undoing
  one discarded the other's originals.
- A lossy JPEG re-encode dropped the EXIF orientation and showed portrait
  photos rotated; such files are skipped with a note.
- The palette PNG step ran on 1-channel grayscale images, where it would have
  tinted them red, and it now verifies that the pixels are identical before
  calling the result lossless.
- `minifySvg` broke files whose DOCTYPE carries an internal subset (Illustrator
  exports) and collapsed whitespace inside `<text>`, which SVG renders.
- `--max-dimension 0` shrank every image to one pixel; numeric options are
  validated.
- `clean` counted asset_helper's own generated test as usage, so with
  `tests: true` nothing was ever reported unused. It also missed raw strings and
  concatenated path prefixes.
- Renaming an asset rewrote `packages/other/assets/x.png` and similar strings
  that merely end with the renamed path, and left `Assets.logo.length`
  untouched while rewriting `Assets.logo`.
- An empty or comment-only `pubspec.yaml`, an unreadable file, and a broken
  `asset_helper.yaml` crashed with a Dart stack trace. The last one also blamed
  `pubspec.yaml`.
- Symbolic links inside asset folders were ignored although Flutter bundles
  them; a link loop no longer hangs the scan and a broken link is reported.
- `doctor --quiet` printed nothing at all, errors included, while still exiting
  with a failure.
- `doctor` missed `2x_hd` and `hdpi` folder names, and flagged
  `uses-material-design` for projects that merely live under a folder called
  `lib`.
- A glob shorthand such as `exclude: [png]` or `keep: [avatars]` matched
  nothing; a bare word now matches that extension or that folder, and patterns
  are case-insensitive.
- The `optimize:` config block is merged key by key across config sources
  instead of being replaced wholesale.
- Overlapping `flutter: assets:` entries made the scanner walk a folder twice.
- `init` writes a commented block with the keys, as documented.
- The first-run hint and the generated `Example:` line no longer suggest
  `Image.asset` for an SVG or a font.
- The generated file carries `// dart format off`, which Dart 3.7 and newer
  honour, so `dart format` no longer rewraps its long path lines and a
  `dart format --set-exit-if-changed` check in CI stays green. Older SDKs
  ignore the marker, so the generator also writes the blank line those
  formatters insert before each doc comment; there, only a line longer than
  the page width is still rewrapped.
- Repairing a missing trailing slash on a map-form entry kept the whole item,
  so `flavors:` and `transformers:` survive; `gen` and `doctor --fix` now share
  one implementation.
- A leftover directory under `.dart_tool/asset_helper/backup/` could sort after the
  timestamped sets and make `undo` report that there was nothing to undo. Only
  a set with a manifest counts now, and a path that climbs out of the project
  is refused rather than copied somewhere else.
- `migrate` inserted the generated import inside a multi-line string that
  happened to contain `import '...';`, and treated a line beginning `part of`
  inside a string as a part directive. Both searches now run on a copy with
  strings and comments masked out.
- A `sources:` entry outside the project (`../shared`, an absolute path) is
  ignored with a warning instead of writing asset keys and backups outside it.
- Two declared paths that reach the same real folder through symlinks both
  produce their assets; only a genuine loop is cut.
- An `exclude` pattern that matched a file another pattern had already excluded,
  or a junk file, was reported as matching nothing.
- `optimize` refuses a non-UTF-8 SVG or JSON instead of replacing its bytes with
  U+FFFD, and says which of the two files that convert to the same `.webp` name
  it keeps, the same way on every run.
- The EXIF orientation guard no longer misses the tag when the JPEG has legal
  `0xFF` fill bytes before the segment.
- `init` generates before it appends the config block, so the two edits cannot
  land inside one another; a comment below the `flutter:` section stays below a
  newly added `assets:` key, and a CRLF pubspec stays CRLF.
- An entry under `flutter: assets:` that asset_helper cannot parse (a non-string
  `path:`) is left alone instead of crashing or being dropped with the key.
- With `tests: true`, `test/assets_test.dart` is backed up like every other file
  a command rewrites, so `undo` restores it too.
- The `use_new_naming_convention` notice names the style that keeps the existing
  names (`legacy`), not the one that renames every constant.
- An SVG left alone on purpose says why ("uses XML entities", `xml:space`)
  instead of "could not parse".
- `migrate` refuses to run when `output` is outside `lib/`, where no
  `package:` import can reach the generated class, instead of rewriting every
  literal into a name nothing can see.
- The lower bounds `path: ^1.9.0` and `args: ^2.7.0` kept the package out of
  older Flutter apps: `flutter_test` in Flutter 3.16 pins `path` to 1.8.3, and
  `args` 2.6 needs Dart 3.3. Both were relaxed, and the whole suite is run on
  Dart 3.2.3 as well as on current stable.
- Backups moved from `build/asset_helper/backup/` to
  `.dart_tool/asset_helper/backup/`. A backed-up `lib/main.dart` keeps its
  relative path inside the set, and under `build/` the analyzer read that stale
  copy, so `flutter analyze` reported errors in a file the user never wrote
  right after a successful `optimize --apply`.
- `clean` counts `Assets.all` (and a folder's `values`) as usage. The precache
  loop the README itself shows names no single constant, so every asset looked
  unused and `--delete` would have removed all of them.
- The generation options (`--style`, `--class-name`, `--output`,
  `--no-pubspec`, `--no-comments`, `--tests`) now reach every command, so
  `doctor` no longer reports a project generated with `--style nested` as out
  of date and `--fix` no longer rewrites it in the default style.
- In `style: nested` a literal inside a `const` expression is left alone,
  because the generated members there are getters; `migrate` says how many
  literals it passed over, raw strings included.
- A folder that holds only font files declared under `flutter: fonts:` is no
  longer reported as an undeclared asset folder, so the README's own Fonts
  layout passes `doctor --strict`.
- The SVG message names both `Image.asset()` and `AssetImage`, since the check
  matches either call.
- Names starting with a digit were prefixed with `_`, which made them private.
- Files with the same name in different folders could collide silently.
- `.DS_Store`, `Thumbs.db` and other junk files were listed as assets.
- Map-form pubspec entries (`- path: ... flavors: ...`) were ignored.
- The example project declared itself as a dependency and failed `pub get`.

### Breaking changes
- Constant names: `Assets.iconsHomeSVG` is now `Assets.iconsHome` (folder path
  plus file name in lowerCamelCase, extension dropped, appended only when two
  files share a name: `logoPng` / `logoSvg`). Set `style: legacy` to keep the
  v1 names, or run `dart run asset_helper migrate --apply` after regenerating.
- Default output moved from `lib/generated/assets.dart` to
  `lib/gen/assets.gen.dart`. Set `output: lib/generated/assets.dart` to keep
  the old path.
- Config keys renamed (old keys still work and print a notice):
  `output_dir` → `output` (now a file path), `asset_class_name` → `class_name`,
  `include_comments` → `comments`, `use_new_naming_convention` → `style`,
  `asset_dirs` → `sources`, `include_extensions` / `exclude_extensions` →
  `include` / `exclude` (globs).
- Commands: `flutter pub run asset_helper:generate|clean|analyze` still work but
  the supported form is `dart run asset_helper [gen|clean|doctor]`.
  `bin/auto_asset_gen.dart` and `lib/auto_asset_gen.dart` were removed.
- Library API: `AssetGenerator`, `AssetFile`, `Config` and `FileUtils` were
  replaced by `AssetScanner`, `Asset`, `AssetHelperConfig`, `AssetCodeGenerator`,
  `Doctor` and friends (see `lib/asset_helper.dart`).
- Requires Dart 3.2 or newer (Flutter 3.16 and newer).

## 1.0.6
- Dependency improvement.

## 1.0.5
- Auto generation improved.
- Naming convention improved.

## 1.0.1
- Path updated.

## 0.1.0
- Initial release: asset scanning, reference file generation, nested asset
  directories, CLI commands for generation, analysis and cleaning, YAML
  configuration, `FolderNameFileNameFileType` naming.
