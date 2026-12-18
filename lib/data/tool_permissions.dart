import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'conversation/reply_tool.dart' show ToolPerm, permOf;

class ToolPermissions {
  ToolPermissions._(this._prefs);

  static const _permsKey = 'tools.perms.v1';
  static const _enabledKey = 'tools.enabled.v1';
  static const _askKey = 'tools.ask.v1';
  static const _knownTools = {
    'send_card', 'ask', 'web_search', 'web_fetch', 'read_skill', 'remind',
    'exec_command', 'write_stdin', 'apply_patch', 'view_image', 'mcp'
  };

  final SharedPreferences _prefs;
  final Map<String, String> _permissions = {};
  final Map<String, bool> _enabled = {};
  final Map<String, bool> _ask = {};
  bool loadReliable = true;
  VoidCallback? onChanged;

  Map<String, String> get perms => Map.unmodifiable(_permissions);

  static ToolPermissions load(SharedPreferences prefs) {
    final result = ToolPermissions._(prefs);
    try {
      final raw = prefs.getString(_permsKey);
      if (raw != null) {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) {
          result.loadReliable = false;
        } else {
          for (final entry in decoded.entries) {
            final name = '${entry.key}';
            if (_known(name)) result._permissions[name] = '${entry.value}';
          }
        }
      }
    } catch (_) {
      result.loadReliable = false;
    }
    result._readBooleanMap(prefs.getString(_enabledKey), result._enabled);
    result._readBooleanMap(prefs.getString(_askKey), result._ask);
    return result;
  }

  static bool _known(String name) =>
      _knownTools.contains(name) || name.startsWith('mcp_');

  void _readBooleanMap(String? raw, Map<String, bool> target) {
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        loadReliable = false;
        return;
      }
      for (final entry in decoded.entries) {
        final name = '${entry.key}';
        if (_known(name) && entry.value is bool) target[name] = entry.value as bool;
      }
    } catch (_) {
      loadReliable = false;
    }
  }

  ToolPerm permFor(String tool, {required bool external}) =>
      !enabledFor(tool)
          ? ToolPerm.deny
          : askBeforeUse(tool, external: external)
              ? ToolPerm.ask
              : ToolPerm.allow;

  bool enabledFor(String tool, {bool external = false}) =>
      _enabled[tool] ?? permOf(_permissions[tool]) != ToolPerm.deny;

  bool askBeforeUse(String tool, {bool external = false}) =>
      _ask[tool] ??
      (_permissions.containsKey(tool)
          ? permOf(_permissions[tool]) == ToolPerm.ask
          : external);

  void setEnabled(String tool, bool enabled, {bool external = false}) {
    final previousAsk = _ask[tool] ??
        (_permissions[tool] == ToolPerm.deny.name
            ? external
            : askBeforeUse(tool, external: external));
    _enabled[tool] = enabled;
    _ask.putIfAbsent(tool, () => previousAsk);
    _save();
  }

  void setAskBeforeUse(String tool, bool ask, {bool external = false}) {
    _enabled.putIfAbsent(tool, () => true);
    _ask[tool] = ask;
    _save();
  }

  void setPerm(String tool, ToolPerm permission) {
    _enabled[tool] = permission != ToolPerm.deny;
    _ask[tool] = permission == ToolPerm.ask;
    _permissions[tool] = permission.name;
    _save();
  }

  Map<String, dynamic> exportBackup() => {
        for (final tool in {..._permissions.keys, ..._enabled.keys, ..._ask.keys})
          if (!enabledFor(tool) || askBeforeUse(tool))
            tool: enabledFor(tool) ? ToolPerm.ask.name : ToolPerm.deny.name,
      };

  bool importBackup(Map<String, dynamic> data, {required bool overwrite}) {
    var changed = false;
    for (final entry in data.entries) {
      if (!_known(entry.key) ||
          entry.value is! String ||
          (!overwrite && _permissions.containsKey(entry.key))) {
        continue;
      }
      final permission = permOf(entry.value as String);
      if (permission == ToolPerm.allow ||
          _permissions[entry.key] == permission.name) {
        continue;
      }
      _permissions[entry.key] = permission.name;
      _enabled[entry.key] = permission != ToolPerm.deny;
      _ask[entry.key] = permission == ToolPerm.ask;
      changed = true;
    }
    if (changed) _save();
    return changed;
  }

  void _save() {
    for (final tool in {..._enabled.keys, ..._ask.keys}) {
      _permissions[tool] = !enabledFor(tool)
          ? ToolPerm.deny.name
          : askBeforeUse(tool)
              ? ToolPerm.ask.name
              : ToolPerm.allow.name;
    }
    _prefs.setString(_enabledKey, jsonEncode(_enabled));
    _prefs.setString(_askKey, jsonEncode(_ask));
    _prefs.setString(_permsKey, jsonEncode(_permissions));
    onChanged?.call();
  }
}
