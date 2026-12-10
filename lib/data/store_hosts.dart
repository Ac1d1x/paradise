import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'ai/content.dart';
import 'ai/conversation_model.dart' show AiCancel;
import 'ai_config.dart';
import 'backup/backup_host.dart';
import 'conversation/capability_assembler.dart';
import 'conversation/chat_host.dart';
import 'conversation/card_tool.dart' as cards;
import 'conversation/ask_tool.dart';
import 'conversation/clock_tool.dart';
import 'conversation/fetch_tool.dart';
import 'conversation/mcp_tool.dart';
import 'conversation/reply_run.dart';
import 'conversation/reply_tool.dart';
import 'conversation/reply_tool_executor.dart';
import 'human/hub.dart';
import 'models.dart';
import 'speech_config.dart';
import 'store.dart';

/// Composition-side adapters. They are allowed to know Store; the domains they
/// feed only see the narrow ports declared next to those domains.

class StoreBackupHost implements BackupHost {
  StoreBackupHost(this._s);
  final Store _s;

  @override
  SharedPreferences get prefs => _s.prefs;
  @override
  List<Chat> get chats => _s.chats;
  @override
  List<UserPersona> get personas => _s.personas;
  @override
  HumanHub? get human => _s.human;
  @override
  AiConfig? get ai => _s.aiOrNull;
  @override
  SpeechConfig? get speech => _s.speechOrNull;
  @override
  bool get loadReliable => _s.loadReliable;
  @override
  bool get onboarded => _s.onboarded;

  @override
  Map<String, dynamic> exportSettings() => {
        'dark': _s.dark,
        'textSize': _s.textSize,
        'bubbleRadius': _s.bubbleRadius,
        'haptics': _s.haptics,
        'countMuted': _s.countMuted,
        'showProcessDetails': _s.showProcessDetails,
        'showThinking': _s.showThinking,
        'showToolCalls': _s.showToolCalls,
        'baseToolsEnabled': _s.baseToolsEnabled,
        'mcpEnabled': _s.mcpEnabled,
        'skillsEnabled': _s.skillsEnabled,
        'agentMode': _s.agentMode,
        'agentMaxPass': _s.agentMaxPass,
        'userBio': _s.userBio,
        'locale': _s.localeTag,
        'wallpaperPath': _s.wallpaperPath,
        'wallpaperBlur': _s.wallpaperBlur,
        'wallpaperBubbleGrad': _s.wallpaperBubbleGrad,
        'wallpaperColor': _s.wallpaperColor,
      };

