import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai/errors.dart';
import 'conversation/reply_tool.dart' show ToolPerm;
import 'mcp/mcp_client.dart';
import 'tool_permissions.dart';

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
  ToolCenter._(this._sp) : _permissions = ToolPermissions.load(_sp) {
    _permissions.onChanged = () {
      onBackupDirty?.call();
      notifyListeners();
    };
  }
  final SharedPreferences _sp;
  final ToolPermissions _permissions;

  static const _mcpKey = 'tools.mcp.v1';
  final List<McpServerConfig> _servers = [];
  int _mcpConfigVersion = 0;
  int get mcpConfigVersion => _mcpConfigVersion;
  Future<void>? _mcpRefreshJob;
  final McpHub mcp = McpHub();
  final List<String> toolLog = [];

  /// Set by the UI. Called when a tool permission is `ask`.
  Future<bool> Function(String tool, Map<String, dynamic> args)? askHandler;

  List<McpServerConfig> get mcpServers => List.unmodifiable(_servers);
  Map<String, String> get perms => _permissions.perms;

  bool loadReliable = true;
  VoidCallback? onBackupDirty;

  Map<String, dynamic> exportBackup() => _permissions.exportBackup();
  bool importBackup(Map<String, dynamic> data, {required bool overwrite}) =>
      _permissions.importBackup(data, overwrite: overwrite);
  ToolPerm permFor(String tool, {required bool external}) =>
      _permissions.permFor(tool, external: external);
  bool enabledFor(String tool, {bool external = false}) =>
      _permissions.enabledFor(tool, external: external);
  bool askBeforeUse(String tool, {bool external = false}) =>
      _permissions.askBeforeUse(tool, external: external);
  void setEnabled(String tool, bool enabled, {bool external = false}) =>
      _permissions.setEnabled(tool, enabled, external: external);
  void setAskBeforeUse(String tool, bool ask, {bool external = false}) =>
      _permissions.setAskBeforeUse(tool, ask, external: external);
  void setPerm(String tool, ToolPerm perm) =>
      _permissions.setPerm(tool, perm);

  static ToolCenter load(SharedPreferences sp) {
    final center = ToolCenter._(sp);
    center.loadReliable = center._permissions.loadReliable;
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

  void _saveMcp() {
    _sp.setString(
      _mcpKey,
      jsonEncode([for (final s in _servers) s.toJson()]),
    );
  }

}
