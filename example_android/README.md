# AR Fence test app for Android

Runs the plugin's Android code without Flutter: for field tests, and to look at a fence on an emulator.

```
../android/src/main/java/      AR and fence code, shared with the Flutter plugin.
../android/src/main/kotlin/    The Flutter side. Not built here (arcsite.reality.flutter=false in gradle.properties).
app/src/main/java/.../demo/    FieldTestActivity: AR with the test switches and the log. PreviewActivity: no AR.
```

Build and install (JDK 17, Android SDK 36, an arm64 phone that supports ARCore), and run the tests:

```bash
./gradlew installDebug
./gradlew :arcsite_reality:testDebugUnitTest
```

## Fence kits

The start screen offers a sample, 4 ft black chain link from the plugin's tests, and the kits (../docs/fence-kit.md) in the
app's folder. To add one there, start the app once first:

```bash
adb push wood-privacy--natural--6ft.kit /sdcard/Android/data/com.arcsite.reality.demo/files/kits/
```

The **Style** button, in the preview and in "AR Fence as the app shows it", changes the fence to the other kits of
that list: here they stand in for the engine. The cards take their pictures, if there are any, from
`files/pictures`:

```bash
adb push FOLDER_OF_PICTURES/. /sdcard/Android/data/com.arcsite.reality.demo/files/pictures
```

The preview runs on an emulator, where the first picture takes about 5 seconds. From a script (needs `adb root`):

```bash
adb shell am start -n com.arcsite.reality.demo/.PreviewActivity --es kit PATH_ON_DEVICE --es at gate --ef distance 4
#   without --es kit it shows the first of the list
#   at: start, gate, corner, slope, end    controls: POSTS, PICK_GATE, ADJUST_GATE    closeAfter: milliseconds
#   with --es controls POSTS: --ez panel true opens the style panel; --ei restyles 20 changes the style that often and
#   logs the memory (adb logcat -s restyle)
#   what else can be shown with the buttons, such as tips, photos and questions, is listed in PreviewActivity
#   --ef run 4.98 shows one straight run of that many metres instead
```

## Field test

1. Tape out a 20 m L on grass. Walk along it and press **+** at both ends, the corner and every
   2 to 3 m between. With only the far posts, **near** and **own** are the same measurement.
2. Press **Finish**, then compare the length of each leg with the tape. Repeat 5 times.
3. Send the app to the background for 10 seconds and for 2 minutes. Does the fence come back in place?
4. **30 panels**, 10 minutes: note the frame rate.

**Anchor** switches how posts are held (per post, all on the first, shared within 8 m). The log holds
all three for every walk:

```bash
adb pull /sdcard/Android/data/com.arcsite.reality.demo/files/logs
```

No drawing import, no draft saving, English only. Filament stays at 1.75.1: newer versions need compileSdk 37 and a newer
Kotlin.