  @override
  int applySettings(Map<String, dynamic> settings, {required bool merge}) {
    var n = 0;
    bool keep(String pref) => merge && _s.prefs.containsKey(pref);
    void put<T>(String key, T value, void Function(T) apply, String pref) {
      if (keep(pref)) return;
      final v = settings[key];
      if (v is T && !(merge && v == value)) {
        apply(v);
        n++;
      }
    }

    put('dark', _s.dark, _s.setDark, 'dark');
    put('textSize', _s.textSize, _s.setTextSize, 'textSize');
    put('bubbleRadius', _s.bubbleRadius, _s.setRadius, 'radius');
    put('haptics', _s.haptics, _s.setHaptics, 'haptics');
    put('countMuted', _s.countMuted, _s.setCountMuted, 'countMuted');
    put('showProcessDetails', _s.showProcessDetails,
        _s.setShowProcessDetails, 'showProcessDetails');
    put('showThinking', _s.showThinking, _s.setShowThinking, 'showThinking');
    put('showToolCalls', _s.showToolCalls, _s.setShowToolCalls,
        'showToolCalls');
    put('baseToolsEnabled', _s.baseToolsEnabled, _s.setBaseToolsEnabled,
        'baseToolsEnabled');
    put('mcpEnabled', _s.mcpEnabled, _s.setMcpEnabled, 'mcpEnabled');
    put('skillsEnabled', _s.skillsEnabled, _s.setSkillsEnabled,
        'skillsEnabled');
    put('agentMode', _s.agentMode, _s.setAgentMode, 'agentMode');
    put('agentMaxPass', _s.agentMaxPass, _s.setAgentMaxPass, 'agentMaxPass');

    // Old backups only carried showThinking / agentMode. When the new keys
    // are absent, derive the unified process model without touching the
    // capability defaults.
    if (!settings.containsKey('showProcessDetails') &&
        !keep('showProcessDetails')) {
      final legacy = settings['showThinking'] == true ||
          settings['agentMode'] == true;
      if (legacy != _s.showProcessDetails) {
        _s.setShowProcessDetails(legacy);
        n++;
      }
    }
    if (!settings.containsKey('showToolCalls') && !keep('showToolCalls')) {
      final legacy = settings['agentMode'] == true;
      if (legacy != _s.showToolCalls) {
        _s.setShowToolCalls(legacy);
        n++;
      }
    }
    put('userBio', _s.userBio, (v) => _s.setProfile(bio: v), 'userBio');
    final locale = settings['locale'];
    final wantedLocale = locale is String && locale.isNotEmpty ? locale : null;
    if (!keep('locale') &&
        !(merge && (wantedLocale == null || wantedLocale == _s.localeTag)) &&
        (locale is String ||
            (settings.containsKey('locale') && locale == null))) {
      _s.setLocale(wantedLocale);
      n++;
    }
    if (!keep('wallpaper')) {
      final wallpaper = settings['wallpaperPath'];
      if (!(merge && wallpaper is String && wallpaper.isEmpty)) {
        put('wallpaperPath', _s.wallpaperPath, _s.setWallpaper, 'wallpaper');
      }
      put('wallpaperBlur', _s.wallpaperBlur, _s.setWallpaperBlur,
          'wallpaperBlur');
      put('wallpaperBubbleGrad', _s.wallpaperBubbleGrad,
          _s.setWallpaperBubbleGrad, 'wallpaperBubbleGrad');
      final wc = settings['wallpaperColor'];
      final wantedColor = wc is int && wc != 0 ? wc : null;
      if (!keep('wallpaperColor') &&
          !(merge &&
              (wantedColor == null || wantedColor == _s.wallpaperColor)) &&
          (wc is int ||
              (settings.containsKey('wallpaperColor') && wc == null))) {
        _s.setWallpaperColor(wantedColor);
        n++;
      }
    }
    return n;
  }

  @override
  void upsertRestoredChat(Chat chat) {
    final at = _s.chats.indexWhere((e) => e.id == chat.id);
    if (at >= 0) {
      _s.unlistenChat(_s.chats[at]);
      _s.chats[at] = chat;
    } else {
      _s.chats.add(chat);
    }
    _s.listenChat(chat);
  }

  @override
  void savePersonas() => _s.savePersonas();
  @override
  void chatsChanged() => _s.chatsChanged();
  @override
  void bump({bool dataChanged = true}) => _s.bump(dataChanged: dataChanged);
}

class StoreChatHost implements ChatRuntimeHost {
  StoreChatHost(this._s);
  final Store _s;

