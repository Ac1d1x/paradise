import 'package:shared_preferences/shared_preferences.dart';

/// A malformed value only invalidates its own slice. Keep the failure sticky
/// so a later write to a different slice cannot enable automatic backups.
mixin PreferenceLoad {
  bool loadReliable = true;

  T? readPref<T>(SharedPreferences prefs, String key) {
    try {
      if (T == List<String>) return prefs.getStringList(key) as T?;
      return prefs.get(key) as T?;
    } catch (_) {
      loadReliable = false;
      return null;
    }
  }
}
