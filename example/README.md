# asset_helper example

A small Flutter app whose assets are managed by asset_helper. `lib/main.dart`
uses the generated `Assets.*` constants and `FontFamily.bariol`.

```bash
cd example && flutter pub get
```

```bash
dart run asset_helper
```

That registers the asset folders in `pubspec.yaml` and writes
`lib/gen/assets.gen.dart`. Then try the rest:

```bash
dart run asset_helper doctor
```

```bash
dart run asset_helper optimize
```

```bash
dart run asset_helper clean
```

To run the app, add the platform folders first (they are not checked in):

```bash
flutter create . --platforms=android,ios,macos && flutter run
```
