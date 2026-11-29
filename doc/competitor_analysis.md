# asset_helper v2 scope decision

Lead-engineer verdict up front: v2 is a pure-Dart CLI with one zero-config command (`dart run asset_helper`) that generates const-safe String constants, auto-registers folders in pubspec, and runs a doctor pass; plus three opt-in verbs (`optimize`, `clean`, `watch`). Everything else is opt-in flags or config keys a beginner never has to see. We absorb codegen from flutter_gen/spider, pubspec-writing from assets_generator, the unused/duplicate model from flutter_pruner/asset_kit, the IDE preview trick from fgen/assets_scanner, and the safety protocol (dry-run, size gate, backup) from asset_shrink/asset_opt/asset_wizard. We do not absorb anything runtime (photo_manager, cross_file_manager), anything build_runner-shaped, or i18n.

---

## 1. Landscape table

| Package | Category | Maintained? (last publish, likes/points) | One line |
|---|---|---|---|
| flutter_gen / flutter_gen_runner | codegen | Active; 5.15.0 2026-07-13; 1,751 likes / 160 pts (runner 330 likes / 150) | De-facto standard; nested `Assets.images.logo` with typed `.image()/.svg()`; build_runner-centric; no optimization, no variants, getters block `const`. |
| assets_generator (`agen`) | codegen | Active; 5.0.1 2026-09-05; 15 likes / 150 pts | Only competitor that WRITES `flutter: assets:` into pubspec; flat `assets_images_x_png` names; watch-by-default; analyzer dep broke installs. |
| spider | codegen | Sporadic; 4.2.3 ~Oct 2025; 391 likes / 160 pts | Global CLI, groups, generated existence tests, `FontFamily`; non-recursive scan, silent name collisions, pub.dev HTTP call on every build. |
| flutter_asset_generator (`fgen`) | codegen | Low; 1.2.0 2024-06-12; 112 likes / 130 pts | `R.IMAGES_X_PNG` flat class; `/// ![preview](file://abs)` hover previews; no collision guard. |
| r_flutter | codegen | Abandoned; 0.9.0 2021-10-18; 19 likes / 130 pts | `Fonts`/`Assets`/`Images`/`I18n` in one file; parent-dir dedupe of names; stale `build` pin. |
| assets_scanner | codegen | Abandoned; 2021-03-13; 18 likes / 130 pts | build_runner `R` class with `/// ![](path)` previews. |
| asset_generator | codegen | Stale; 2024-11-19; 9 likes / 145 pts | `replace` migrates literals to constants; generated `precacheImage` helper. |
| asset_kit | all-in-one | Brand new; 0.1.0 2026-11-16; 0 likes / 160 pts | Closest to v2 scope: optimize (cwebp), 2x/3x generation, pubspec sync, fonts, unused + broken refs; nested fields not const; needs `assets_src/` model and Dart 3.11. |
| flutter_pruner | cleanup | Burst Aug–Oct 2026; 1.9.0 2026-10-07; 7 likes / 160 pts | Analyzer-based reachability auditor; only tool with duplicate detection + asset-family (variants) model; heavy, no codegen. |
| asset_opt | optimization | Bursty; 1.0.4 2026-01-17; 13 likes / 130 pts | Analysis-first report; bundles 15 MB of cwebp; PNG→WebP, limits, exclude, cache all declared but never wired up. |
| webp (LeanCode) | optimization | Low-activity; 1.0.1 2026-03-25; 22 likes / 150 pts | Flutter asset transformer; source files untouched, bundled bytes become WebP; swallows cwebp errors. |
| flutter_trim / appcraft_unused_assets / asset_tree_shaker / flutter_assets_cleaner / pubspec_doctor | cleanup | All 2025–2026; 0–17 likes | Unused-asset finders; best ideas: match generated identifiers, `$`-interpolation→glob, launcher-icon/splash protection, keep `.json` data files, trash+restore. |
| svgo (Dart port) / vector_graphics_compiler | optimization | 2025-12 / 2026-11; 2 / 124 likes | Pure-Dart SVG minify; official SVG→.vec precompile via transformer. |
| photo_manager | runtime plugin | Active; 3.12.0 2026-08-09; 781 likes / 150 pts | Device gallery access (MediaStore/PhotoKit). Different category; nothing to fork. |
| cross_file_manager | runtime lib | Dormant; 0.4.12 2024-09-26; 7 likes / 140 pts | Loader chain with transparent zip loading; 0 dependents; not web. |
| asset_helper 1.0.5 | codegen | Ours; 5 known gaps + 1 compile bug | Flat `FolderFileEXT` constants, pubspec-driven scan, `clean`/`analyze`; depends on flutter SDK + analyzer. |

