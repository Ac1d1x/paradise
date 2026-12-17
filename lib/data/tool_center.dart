import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai/errors.dart';
import 'conversation/reply_tool.dart' show ToolPerm, permOf;
import 'mcp/mcp_client.dart';

// The permissions UI and persistence share the same built-in tool names.
const kBaseTools = ['send_card', 'ask'];
const kCompanionTools = ['remind'];
const kExtendedTools = ['web_search', 'web_fetch', 'read_skill'];
const kWorkspaceTools = {
  'exec_command',
  'write_stdin',
  'apply_patch',
  'view_image',
};

const kBuiltinTools = [
  ...kBaseTools,
  ...kExtendedTools,
  ...kCompanionTools,
  ...kWorkspaceTools,
];

/// Independent owner of global tool permissions, interactive approval,
/// MCP servers/discovery, and the rolling tool call log.
class ToolCenter extends ChangeNotifier {
  ToolCenter._(this._sp);
  final SharedPreferences _sp;

  // Discard retired built-ins while keeping grants for undiscovered MCP servers.
  static bool _knownTool(String name) =>
      kBuiltinTools.contains(name) || name == 'mcp' || name.startsWith('mcp_');

  static const _permsKey = 'tools.perms.v1';
  static const _mcpKey = 'tools.mcp.v1';

  final Map<String, String> _perms = {};
  final List<McpServerConfig> _servers = [];
  int _mcpConfigVersion = 0;
  Future<void>? _mcpRefreshJob;
  final McpHub mcp = McpHub();
  final List<String> toolLog = [];

  /// Set by the UI. Called when a tool permission is `ask`.
  Future<bool> Function(String tool, Map<String, dynamic> args)? askHandler;

  List<McpServerConfig> get mcpServers => List.unmodifiable(_servers);
  Map<String, String> get perms => Map.unmodifiable(_perms);

  bool loadReliable = true;
  VoidCallback? onBackupDirty;

  // MCP endpoints, headers and grants belong to the local device. Only
  // restrictive permissions are portable, never an automatic approval.
  Map<String, dynamic> exportBackup() => {
        for (final entry in _perms.entries)
          if (entry.value != ToolPerm.allow.name) entry.key: entry.value,
      };

  bool importBackup(Map<String, dynamic> data, {required bool overwrite}) {
    var changed = false;
    for (final entry in data.entries) {
      if (!_knownTool(entry.key) || entry.value is! String ||
          (!overwrite && _perms.containsKey(entry.key))) {
        continue;
      }
      final perm = permOf(entry.value as String);
      if (perm == ToolPerm.allow || _perms[entry.key] == perm.name) continue;
      _perms[entry.key] = perm.name;
      changed = true;
    }
    if (changed) {
      _savePerms();
      notifyListeners();
    }
    return changed;
  }

  static ToolCenter load(SharedPreferences sp) {
    final center = ToolCenter._(sp);
    try {
      final rawPerms = sp.getString(_permsKey);
      if (rawPerms != null) {
        final decoded = jsonDecode(rawPerms);
        if (decoded is! Map) center.loadReliable = false;
        if (decoded is Map) {
          for (final e in decoded.entries) {
            final name = e.key as String;
            if (_knownTool(name)) center._perms[name] = '${e.value}';
          }
        }
      }
    } catch (_) {
      center.loadReliable = false;
    }
    try {
      final rawMcp = sp.getString(_mcpKey);
      if (rawMcp != null) {
        final decoded = jsonDecode(rawMcp);
        if (decoded is! List) center.loadReliable = false;
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              center._servers.add(
                McpServerConfig.fromJson(Map<String, dynamic>.from(item)),
              );
            }
          }
        }
      }
    } catch (_) {
      center.loadReliable = false;
    }
    return center;
  }

  ToolPerm permFor(String tool, {required bool external}) {
    final raw = _perms[tool];
    if (raw != null) return permOf(raw);
    return external ? ToolPerm.ask : ToolPerm.allow;
  }

  void setPerm(String tool, ToolPerm perm) {
    _perms[tool] = perm.name;
    _savePerms();
    notifyListeners();
  }

  void upsertServer(McpServerConfig config) {
    _servers.removeWhere((s) => s.id == config.id);
    _servers.add(config);
    _mcpConfigVersion++;
    _saveMcp();
    notifyListeners();
  }

  void removeServer(String id) {
    _servers.removeWhere((s) => s.id == id);
    _mcpConfigVersion++;
    _saveMcp();
    notifyListeners();
  }

  void toggleServer(String id, bool enabled) {
    final hit = _servers.where((s) => s.id == id).firstOrNull;
    if (hit == null) return;
    hit.enabled = enabled;
    _mcpConfigVersion++;
    _saveMcp();
    notifyListeners();
  }

  Future<void> refreshMcp({AiCancel? cancel}) {
    final running = _mcpRefreshJob;
    if (running != null) return running;
    final job = _refreshMcpUntilStable(cancel);
    _mcpRefreshJob = job;
    return job.whenComplete(() {
      if (identical(_mcpRefreshJob, job)) _mcpRefreshJob = null;
    });
  }

  Future<void> _refreshMcpUntilStable(AiCancel? cancel) async {
    while (true) {
      final version = _mcpConfigVersion;
      await mcp.refresh(_servers, cancel: cancel);
      if (cancel?.cancelled == true) return;
      if (version == _mcpConfigVersion) break;
    }
    notifyListeners();
  }

  void logTool(String line) {
    toolLog.add('${DateTime.now().toIso8601String().substring(11, 19)} $line');
    if (toolLog.length > 120) toolLog.removeAt(0);
    notifyListeners();
  }

  void _savePerms() {
    onBackupDirty?.call();
    _sp.setString(_permsKey, jsonEncode(_perms));
  }

  void _saveMcp() {
    _sp.setString(
      _mcpKey,
      jsonEncode([for (final s in _servers) s.toJson()]),
    );
  }
}
