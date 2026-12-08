import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/main.dart';
import 'package:flutter_hbb/common.dart';

enum SystemWindowTheme { light, dark }

/// The platform channel for RustDesk.
class RdPlatformChannel {
  RdPlatformChannel._();

  static final RdPlatformChannel _windowUtil = RdPlatformChannel._();

  static RdPlatformChannel get instance => _windowUtil;

  final MethodChannel _hostMethodChannel =
      MethodChannel("org.rustdesk.rustdesk/host");

  /// Bump the position of the mouse cursor, if applicable
  Future<bool> bumpMouse({required int dx, required int dy}) async {
    // No debug output; this call is too chatty.

    bool? result = await _hostMethodChannel
      .invokeMethod("bumpMouse", {"dx": dx, "dy": dy});

    return result ?? false;
  }

  /// Change the theme of the system window
  Future<void> changeSystemWindowTheme(SystemWindowTheme theme) {
    assert(isMacOS);
    if (kDebugMode) {
      print(
          "[Window ${kWindowId ?? 'Main'}] change system window theme to ${theme.name}");
    }
    return _hostMethodChannel
        .invokeMethod("setWindowTheme", {"themeName": theme.name});
  }

  /// Terminate .app manually.
  Future<void> terminate() {
    assert(isMacOS);
    return _hostMethodChannel.invokeMethod("terminate");
  }

  /// Query local physical screens with accurate top-left logical coordinates on macOS.
  Future<List<Map<String, dynamic>>> getLocalScreens() async {
    if (!isMacOS) return const [];
    try {
      final raw = await _hostMethodChannel.invokeMethod("getLocalScreens");
      if (raw is List) {
        return raw
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e.map(
                  (k, v) => MapEntry(
                    k.toString(),
                    v is Map
                        ? Map<String, dynamic>.from(
                            v.map((ik, iv) => MapEntry(ik.toString(), iv)))
                        : v,
                  ),
                )))
            .toList();
      }
    } catch (e) {
      debugPrint("getLocalScreens failed: $e");
    }
    return const [];
  }

  /// Position and size the current window to fill [rect] without entering macOS native Space fullscreen.
  Future<bool> setBorderlessScreenFill(Rect rect) async {
    if (!isMacOS) return false;
    try {
      final ok = await _hostMethodChannel.invokeMethod("setBorderlessScreenFill", {
        "l": rect.left,
        "t": rect.top,
        "r": rect.right,
        "b": rect.bottom,
      });
      return ok == true;
    } catch (e) {
      debugPrint("setBorderlessScreenFill failed: $e");
      return false;
    }
  }

  /// Restore window frame saved before [setBorderlessScreenFill].
  Future<bool> restoreFromBorderlessFill() async {
    if (!isMacOS) return false;
    try {
      final ok =
          await _hostMethodChannel.invokeMethod("restoreFromBorderlessFill");
      return ok == true;
    } catch (e) {
      debugPrint("restoreFromBorderlessFill failed: $e");
      return false;
    }
  }
}