## 2. Feature matrix

Columns: FG = flutter_gen, AG = assets_generator, SP = spider, FGEN = flutter_asset_generator, RF = r_flutter, AK = asset_kit, PR = flutter_pruner, AO = asset_opt, WP = webp, AH1 = asset_helper 1.0.5, AH2 = asset_helper v2 (proposed). ✓ / ✗ / ~ partial.

| Capability | FG | AG | SP | FGEN | RF | AK | PR | AO | WP | AH1 | AH2 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Code generation | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✗ | ✗ | ✗ | ✓ | ✓ |
| Nested vs flat naming | both | flat | flat | flat | flat | nested | – | – | – | both | both (flat default, const-safe nested opt-in) |
| Typed helpers (.image/.svg) | ✓ | ✗ | ✗ | ✗ | ~ (AssetImage) | ✗ | – | – | – | ✗ | ~ (opt-in, separate file, extension methods) |
| values/all lists | ✓ | ~ (flag) | ~ (flag) | ✗ | ✗ | ✗ | – | – | – | ✗ | ✓ default |
| Fonts constants | ✓ | ✗ | ✓ | ✗ | ✓ | ✓ | – | – | – | ✗ | ✓ default when fonts exist |
| Colors | ✓ (XML) | ✗ | ✗ | ✗ | ✗ | ✗ | – | – | – | ✗ | ✗ (COULD, opt-in) |
| Watch mode | ~ (build_runner) | ✓ (default on) | ✓ | ✓ (default on) | ✗ | ✓ | ✗ | ✗ | – | ✗ | ✓ opt-in |
| pubspec auto-registration | ✗ | ✓ (replaces list) | ✗ | ✗ | ✗ | ✓ | ✗ | ✗ | ✗ | ✗ | ✓ (merge, markers, yaml_edit) |
| Unused-asset detection | ✗ | ✗ | ✗ | ✗ | ✗ | ✓ | ✓ | ~ | ✗ | ~ (analyzer) | ✓ (regex, 3-tier) |
| Duplicate detection | ✗ | ✗ | ✗ | ✗ | ✗ | ✗ | ✓ (report only) | ✗ (modelled, dead) | ✗ | ✗ | ✓ + `--fix` aliasing |
| Image compression | ✗ | ✗ | ✗ | ✗ | ✗ | ✓ (cwebp) | ✗ | ~ | ✓ (build-time) | ✗ | ✓ pure-Dart lossless default, lossy/WebP opt-in |
| SVG precompile/optimization | ~ (.vec aware) | ✗ | ✗ | ✗ | ✗ | ✓ | ✗ | ✓ (risky) | ✗ | ✗ | ✓ safe minify; precompile = pubspec rewrite |
| Resolution-variant awareness | ✗ | ✓ | ✗ (rejects) | ✗ | ✗ | ✓ | ✓ | ~ | ✗ | ✗ | ✓ |
| Flavors awareness | ~ | ✗ | ✗ | ✗ | ✗ | ✗ | ~ | ✗ | – | ✗ | ~ (doc comment, never flatten) |
| Transformers awareness | ✓ | ✗ | ✗ | ✗ | ✗ | ✗ | ✓ | ✗ | ✓ | ✗ | ✓ (round-trip, skip in optimize) |
| Image preview doc comments | ✗ | ✓ (gitignored file) | ✗ | ✓ (abs path) | ✓ (abs path) | ✗ | – | – | – | ✗ | ✓ relative path, images only |
| Generated existence tests | ✗ | ✗ | ✓ | ✗ | ✗ | ✗ | – | – | – | ✗ | ✓ opt-in |
| Doctor/validation | ✗ | ✗ | ~ (config only) | ✗ | ✗ | ~ (broken refs) | ✓ | ~ | ✗ | ✗ | ✓ |
| Zero-config run | ~ | ✗ | ✗ | ✓ | ~ | ✗ (init) | ✗ (init) | ✓ | ✗ | ~ | ✓ |
| Global CLI | ✓ (`fluttergen`) | ✓ (`agen`) | ✓ | ✓ (`fgen`) | ✗ | ✓ | ✓ | ✓ | ✗ | ~ | ✓ (`asset_helper`, same name) |
| build_runner support | ✓ | ✗ | ✗ | ✗ | ✓ | ✗ | ✗ | ✗ | ✗ | ✗ | ✗ (deliberate) |
| IDE/pub points | 160 | 150 | 160 | 130 | 130 | 160 | 160 | 130 | 150 | ? | target 160 |

