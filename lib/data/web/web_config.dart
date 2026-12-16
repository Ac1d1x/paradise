import '../preference_load.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Free, keyless web search backends.
enum WebSearchEngine { exa, bing }

WebSearchEngine webSearchEngineOf(Object? raw) => switch (raw) {
      'bing' => WebSearchEngine.bing,
      _ => WebSearchEngine.exa,
    };

/// Independent configuration for standalone `web_search` and `web_fetch` tools.
class WebConfig extends ChangeNotifier with PreferenceLoad {
  WebConfig._(this._sp) {
    _load();
  }

  static const _kEnabled = 'web.enabled';
  static const _kEngine = 'web.engine';
  static const _kJsFallback = 'web.jsFallback';

  final SharedPreferences _sp;

  bool _enabled = true;
  WebSearchEngine _engine = WebSearchEngine.exa;
  bool _jsFallback = true;

  bool get enabled => _enabled;
  WebSearchEngine get engine => _engine;
  bool get jsFallback => _jsFallback;

  factory WebConfig.fromPrefs(SharedPreferences sp) => WebConfig._(sp);

  void _load() {
    _enabled = readPref<bool>(_sp, _kEnabled) ?? true;
    _engine = webSearchEngineOf(readPref<String>(_sp, _kEngine));
    _jsFallback = readPref<bool>(_sp, _kJsFallback) ?? true;
  }

  void setEnabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    unawaited(_sp.setBool(_kEnabled, value));
    notifyListeners();
  }

  void setEngine(WebSearchEngine value) {
    if (_engine == value) return;
    _engine = value;
    unawaited(_sp.setString(_kEngine, value.name));
    notifyListeners();
  }

  void setJsFallback(bool value) {
    if (_jsFallback == value) return;
    _jsFallback = value;
    unawaited(_sp.setBool(_kJsFallback, value));
    notifyListeners();
  }

  Map<String,dynamic> exportBackup() => toJson();
  Map<String, dynamic> toJson() => {
        'enabled': _enabled,
        'engine': _engine.name,
        'jsFallback': _jsFallback,
      };

  bool importBackup(Map<String, dynamic> j, {bool overwrite = true}) {
    var changed = false;
    if (overwrite || !_sp.containsKey(_kEnabled)) {
      final v = j['enabled'];
      if (v is bool && v != _enabled) {
        setEnabled(v);
        changed = true;
      }
    }
    if (overwrite || !_sp.containsKey(_kEngine)) {
      if (j['engine'] is String) {
        final v = webSearchEngineOf(j['engine']);
        if (v != _engine) {
          setEngine(v);
          changed = true;
        }
      }
    }
    if (overwrite || !_sp.containsKey(_kJsFallback)) {
      final v = j['jsFallback'];
      if (v is bool && v != _jsFallback) {
        setJsFallback(v);
        changed = true;
      }
    }
    return changed;
  }
}
