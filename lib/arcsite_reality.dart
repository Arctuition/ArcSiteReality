import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A fence the user laid out in AR.
class ArFenceResult {
  ArFenceResult({required this.json, required this.photos});

  /// Runs, gates and snapshots as JSON text. Lengths are metres in the AR session's coordinates.
  final String json;

  /// Location photo files, one list per snapshot in [json], in the same order. The caller owns the files.
  final List<List<String>> photos;

  Map<String, dynamic> get data => jsonDecode(json) as Map<String, dynamic>;
}

/// A style the user can change to inside AR.
class ArFenceStyle {
  const ArFenceStyle({
    required this.id,
    required this.name,
    required this.heightsFt,
    required this.defaultHeightFt,
    required this.colors,
  });

  final String id;
  final String name;

  /// Lowest first.
  final List<int> heightsFt;
  final int defaultHeightFt;

  /// The default first.
  final List<ArFenceColor> colors;

  Map<String, Object> _toMap() => {
        'id': id,
        'name': name,
        'heightsFt': heightsFt,
        'defaultHeightFt': defaultHeightFt,
        'colors': [
          for (final color in colors) {'name': color.name, 'swatch': color.swatch, 'pictures': color.pictures},
        ],
      };
}

class ArFenceColor {
  const ArFenceColor({required this.name, required this.swatch, required this.pictures});

  final String name;

  /// "#C9A06B".
  final String swatch;

  /// Flutter assets, one for each of the style's heights, in the same order.
  final List<String> pictures;
}

/// The fence to draw: one style in one colour and height.
class ArFenceChoice {
  const ArFenceChoice({required this.styleId, required this.color, required this.heightFt});

  final String styleId;

  /// The colour's name.
  final String color;
  final int heightFt;
}

/// Has the fence kit of a choice written (docs/fence-kit.md) and returns the file's path. The app's part: the plugin
/// knows no engine.
typedef ArFenceKitMaker = Future<String> Function(ArFenceChoice choice);

typedef ArAnalyticsHandler = void Function(String name, Map<String, dynamic> parameters);

class ArcsiteReality {
  ArcsiteReality._();

  static const MethodChannel _channel = MethodChannel('arcsite_reality');

  /// Receives the analytics events the AR screens send.
  static ArAnalyticsHandler? onAnalyticsEvent;

  /// Of the AR screen that is open.
  static ArFenceKitMaker? _makeKit;

  static bool _listening = false;

  static void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onAnalyticsEvent':
          final arguments = Map<String, dynamic>.from(call.arguments as Map);
          onAnalyticsEvent?.call(
            arguments['name'] as String,
            Map<String, dynamic>.from(arguments['parameters'] as Map? ?? const {}),
          );
          return null;
        case 'makeKit':
          final arguments = Map<String, dynamic>.from(call.arguments as Map);
          final makeKit = _makeKit;
          if (makeKit == null) throw PlatformException(code: 'no_kit_maker');
          return makeKit(ArFenceChoice(
            styleId: arguments['styleId'] as String,
            color: arguments['color'] as String,
            heightFt: arguments['heightFt'] as int,
          ));
        default:
          throw MissingPluginException();
      }
    });
  }

  static bool get _hasPlugin =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android);

  /// Whether AR Fence can run on this device. False on every platform but iOS and Android.
  static Future<bool> isFenceSupported() async {
    if (!_hasPlugin) return false;
    return await _channel.invokeMethod<bool>('isFenceSupported') ?? false;
  }

  /// Opens the full-screen AR Fence screen. Completes with null when the user closes it without finishing.
  ///
  /// Every fence model comes from [makeKit]: that of [fence] before the screen opens, and another each time the user
  /// changes the style, colour or height of the whole fence inside AR, among [styles] (none: no such choice). What
  /// [makeKit] throws comes out of this call the first time; inside AR the user is told, and the fence stays as it was.
  /// A kit that cannot be read fails with "bad_kit".
  ///
  /// [tuning] is for development: a button in AR opens a panel that changes light, shadow and material while the fence is
  /// in view (docs/look-tuning.md). Without it the fence always has its default look, whatever was set before.
  ///
  /// On iOS the app's Info.plist needs NSCameraUsageDescription, and NSPhotoLibraryAddUsageDescription when
  /// [locationPhotos] is on.
  static Future<ArFenceResult?> startFence({
    required ArFenceChoice fence,
    required ArFenceKitMaker makeKit,
    List<ArFenceStyle> styles = const [],
    bool locationPhotos = false,
    bool metric = false,
    bool tuning = false,
  }) async {
    if (!_hasPlugin) {
      throw PlatformException(code: 'unsupported', message: 'AR Fence runs on iOS and Android only.');
    }
    _listen();
    final kitPath = await makeKit(fence);
    // A second call fails with "busy", and must not take the first one's kit maker away.
    final previous = _makeKit;
    _makeKit = makeKit;
    final Map<String, dynamic>? answer;
    try {
      answer = await _channel.invokeMapMethod<String, dynamic>('startFence', {
        'locationPhotos': locationPhotos,
        'metric': metric,
        'kitPath': kitPath,
        'tuning': tuning,
        'styles': [for (final style in styles) style._toMap()],
      });
    } finally {
      _makeKit = previous;
    }
    if (answer == null) return null;
    return ArFenceResult(
      json: answer['json'] as String,
      photos: [
        for (final group in answer['photos'] as List) [for (final path in group as List) path as String],
      ],
    );
  }
}