## 3. Unique features worth absorbing (ranked value-for-beginners vs effort)

| # | Feature | Source | Effort | How it stays simple |
|---|---|---|---|---|
| 1 | Write missing `flutter: assets:` directory entries (trailing `/`, one per sub-folder) between `# asset_helper start/end` markers; merge, never replace manual entries | assets_generator, resources_generator, pubspec_doctor | M | Default on; prints `+ assets/icons/` lines; `register_pubspec: false` to opt out |
| 2 | `static const String` flat constants that work in `const` widgets | flutter_gen #351/#195 complaint, asset_kit's gap | S | Default |
| 3 | Resolution-variant folding: `^\d+(\.\d+)?x$` dirs produce no constants; warn on variant without 1x base; family treated as one unit everywhere | assets_generator, flutter_pruner, flutter_tools regex | S | Default, invisible |
| 4 | Doctor checks run inside the default command (undeclared folder, missing slash, top-level `assets:`, dead entries, `.DS_Store`, case mismatch) | pubspec_doctor, flutter_pruner, SO #53659809 | M | Default; one line per finding; `--fix` opt-in |
| 5 | Collision-safe identifiers: append extension on clash (`logoPng`/`logoSvg`), prefix parent folder on same-name-different-folder, digit prefix, reserved-word suffix, fail loudly with both paths if still ambiguous | flutter_gen algorithm, r_flutter `specifyAssetNames`, spider #36/#81/#47 | S | Default |
| 6 | Exact duplicate detection by size bucket + SHA-256, scoped to asset dirs, variants excluded; `--fix` keeps one, deletes rest, emits `@Deprecated` aliases | flutter_pruner, asset_kit gap | S/M | `clean` reports by default; `--fix` to act |
| 7 | Unused-asset scan with three tiers (used-by-constant / used-by-literal / maybe-dynamic / unreferenced); `$`-interpolation becomes glob; protects launcher-icon/splash YAML, `.json/.arb` data, native dirs | asset_tree_shaker, appcraft_unused_assets, flutter_assets_cleaner, asset_kit | M | Replaces today's analyzer-based `clean`; report-only default |
| 8 | Lossless PNG re-encode (strip EXIF/ICC/tEXt, level 9, best of 5 filters) + safe SVG minify, strict "only if smaller" gate, dry-run default | asset_shrink, asset_kit, asset_opt | S | `optimize` is dry-run; `--apply` writes |
| 9 | `/// ![](../../assets/images/logo.png)` + `/// 512×512 · 47 KB` doc comments above image constants, relative to generated file | fgen, assets_scanner, r_flutter (fix their abs-path bug) | S | Default on; `comments: false` off |
| 10 | `Fonts` class from `flutter: fonts:` families; warn on `.ttf` sitting in an asset folder; weight/style inference printed as suggestion, never guessed | spider, r_flutter, asset_kit, Flutter fonts cookbook | S/M | Emitted only when fonts exist |
| 11 | `all` list per folder + root `Assets.all` | flutter_gen `values`, spider, assets_generator `--const-array` | S | Default |
| 12 | `watch` using `package:watcher`, 300 ms debounce, ignore MODIFY, one-shot default | assets_generator, spider (fix their dead `--smart-watch`), fgen | S | Opt-in verb |
| 13 | Broken-reference check: `assets/...` literal with no file on disk, did-you-mean suggestion | asset_kit | S | Part of doctor |
| 14 | Generated existence test `test/assets_test.dart`, one `test()` per asset | spider | S | `--test` flag or `tests: true` |
| 15 | Hygiene header (`GENERATED CODE`, `ignore_for_file: type=lint`, `coverage:ignore-file`), dart_style with project `page_width`, `abstract final class`, atomic write, skip write if identical | flutter_gen, assets_generator, asset_kit, fgen | S | Default |
| 16 | `check --ci`: exit 1 if generated file stale, undeclared folders, unreferenced/duplicates above threshold; `--json` | asset_kit, flutter_trim, pubspec_doctor | S | Opt-in flag |
| 17 | Transformer-aware: round-trip `path:/flavors:/transformers:` map entries untouched; skip those files in optimize; `/// precompiled` note for `.vec` | flutter_gen, webp, flutter_tools | S | Invisible |
| 18 | Opt-in typed helpers as extension methods in a separate `assets_ext.gen.dart`, only when flutter_svg/lottie detected in pubspec.lock | flutter_gen (fix their version-coupling breakage #356/#545/#738) | M | `typed: true` |
| 19 | `migrate`: replace exact path literals in lib/ with constants | asset_generator `replace` | S | Opt-in verb |
| 20 | PNG→WebP conversion with reference rewrite via regenerated constants; cwebp on PATH preferred, package:image fallback | asset_kit, asset_opt (unimplemented there), webp | M | `optimize --webp` |

## 4. Features to deliberately NOT absorb

- **photo_manager's native gallery access**: runtime plugin; would inject `READ_EXTERNAL_STORAGE` into every consumer's manifest, trigger Apple ITMS-90683 purpose-string rejections, add ~780 KB of AARs, and Flutter still bundles dev_dependency plugins in release (flutter#163874). Zero overlap with bundled assets. Add a unit test that fails if our pubspec ever gains a `plugin:` dependency.
- **cross_file_manager's loader chain / zip / URL fallback**: needs `archive`, `flutter_cache_manager`, kills web; 0 dependents. The dev-time answers (`Assets.all`, existence test, `check`) cover its real use cases.
- **build_runner integration** (flutter_gen_runner, r_flutter, assets_scanner): every r_flutter breakage and most flutter_gen friction traces to it; a `build` major bump can kill the package. Pure CLI only.
- **package:analyzer dependency** (asset_helper 1.0.5, assets_generator, flutter_pruner): version-sensitive, heavy, cost assets_generator 3 of 8 issues and pub points. Regex + comment stripping gives 95% of unused-detection value.
- **Bundled native binaries** (asset_opt's 15 MB cwebp, webp): licensing (pngquant/jpegoptim are GPL), package size, ABI matrix. Detect on PATH, print install hint.
- **i18n/.arb generation** (r_flutter): first-party `flutter gen-l10n` exists; it was 60% of r_flutter's code and most of its bugs.
- **Colors from XML** (flutter_gen): Android-centric input; Flutter devs keep colors in Dart themes. COULD later from JSON if asked.
- **`assets_src/` source/output split** (asset_kit): real 2x/3x generation but a mental-model tax; at most an opt-in `--variants` later.
- **Target matrix / confidence tiers / quarantine ledger** (flutter_pruner): correct for deleting Dart code, overkill for assets; 90 downloads/month shows the cost.
- **Watch-by-default** (assets_generator, fgen): the "it hangs" beginner trap.
- **Network calls during build** (spider's pub.dev scrape): never.
- **Timestamps in generated headers** (spider): diff churn.
- **Icon/splash generation** (flutter_launcher_icons, flutter_native_splash): mature, platform-file heavy; just treat their referenced files as used.
- **Lottie `.lottie` zipping, font subsetting as built-in**: print the external command (`fonttools subset`) instead; pure-Dart TrueType subsetter is L and risky for CFF/variable fonts.

## 5. Recommended v2 scope

**MUST**
- Pure-Dart CLI: drop `flutter: sdk` and `analyzer` from dependencies; deps = args, path, yaml, yaml_edit, glob, crypto, image, watcher, dart_style, mime, xml.
- `dart run asset_helper` zero-config: scan, register folders in pubspec, generate `lib/gen/assets.gen.dart`, run doctor warnings, print 3-line summary + next step.
- Fix the `static const` bug (instance fields in new naming mode).
- Flat const-safe constants, collision-safe identifier algorithm, variant folding, `.DS_Store`/dotfile/junk exclusion, `exclude:` globs.
- `all` lists, `Fonts` class, image doc comments (relative path + dimensions/size from headers).
- Doctor checks from section 8 (default warnings, `--fix` for pubspec edits).
- `clean`: unused (3-tier) + exact duplicates, report-only default, `--fix` with trash folder + `undo`.
- `optimize`: dry-run default, lossless PNG + safe SVG + JSON minify, `--apply`, strict size gate, idempotent.
- `watch`, `check --ci`, `--json`.
- Generated-file hygiene, atomic writes, skip-if-identical, dart_style with project settings.
- Global executable named `asset_helper`; README uses `dart run`, never `flutter pub run`.

**SHOULD**
- `optimize --lossy` (palette-quantized PNG, JPEG q85) and `--webp` (cwebp on PATH, package:image fallback, constants regenerated, `--rewrite-refs`).
- External tools on PATH used automatically when present (oxipng, pngquant, jpegoptim, cwebp, svgo) with `tools: never|auto|require`.
- Incremental cache `.dart_tool/asset_helper/cache.json` for optimize.
- Broken-reference check with did-you-mean.
- `--test` generated existence test.
- Const-safe nested style (`style: nested`) via `static const` sub-class instances.
- `migrate` verb.
- Transformer/flavor round-trip; `/// flavors:` doc line.
- Package-author mode (`package: true` → `packages/<name>/` keys + `static const package`).
- Shaders: exclude `.frag` from assets, suggest `flutter: shaders:` block.

**COULD**
- Opt-in typed extension helpers file (`typed: true`).
- `metadata: true` emitting `AssetInfo(path, width, height, bytes)`.
- Near-duplicate detection via dart_imagehash (`--near-duplicates`, report only).
- Act as a Flutter asset transformer (`--input/--output`) with `FLUTTER_BUILD_MODE` gating.
- `explain "<pasted error>"` verb.
- `--variants` generation from a `@3x` master.
- Colors from JSON.
- JSON schema for `asset_helper.yaml`.

## 6. Recommended CLI and config

**Commands** (all also available as `asset_helper <verb>` after `dart pub global activate asset_helper`):

```
dart run asset_helper                 # = gen: scan → register pubspec → generate → doctor warnings
dart run asset_helper gen [--watch]   # same; --watch keeps running
dart run asset_helper watch           # alias of gen --watch
dart run asset_helper doctor [--fix]  # checks only; --fix edits pubspec / deletes junk
dart run asset_helper clean [--fix] [--include-data] [--yes]   # unused + duplicates report; --fix moves to .asset_helper/trash
dart run asset_helper optimize [--apply] [--lossy] [--webp] [--max-width N] [--force]
dart run asset_helper check [--ci] [--json]   # exit 1 when stale/undeclared/unreferenced/duplicates
dart run asset_helper undo            # restore last trash manifest
dart run asset_helper migrate [--dry-run]     # literals → constants
dart run asset_helper init            # writes commented asset_helper: block into pubspec (refuses if present)
Global: --dry-run, --verbose, --quiet, --no-color, -c <config>, --version, --help (with EXAMPLES)
```

Rules: one-shot by default, exit non-zero on error with the message on stderr, never contact the network, never overwrite config without `--force`, every mutating verb previews first.

**Config** (all optional; `asset_helper:` block in pubspec.yaml, or `asset_helper.yaml` overrides; CLI flags override both):

```yaml
asset_helper:
  output: lib/gen/assets.gen.dart   # file written
  class_name: Assets
  folders: [assets]                 # roots to scan recursively; default also honours existing flutter.assets
  style: flat                       # flat | nested (both const-safe)
  naming: camel                     # camel | snake
  comments: true                    # path + size/dimension + image preview doc comments
  register_pubspec: true            # write missing directory entries between markers
  exclude: []                       # globs, e.g. ["**/*.psd", "assets/raw/**"]
  keep: []                          # globs never reported unused, e.g. ["assets/avatars/*.png"]
  package: false                    # package-author mode
  tests: false                      # generate test/assets_test.dart
  typed: false                      # extension helpers file when flutter_svg/lottie present
  optimize:
    max_size_kb: 500                # doctor warning threshold
    max_dimension: 2048             # doctor warning; optimize --lossy downscales above this
    quality: 85                     # JPEG/WebP lossy quality
    tools: auto                     # never | auto | require (external binaries on PATH)
```

No key is required. `init` is purely a convenience that writes this block with comments.

## 7. Default generated-code style

- **Flat `static const String` by default.** flutter_gen's dot-delimiter getters cannot be used in `const` widgets (#351 open since 2023, maintainer: "impossible in current dart"); asset_kit repeats the mistake with instance fields. Const-ability is the single most visible differentiator and what beginners expect (`const Image(image: AssetImage(Assets.imagesLogo))`).
- **Strings, not wrappers.** Every third-party widget accepts a path String (`Image.asset`, `SvgPicture.asset`, `Lottie.asset`, `rootBundle`). flutter_gen's typed wrappers break on every flutter_svg/rive/lottie signature change inside a DO-NOT-MODIFY file. Typed helpers are opt-in extension methods in a separate file.
- **Naming**: drop the leading root folder and the extension: `assets/images/logo.png` → `Assets.imagesLogo`. assets_generator's `assets_images_logo_png` was its #8 request; fgen's `IMAGES_LOGO_PNG` needs a lint suppression; today's `IconsHomeSVG` violates `constant_identifier_names`. Keep the extension only on collision (`logoPng`/`logoSvg`, flutter_gen's rule); prefix parent folder only on same-name-different-folder collision (r_flutter). `naming: snake` emits `images_logo` with `ignore_for_file: constant_identifier_names`.
- **Nested opt-in**: `style: nested` gives `Assets.images.logo` via `static const _Images images = _Images();` with `static const` members on `abstract final class`-style helper classes, so it stays const-compatible (what spider #75/#85 users asked for without flutter_gen's getter problem).
- **Variants**: never emit constants for `Nx/` files (flutter_tools regex); one constant per main key; doc comment `/// variants: 2.0x, 3.0x`; warn when a variant has no 1x base and keep the main path as a file entry in pubspec (assets_generator's "miss" map, Flutter docs requirement).
- **`all` lists on by default**: per folder and root; costs one line, powers precache loops and the unused scan (flutter_gen `values`, spider `use_references_list`, 38 upvotes).
- **Doc comments on by default**: `/// assets/images/logo.png — 512×512 · 47.1 KB` + `/// ![](../../assets/images/logo.png)` relative to the output file for image mime types only. Absolute `file://` paths (fgen, r_flutter #21/#41) caused merge conflicts; relative keeps the file byte-identical across machines. Verify rendering in VS Code and Android Studio before 2.0 final; fall back to assets_generator's gitignored `assets.preview.dart` if relative does not render.
- **Fonts**: `abstract final class Fonts { static const String roboto = 'Roboto'; }` in the same file, only when `flutter: fonts:` exists.
- **Header**: `// GENERATED CODE - DO NOT MODIFY BY HAND` + version, `// ignore_for_file: type=lint`, `// coverage:ignore-file`, no timestamp; formatted with dart_style using `environment: sdk` lower bound and `analysis_options.yaml` `formatter.page_width`.
- **File name** `assets.gen.dart`, class `Assets`: makes output recognizable to flutter_pruner's FlutterGenIndex and any flutter_gen-aware tooling for free.

## 8. Doctor checks

| Check | Message | Auto-fix |
|---|---|---|
| `assets:`/`fonts:`/`uses-material-design:` at document root or under `dependencies:` | `pubspec.yaml: 'assets:' is not under 'flutter:' — Flutter ignores it silently (no error, no assets)` | yes (`--fix` moves block, 2-space indent) |
| Tab characters in pubspec | `pubspec.yaml line N uses tabs; YAML needs spaces` | yes |
| Directory entry missing trailing `/` | `'- assets/images' names a directory; Flutter reads it as a FILE ('No file or variants found'). Add the trailing /` | yes |
| Folder with files on disk not covered by any entry (sub-folders included, variants excluded) | `assets/images/icons/ is not declared — Flutter does not recurse; runtime 'Unable to load asset'` | yes (append line between markers) |
| Declared path does not exist | `pubspec declares assets/imgs/ which does not exist (did you mean assets/images/?)` | yes (remove or rename on confirm) |
| Dart literal path not on disk | `lib/home.dart:42 Image.asset('assets/images/Logo.png') — no such file; found logo.png (case differs; passes on macOS, fails on Linux/device)` | no (suggest constant) |
| Leading `/` or `./` in literal | `'/images/x.png' — asset keys have no leading slash` | no |
| `.svg` passed to `Image.asset`/`AssetImage` | `SVG needs SvgPicture.asset (flutter_svg); Image.asset gives 'Invalid image data'` | no |
| `.DS_Store`/`Thumbs.db`/`desktop.ini` inside declared folder | `assets/images/.DS_Store will be bundled on iOS/web and breaks directory transformers` | yes (delete, add .gitignore line) |
| Dotfile or `_`-prefixed folder declared as asset | `.env: Android Gradle Plugin drops names starting with '.'/'_' (Flutter 3.50.0 regression); rename or upgrade` | no |
| Variant without 1x base | `assets/images/2.0x/hero.png has no base hero.png — lowest resolution becomes fallback; keep main entry in pubspec` | no |
| `@2x`/`@3x` suffix or hdpi/xhdpi folders | `iOS/Android density naming does not work in Flutter; use 2.0x/ 3.0x/ folders` | yes (`--fix-variants` moves files) |
| Variant dims not ≈ N× base (header read) | `3.0x/logo.png is 400×400 but base is 200×200 (expected 600×600)` | no |
| Ordinary folder matching variant regex | `assets/box2x/ matches Flutter's variant pattern; its files will be hidden as variants` | no |
| Spaces, `#`, `%`, uppercase, non-ASCII in file names | `'my icon.png': keys travel through URLs/JNI; use a-z0-9_ (Flutter bugs #109195 #46163 #111020)` | yes (`--rename` snake_case + regenerate) |
| Case-only collision in paths | `Logo.png and logo.png collide on case-insensitive FS` | no |
| Font file in asset folder, not in `flutter: fonts:` | `assets/fonts/Roboto-Bold.ttf is not registered; path constants are useless for fonts, declare family + weight: 700` | partial (append entry with `# TODO weight` comment) |
| Font file name hints Bold/Italic but entry has no weight/style | `Flutter does not infer weight from file names; bold will be faked` | no |
| `Icons.` used in lib/ without `uses-material-design: true` | `Icon glyphs render blank without uses-material-design: true` | yes |
| `.frag` under `assets:` | `shaders belong under flutter: shaders: (declaring both is a build error)` | yes |
| Same path declared twice with different `flavors:` | `flutter_tools throws on conflicting flavor lists` | no |
| Transformer folder contains non-raster files | `webp/cwebp will fail on assets/images/data.json` | no |
| File > max_size_kb or decoded > ~16 MB | `hero.png 4000×3000 (48 MB decoded, 2.1 MB) — run optimize or pass cacheWidth:` | no (points at optimize) |
| Generated file stale vs disk | `lib/gen/assets.gen.dart is stale — run dart run asset_helper` | yes (regenerate) |
| Non-const `IconData(` in lib/ | `release builds fail icon tree-shaking; use const or --no-tree-shake-icons` | no |
| After any pubspec edit (footer line) | `pubspec changed → hot restart (R) or stop and re-run; saving pubspec does not reload. Still failing: flutter clean` | – |

## 9. Optimization pipeline

Pure-Dart steps, in order, each file in `Isolate.run`, progress line `[12/340] path 1.2 MB → 480 KB (-60%)`:

1. **Scan + classify** by extension/mime; skip variant-folder files only for dedupe reporting (they are optimized like any file); skip files whose pubspec entry has `transformers:`; skip `packages/` assets.
2. **Exact duplicates**: size bucket → SHA-256; report groups with `(N-1)×size` reclaimable (flutter_pruner). `clean --fix` deletes extras, emits `@Deprecated` aliases.
3. **PNG lossless (default)**: decode, `exif = ExifData()`, `iccProfile = null`, `textData = null`, drop all-opaque alpha channel, `encodePng(level: 9)` once per `PngFilter` value (package:image uses one fixed filter), keep smallest. Expected gain: unknown/modest (metadata-heavy design exports win most; already-optimized files ~0%); trails oxipng.
4. **SVG safe minify (default)**: package:xml — remove declaration/comments/`<metadata>`, 22 editor namespaces, `data-*`, inter-element whitespace; never remove ids/defaults unless an `url(#id)`/`href="#id"` scan proves them unused (asset_opt's id stripping breaks files). Typical 30–60% on designer exports.
5. **JSON/Lottie (default)**: `jsonEncode(jsonDecode())`; float rounding opt-in.
6. **`--lossy`**: PNG `quantize(256, neuralNet, floydSteinberg)` → indexed PLTE (pngquant-class, up to ~70%); JPEG `encodeJpg(quality: 85, yuv420)` with EXIF orientation baked first (`bakeOrientation`), never applied twice (size gate + COM marker). Downscale above `max_dimension` with `Interpolation.average`.
7. **`--webp`**: alpha → lossless VP8L, photos → lossy q80 m6; Google claims −26%/−25–34%; file renamed, constants regenerated, `--rewrite-refs` for literals; skip animated GIF/WebP.
8. **External tools (auto when on PATH)**: `oxipng -o 4 --strip safe` beats step 3; `pngquant --quality=65-80 --skip-if-larger --strip` for lossy; `jpegoptim --strip-all --all-progressive` (lossless, the thing package:image cannot do); `cwebp -q 80 -m 6 -metadata none`; `svgo --multipass`. Print one install hint (`brew install oxipng jpegoptim webp svgo`). Never bundle (GPL for pngquant/jpegoptim, size).
9. **Fonts**: list sizes, note Flutter never subsets text fonts, write `.asset_helper/chars.txt` from lib/ + .arb literals and print the `fonttools subset` command.

Policy: lossless and dry-run by default; `--apply` writes; `--lossy`/`--webp` explicit. Safety: strict "only if strictly smaller" gate (asset_shrink), `--threshold 2%` skip, atomic tmp+rename writes, originals to `.asset_helper/backup/<ts>/` on first apply with `.asset_helper/` appended to .gitignore, `undo` restores, idempotent re-runs report 0 changes, content-hash cache in `.dart_tool/asset_helper/cache.json` keyed by sha+settings. Report "bytes on disk" honestly (transformed assets ship differently). SVG precompile is never done by us: `optimize --precompile-svg` rewrites the pubspec entry to the `vector_graphics_compiler` transformer form and prints the `VectorGraphic(loader: AssetBytesLoader(...))` snippet.

## 10. Beginner guide outline

1. **What this does (3 lines)** — one package: constants, pubspec registration, cleanup, compression; one command.
2. **Install** — `dart pub add --dev asset_helper`; the only prerequisite is `flutter pub get`. Never `flutter pub run`.
3. **First run** — `dart run asset_helper`; show the 3-line output and the generated file; say `import 'package:my_app/gen/assets.gen.dart'`.
4. **Use the constants** — `Image.asset(Assets.imagesLogo)`, `SvgPicture.asset(Assets.iconsHome)`, `TextStyle(fontFamily: Fonts.roboto)`; SVG needs flutter_svg.
5. **Adding a new image** — drop the file, re-run (or `watch`); hot restart after pubspec changes, not hot reload.
6. **"Unable to load asset" — why and the fix** — table of exact error strings → cause → doctor line (indentation, trailing slash, sub-folder, case, leading `/`, SVG via Image.asset, restart, `flutter clean`).
7. **2.0x / 3.0x images** — folder layout, one constant, what the doctor warns about.
8. **Fonts** — family not path; weight is never inferred from the file name.
9. **Keep the app small** — `clean` (unused + duplicates, nothing deleted without `--fix`), `optimize` (dry-run then `--apply`), prove it with `flutter build apk --analyze-size`.
10. **Go further (optional)** — `--lossy`, `--webp`, external tools install line, `check --ci` GitHub Actions snippet, `tests: true`, `style: nested`, `typed: true`.
11. **Configuration reference** — the YAML block with every default; state that none is required.
12. **Migrating from flutter_gen / spider / assets_generator** — mapping table of their keys to ours; `migrate` for literal paths.
13. **FAQ / undo** — where backups live, `undo`, what `.asset_helper/` and `.dart_tool/asset_helper/` are, why `.DS_Store` matters.

## 11. Risks and open questions

- **Relative `![](...)` hover preview rendering** in VS Code and Android Studio is unverified; fgen/r_flutter used absolute paths for a reason. Must test before making it default; fallback is assets_generator's gitignored preview file.
- **package:image performance** on large PNGs is unknown (no benchmark for 5 MB files; 12 MP JPEG decode ~290 ms JIT); five-filter PNG encode multiplies cost. Mitigate with isolates, cache, and AOT; may need to cap default to 3 filters.
- **Pure-Dart lossless PNG gain may be near zero** on already-optimized files; honesty in output ("0 B saved, try oxipng") matters more than the number.
- **Regex unused scan ceiling**: aliasing (`final a = Assets;`), monorepo references, dynamic paths. Three-tier labels and `keep:` globs are the honest ceiling; stated in docs.
- **pubspec editing trust**: yaml_edit cannot append after block-map entries (noted in our own `Pubspec._appendAll`); mixed string/map asset lists may force a list rebuild that drops in-list comments. Markers + backup + diff preview reduce risk; needs tests on the five placement cases assets_generator's yaml_test covers.
- **Flavors + variants bug** flutter#177909 is open; our unused scan must not report flavored assets as absent.
- **Dart SDK floor**: asset_kit's 3.11 excluded users; target `^3.3` or so to stay installable on older stable channels.
- **WebP in pure Dart**: package:image 4.10+ encodes lossy/lossless WebP; speed vs cwebp unknown — benchmark on 100 images.
- **Breaking change for 1.0.5 users**: `IconsHomeSVG` → `iconsHome`, `lib/generated/assets.dart` → `lib/gen/assets.gen.dart`. Ship a `legacy_names: true` key for one minor and `migrate` to rewrite references.
- **Name collision with asset_kit** (launched 12 days ago, same scope, 160 pts): differentiate on const-safety, no `assets_src/` model, no cwebp requirement, duplicates, and docs; move fast.
- **Transformer mode** re-runs on every build with no Flutter-side cache; keep it COULD and gate on `FLUTTER_BUILD_MODE`.
- **Windows**: path separators in generated comments and `cwebp.exe` detection; CI matrix must include Windows (webp's missing `.exe` bug).
- **Reddit/Medium beginner evidence unavailable** during research; pain points rest on Stack Overflow and GitHub only.
