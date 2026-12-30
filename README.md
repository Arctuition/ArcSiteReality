# ArcSiteReality

ArcSite's AR features in one place, usable from a Flutter app and from a native iOS app.

Today it holds **AR Fence** for iOS and Android: the user places posts in AR to lay out a fence, and gets the runs,
gates and location photos back.

## Layout

| Path | What |
|---|---|
| `ios/ArcSiteRealityKit/` | Swift package with the native AR code and its tests. No Flutter dependency |
| `ios/Classes/` | Flutter plugin glue: method channel `arcsite_reality` |
| `ios/arcsite_reality.podspec` | Builds the two together for a Flutter app |
| `android/` | Android side: AR code (ARCore, Filament) and Flutter glue |
| `lib/arcsite_reality.dart` | Dart API |
| `example_ios/` | A one-screen native iOS app that starts AR Fence and shows what it returns |
| `example_android/` | The Android field-test app, on the same code as `android/` |
| `docs/fence-kit.md` | The fence kit file: a fence style as meshes, written by the engine |
| `docs/look-tuning.md` | The values of the development panel that changes the fence's look in AR |

## Use from Flutter

```dart
if (await ArcsiteReality.isFenceSupported()) {
  final result = await ArcsiteReality.startFence(
    fence: const ArFenceChoice(styleId: 'wood-privacy', color: 'Natural', heightFt: 6),
    makeKit: (choice) async => writeKit(choice),   // the app has its engine write the file, and returns its path
    styles: styles,                                // what the user can change to inside AR; can be left out
  );
  if (result != null) print(result.json);          // null: closed without finishing
}
```

The plugin asks for every fence model through `makeKit`: the first before AR opens, then one for each change of style
inside AR. It knows neither the app nor the engine; the file ([docs/fence-kit.md](docs/fence-kit.md)) is all it agrees
on with them. AR builds the fence from it at its real size and offers only its gate widths. A file it cannot use fails
with `bad_kit`.

For development, `tuning: true` adds a button that opens a panel to change light, shadow, material and
detail in view, with a reset to the defaults ([docs/look-tuning.md](docs/look-tuning.md)).

The app's `Info.plist` needs `NSCameraUsageDescription`, and `NSPhotoLibraryAddUsageDescription` when location photos
are on.

`startFence` asks for camera access itself and fails with `camera_denied`, `missing_usage_description`,
`unsupported` (no world tracking, or 2.5 GB of memory or less) or `busy`.

## Use from a native iOS app

Add `ios/ArcSiteRealityKit` as a Swift package and present `ARFenceLauncher.makeViewController(...)`.
Set `ARFenceOptions.kitURL` to a fence kit, which it cannot start without; `ARFenceLauncher.checkKit(at:)` says
beforehand whether it can be used.
With `styles`, `pictureURL` and `makeKit` as well, the user can change the whole fence's style, colour and height in AR.

## Run it on a device

Open `example_ios/ArcSiteRealityDemo.xcodeproj`, pick an iPhone or iPad and run. The project is generated from
`example_ios/project.yml` with XcodeGen; run `xcodegen` in that folder after changing the yml. To run on a device,
choose your own signing team in Xcode.

## Build and test

Needs Xcode 16.3 or later (the sources use trailing commas in parameter lists).

In `ios/ArcSiteRealityKit`:

```bash
xcodebuild test -scheme ArcSiteRealityKit -destination 'platform=iOS Simulator,name=iPhone 17'
```

The tests cover the fence core, fence kits, and that every picture and shader is found inside the module. AR
itself needs a real device.

To look at fences without one, let the tests draw a folder of kits (straight, corner, slope, gate and more):

```bash
TEST_RUNNER_FENCE_KITS=/folder/of/kits TEST_RUNNER_FENCE_SHOTS=/folder/for/pictures xcodebuild test \
  -scheme ArcSiteRealityKit -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:ArcSiteRealityKitTests/FenceKitRenderTests
```

## Limits

- The strings are English only.

## Licence

Proprietary, © Arctuition, Inc. The compiled materials in `android/src/main/assets/arcsite_reality/materials` contain
shader code of [Filament](https://github.com/google/filament), Apache License 2.0.