  @override
  void bump({bool dataChanged = true}) => _s.bump(dataChanged: dataChanged);
  @override
  void backupDirty() => _s.markBackupDirty();
  @override
  AiConfig? get ai => _s.aiOrNull;
  @override
  SpeechConfig? get speech => _s.speechOrNull;
  @override
  void noteServing(String model) => _s.lastServedBy = model;
  @override
  bool get humanOn => _s.humanOn;
  @override
  int get humanInboundDebounceMs =>
      _s.human?.settings.inboundDebounceMs ?? 0;
  @override
  void humanInterrupt(Chat chat) => _s.humanInterrupt(chat);
  @override
  void humanOnUser(Chat chat, String text) => _s.humanOnUser(chat, text);
  @override
  Future<bool> humanReply(Chat chat) => _s.humanReply(chat);
  @override
  String humanDescribe(Msg message) => _s.humanDescribe(message);
  @override
  String humanDescribeFor(Chat chat, Msg message) =>
      _s.humanDescribeFor(chat, message);
  @override
  String stickerMeaning(String id) => _s.stickerMeaning(id);
  @override
  List<HTool> generationTools(Chat chat,
          {required GenerationSend send, AiCancel? cancel}) =>
      _s.generationToolsFor(chat, send: send, cancel: cancel);
  @override
  bool canSeeImages(Chat chat) => _s.canSeeImages(chat);
  @override
  bool humanToolsOn(Chat chat) => _s.humanToolsOn(chat);
  @override
  CapabilitySwitches capabilitySwitches(Chat chat) =>
      _s.capabilitySwitches(chat);
  @override
  Future<AssembledCapabilities> capabilitiesFor(
    Chat chat,
    ConversationRun run, {
    required GenerationSend send,
  }) async {
    final switches = _s.capabilitySwitches(chat);
    final sendCard = cards.sendCardTool(
      send: send,
      readBytes: (path) => _s.wsReadBytes(chat, path),
    );
    final hub = _s.human;
    final mcpEntries = [
      for (final tool in hub?.mcp.tools ?? const [])
        McpToolEntry(
          key: tool.key,
          serverId: tool.serverId,
          serverName: tool.serverName,
          name: tool.name,
          description: tool.description,
          schema: tool.schema,
        ),
    ];
    final mcpServers = [
      for (final server in hub?.mcpServers ?? const [])
        McpServerSummary(
          id: server.id,
          name: server.name,
          enabled: server.enabled,
          error: hub?.mcp.errors[server.id],
        ),
    ];
    final mcpTool = progressiveMcpTool(
      servers: () => mcpServers,
      tools: () => mcpEntries,
      call: (entry, args) {
        final tool = hub?.mcp.tools
            .where((candidate) => candidate.key == entry.key)
            .firstOrNull;
        if (tool == null) {
          return Future.value('Error: that MCP tool is gone.');
        }
        return hub!.mcp.call(tool, args);
      },
      permFor: hub?.permFor,
      askHandler: hub?.askHandler,
    );
    final baseTools = [
      sendCard,
      clockTool(() => (
            nowMs: _s.nowMs,
            lastUserAt: chat.human.lastUserAt,
            lastAiAt: chat.human.lastAiAt,
          )),
      askQuestionTool((question, options, {required multi}) =>
          _s.askQuestionPoll(chat, run, question, options, multi: multi)),
      fetchUrlTool(
        fetchPage: (url, {required headers}) async {
          final response = await http.get(url, headers: headers);
          return (statusCode: response.statusCode, body: response.body);
        },
      ),
    ];
    final workspaceTools = switches.workspaceEnabled
        ? await _s.wsTools(chat, run)
        : const <HTool>[];
    final generationTools = _s.generationToolsFor(chat, send: send);
    final mcpPrompt = buildMcpCatalogSummary(mcpServers, mcpEntries);
    return const CapabilityAssembler().assemble(
      switches: switches,
      inputs: CapabilityInputs(
        baseTools: baseTools,
        workspaceTools: workspaceTools,
        mcpTool: mcpTool,
        skillTool: _s.skillToolFor(chat),
        generationTools: generationTools,
        workspacePrompt:
            switches.workspaceEnabled ? await _s.wsPrompt(chat) : null,
        mcpPrompt: mcpPrompt.isEmpty ? null : '# MCP catalogue\n$mcpPrompt',
        skillsPrompt: _s.skillFragmentFor(chat),
        workspaceReady: workspaceTools.isNotEmpty,
      ),
    );
  }
  @override
  Future<List<HTool>> workspaceTools(Chat chat, [ConversationRun? run]) =>
      _s.wsTools(chat, run);
  @override
  Future<String?> workspacePrompt(Chat chat) => _s.wsPrompt(chat);
  @override
  int workspaceLocalToolCount(Chat chat) => _s.wsLocalToolCount(chat);
  @override
  Future<Uint8List> workspaceReadBytes(Chat chat, String path) =>
      _s.wsReadBytes(chat, path);
  @override
  void closeWorkspaceSessions(String chatId) =>
      _s.closeWorkspaceSessions(chatId);

  @override
  HTool? sendCardTool(Chat chat, {required cards.CardSend send}) =>
      cards.sendCardTool(
        send: send,
        readBytes: (path) => _s.wsReadBytes(chat, path),
      );
  @override
  Future<ToolResultPart> invokeTool(ToolCallPart call, Map<String, HTool> tools) {
    final hub = _s.human;
    return executeReplyTool(call, tools,
        permFor: hub?.permFor, askHandler: hub?.askHandler);
  }

  @override
  String mcpServerFor(Chat chat, ToolCallPart call) {
    final hub = _s.human;
    if (!_s.mcpEnabled) return '';
    if (call.name == 'mcp' &&
        '${call.args['action'] ?? ''}'.trim().toLowerCase() == 'call') {
      final key = '${call.args['tool'] ?? ''}';
      return hub?.mcp.tools
              .where((tool) => tool.key == key)
              .firstOrNull
              ?.serverName ??
          '';
    }
    return '';
  }

  @override
  void logTool(String line) => _s.human?.logTool(line);
}
