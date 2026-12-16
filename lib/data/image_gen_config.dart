import 'preference_load.dart';
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Dedicated configuration for image generation, peer to [SpeechConfig].
///
/// Image generation selects a provider from the AI gateway and a model/size,
/// while keeping its own persistence and settings page under Capabilities.
class ImageGenConfig extends ChangeNotifier with PreferenceLoad {
  ImageGenConfig._(this._sp) {
    _load();
  }

  static const _kProviderId = 'imageGen.providerId';
  static const _kModelId = 'imageGen.modelId';
  static const _kSize = 'imageGen.size';

  static const defaultSize = '1024x1024';

  final SharedPreferences _sp;

  String _providerId = '';
  String _modelId = '';
  String _size = defaultSize;

  String get providerId => _providerId;
  String get modelId => _modelId;
  String get size => _size;

  bool get configured => _providerId.trim().isNotEmpty && _modelId.trim().isNotEmpty;

  factory ImageGenConfig.fromPrefs(SharedPreferences sp) => ImageGenConfig._(sp);

  void _load() {
    _providerId = readPref<String>(_sp, _kProviderId) ?? '';
    _modelId = readPref<String>(_sp, _kModelId) ?? '';
    final storedSize = readPref<String>(_sp, _kSize)?.trim() ?? '';
    _size = storedSize.isEmpty ? defaultSize : storedSize;
  }

  void setTarget({required String providerId, required String modelId}) {
    final p = providerId.trim();
    final m = modelId.trim();
    if (_providerId == p && _modelId == m) return;
    _providerId = p;
    _modelId = m;
    unawaited(p.isEmpty ? _sp.remove(_kProviderId) : _sp.setString(_kProviderId, p));
    unawaited(m.isEmpty ? _sp.remove(_kModelId) : _sp.setString(_kModelId, m));
    notifyListeners();
  }

  void setProviderId(String value) {
    final v = value.trim();
    if (_providerId == v) return;
    _providerId = v;
    unawaited(v.isEmpty ? _sp.remove(_kProviderId) : _sp.setString(_kProviderId, v));
    notifyListeners();
  }

  void setModelId(String value) {
    final v = value.trim();
    if (_modelId == v) return;
    _modelId = v;
    unawaited(v.isEmpty ? _sp.remove(_kModelId) : _sp.setString(_kModelId, v));
    notifyListeners();
  }

  void setSize(String value) {
    final v = value.trim().isEmpty ? defaultSize : value.trim();
    if (_size == v) return;
    _size = v;
    unawaited(_sp.setString(_kSize, v));
    notifyListeners();
  }

  Map<String,dynamic> exportBackup() => toJson();
  Map<String, dynamic> toJson() => {
        'providerId': _providerId,
        'modelId': _modelId,
        'size': _size,
      };

  bool importBackup(Map<String, dynamic> raw, {bool merge = false}) {
    var changed = false;
    final p =
        raw['providerId'] is String ? (raw['providerId'] as String).trim() : '';
    final m =
        raw['modelId'] is String ? (raw['modelId'] as String).trim() : '';
    final s = raw['size'] is String ? (raw['size'] as String).trim() : '';
    if ((!merge || _providerId.isEmpty) && p != _providerId) {
      setProviderId(p);
      changed = true;
    }
    if ((!merge || _modelId.isEmpty) && m != _modelId) {
      setModelId(m);
      changed = true;
    }
    if (s.isNotEmpty && (!merge || !_sp.containsKey(_kSize)) && s != _size) {
      setSize(s);
      changed = true;
    }
    return changed;
  }

  void clear() {
    _providerId = '';
    _modelId = '';
    _size = defaultSize;
    unawaited(_sp.remove(_kProviderId));
    unawaited(_sp.remove(_kModelId));
    unawaited(_sp.remove(_kSize));
    notifyListeners();
  }
}

class ImageGenScope extends InheritedNotifier<ImageGenConfig> {
  const ImageGenScope({
    super.key,
    required ImageGenConfig config,
    required super.child,
  }) : super(notifier: config);

  static ImageGenConfig of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<ImageGenScope>();
    assert(scope != null, 'ImageGenScope is missing above this widget');
    return scope!.notifier!;
  }

  static ImageGenConfig read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<ImageGenScope>();
    assert(scope != null, 'ImageGenScope is missing above this widget');
    return scope!.notifier!;
  }
}
