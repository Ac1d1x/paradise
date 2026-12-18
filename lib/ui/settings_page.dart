import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/anim.dart';
import '../core/overlays.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../app_info.dart' show appVersion;
import '../data/backup/backup_module.dart';
import '../data/models.dart';
import '../data/speech_config.dart';
import '../data/ai/schema.dart';
import '../data/store.dart';
import '../l10n/x.dart';
import 'bubble.dart';
import 'about_page.dart';
import 'storage_page.dart';
import 'backup_remote_page.dart';
import 'wallpaper.dart';
import 'wallpaper_page.dart';
import 'workspace/workspace_pages.dart';
import 'skills_page.dart';
import 'world_book_page.dart';
import 'ai_model_picker.dart';
import 'ai_reply_page.dart';
import 'ai_settings_page.dart';
import 'capability_pages.dart';
import 'speech_page.dart';
import 'recall_settings_page.dart';
import 'web_search_page.dart';
import 'human_pages.dart' show openHumanSettings;
import 'tg_cells.dart';

// IconBackgroundColors pairs top and bottom
const _blue = [Color(0xFF1CA5ED), Color(0xFF1488E1)];
const _orange = [Color(0xFFF09F1B), Color(0xFFE18A11)];
const _green = [Color(0xFF55CA47), Color(0xFF27B434)];
const _red = [Color(0xFFF45255), Color(0xFFDF3955)];
const _blueDeep = [Color(0xFF4F85F6), Color(0xFF3568E8)];
const _purple = [Color(0xFFC46EF4), Color(0xFF9F55DF)];
const _cyan = [Color(0xFF32C0CE), Color(0xFF1D9CC6)];
const _teal = [Color(0xFF34B3A0), Color(0xFF1E9184)];
const _gray = [Color(0xFF8699AA), Color(0xFF6E8397)];

// settings tab like SettingsActivity big avatar then gradient icon rows
class SettingsTab extends StatelessWidget {
  const SettingsTab({super.key});

  void _open(
      BuildContext c, String title, List<Widget> Function(BuildContext) kids) {
    Navigator.of(c).push(TgRoute(
        builder: (_) => TgSettingsPage(
              title: title,
              builder: (context, _) => ListView(
                padding: EdgeInsets.only(
                    bottom: MediaQuery.paddingOf(context).bottom + 24),
                physics: const ClampingScrollPhysics(),
                children: kids(context),
              ),
            )));
  }

  void _openAi(BuildContext c) {
    Navigator.of(c).push(TgRoute(builder: (_) => const AiSettingsPage()));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    final st = context.store;
    final mq = MediaQuery.of(context);
    final top = mq.padding.top;
    return ColoredBox(
      color: p.gray,
      child: Stack(children: [
        Positioned.fill(
          child: ListView(
            physics: const ClampingScrollPhysics(),
            padding: EdgeInsets.only(
                top: top + 56 + 12, bottom: mq.padding.bottom + 56 + 8 + 24),
            children: [
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                TgGroup(header: l.settingsGroupCore, children: [
                  TgSettingsCell(
                    icon: Ic.ai,
                    colors: _purple,
                    title: l.settingsAi,
                    sub: AiScope.of(context).ready
                        ? aiProviderSummary(AiScope.of(context), l)
                        : l.settingsAiSubNone,
                    onTap: () => _openAi(context),
                  ),
                  TgSettingsCell(
                      icon: Ic.unmute,
                      colors: _cyan,
                      title: l.speechTitle,
                      sub: speechSummary(context, l),
                      last: true,
                      onTap: () => openSpeechSettings(context)),
                ]),
                TgGroup(header: l.settingsGroupMemoryContext, children: [
                  TgSettingsCell(
                      icon: Ic.chats,
                      colors: _teal,
                      title: l.aiCompactionHeader,
                      sub: aiReplySummary(st),
                      onTap: () => openAiReplySettings(context)),
                  TgSettingsCell(
                    icon: Ic.pin,
                    colors: _orange,
                    title: l.recallTitle,
                    sub: recallSettingsSummary(st, l),
                    onTap: () => Navigator.of(context).push(
                        TgRoute(builder: (_) => const RecallSettingsPage())),
                  ),
                  ListenableBuilder(
                    listenable: st.worldBooks,
                    builder: (_, __) => TgSettingsCell(
                        icon: Ic.book,
                        colors: _teal,
                        title: l.worldBookTitle,
                        sub: worldBookSummary(st, l),
                        last: true,
                        onTap: () => openWorldBooks(context)),
                  ),
                ]),
                TgGroup(header: l.settingsGroupCapabilities, children: [
                  TgSettingsCell(
                      icon: Ic.list,
                      colors: _blue,
                      title: l.baseToolsTitle,
                      sub: baseToolsSummary(context),
                      onTap: () => openBaseTools(context)),
                  ListenableBuilder(
                    listenable: st.webConfig,
                    builder: (_, __) => TgSettingsCell(
                        icon: Ic.search,
                        colors: _blueDeep,
                        title: l.webSearchTitle,
                        sub: webSearchSummary(st, l),
                        onTap: () => openWebSearchSettings(context)),
                  ),
                  ListenableBuilder(
                    listenable: st.human ?? st,
                    builder: (_, __) => TgSettingsCell(
                        icon: Ic.smile,
                        colors: _cyan,
                        title: l.humanTitle,
                        sub: humanSettingsSummary(st, l),
                        onTap: () => openHumanSettings(context)),
                  ),
                  ListenableBuilder(
                    listenable: st.workspace,
                    builder: (_, __) => TgSettingsCell(
                        icon: Ic.folder,
                        colors: _gray,
                        title: l.wsTitle,
                        sub: st.workspace.all.isEmpty
                            ? l.wsSub
                            : wsSettingsSummary(st),
                        onTap: () => openWorkspaceSettings(context)),
                  ),
                  ListenableBuilder(
                    listenable: st.tools,
                    builder: (_, __) => TgSettingsCell(
                        icon: Ic.globe,
                        colors: _purple,
                        title: l.mcpTitle,
                        sub: mcpSettingsSummary(context),
                        onTap: () => openMcpSettings(context)),
                  ),
                  ListenableBuilder(
                    listenable: st.skills,
                    builder: (_, __) => TgSettingsCell(
                        icon: Ic.fileCode,
                        colors: _purple,
                        title: l.skillTitle,
                        sub: skillSettingsSummary(st, l),
                        last: true,
                        onTap: () => openSkillsSettings(context)),
                  ),
                ]),
                TgGroup(header: l.settingsGroupDisplaySystem, children: [
                  TgSettingsCell(
                      icon: Ic.palette,
                      colors: _orange,
                      title: l.settingsAppearance,
                      sub: l.settingsAppearanceSub,
                      onTap: () =>
                          _open(context, l.settingsAppearance, _appearance)),
                  TgSettingsCell(
                      icon: Ic.bell,
                      colors: _red,
                      title: l.settingsNotifications,
                      sub: st.haptics
                          ? l.settingsVibrationOn
                          : l.settingsVibrationOff,
                      onTap: () => _open(
                          context, l.settingsNotifications, _notifications)),
                  TgSettingsCell(
                      icon: Ic.globe,
                      colors: _green,
                      title: l.settingsLanguage,
                      sub: languageLabel(st.localeTag, l),
                      onTap: () => _openLanguage(context)),
                  TgSettingsCell(
                      icon: Ic.storage,
                      colors: _blueDeep,
                      title: l.settingsData,
                      sub: l.settingsDataSub(
                          st.chats.length, fileSize(st.attachBytes)),
                      onTap: () => _open(context, l.settingsData, _data)),
                  TgSettingsCell(
                    icon: Ic.info,
                    colors: _gray,
                    title: l.settingsAbout,
                    sub: l.settingsAboutSub(appVersion),
                    onTap: () => openAboutPage(context),
                  ),
                ]),
              ]),
            ],
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: ClipRect(
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
              child: Container(
                decoration: BoxDecoration(
                  color: p.gray.withValues(alpha: p.dark ? 0.80 : 0.84),
                  border:
                      Border(bottom: BorderSide(color: p.divider, width: 0.5)),
                ),
                padding: EdgeInsets.only(top: top),
                child: SizedBox(
                  height: 58,
                  child: Row(children: [
                    const SizedBox(width: 20),
                    Expanded(
                        child: Text(l.settingsTitle,
                            style: TextStyle(
                                color: p.title,
                                fontSize: 28,
                                fontWeight: FontWeight.w700,
                                decoration: TextDecoration.none))),
                    const SizedBox(width: 20),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  List<Widget> _appearance(BuildContext context) {
    final st = context.store;
    final l = context.l;
    final p = context.p;
    return [
      TgSection(
        header: l.aiReplyTitle,
        footer: l.settingsGlobalDisplayHint,
        children: [
          TgCheckCell(
            title: l.processDetailsTitle,
            subtitle: l.processDetailsSub,
            value: st.showProcessDetails,
            divider: st.showProcessDetails,
            onChanged: st.setShowProcessDetails,
          ),
          if (st.showProcessDetails) ...[
            TgCheckCell(
              title: l.processThinking,
              subtitle: l.processThinkingSub,
              value: st.showThinking,
              onChanged: st.setShowThinking,
            ),
            TgCheckCell(
              title: l.processToolCalls,
              subtitle: l.processToolCallsSub,
              value: st.showToolCalls,
              onChanged: st.setShowToolCalls,
            ),
          ],
          TgCheckCell(
            title: l.aiReplyMarkdown,
            subtitle: l.aiReplyMarkdownSub,
            value: !st.stripMarkdownInCharacterMode,
            divider: false,
            onChanged: (value) => st.setStripMarkdownInCharacterMode(!value),
          ),
        ],
      ),
      TgGroup(header: l.appearanceTheme, children: [
        TgSettingsCell(
            icon: Ic.moon,
            colors: _cyan,
            title: l.appearanceNightMode,
            last: true,
            trailing: TgSwitch(value: st.dark, onChanged: st.setDark),
            onTap: () => st.setDark(!st.dark)),
      ]),
      TgGroupHeader(l.appearancePreview),
      const _Preview(),
      TgGroup(header: l.wallpaperHeader, children: [
        TgSettingsCell(
          icon: Ic.image,
          colors: _blue,
          title: l.wallpaperRow,
          sub: st.wallpaperPath.isEmpty
              ? l.wallpaperNone
              : wallpaperFileName(st.wallpaperPath),
          onTap: () => openWallpaperSheet(context),
        ),
        // the blur switch only means something once there is a picture behind
        // it, and an always-on row that does nothing is worse than a hidden one
        TgExpandable(
          expanded: st.wallpaperPath.isNotEmpty,
          child: TgSettingsCell(
            icon: Ic.image,
            colors: _gray,
            title: l.wallpaperBlur,
            sub: l.wallpaperBlurSub,
            trailing: TgSwitch(
                value: st.wallpaperBlur, onChanged: st.setWallpaperBlur),
            last: true,
            onTap: () => st.setWallpaperBlur(!st.wallpaperBlur),
          ),
        ),
      ]),
      TgExpandable(
        expanded: st.wallpaperPath.isNotEmpty,
        child: TgGroup(header: l.wallpaperColorHeader, children: [
          WallpaperSwatches(path: st.wallpaperPath),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(l.wallpaperColorFooter,
                style: TextStyle(
                    color: p.subtitle,
                    fontSize: 13,
                    height: 1.35,
                    decoration: TextDecoration.none)),
          ),
          // Only once a seed has recoloured the bubble does it gradient at all,
          // so putting this above the swatches would offer a control that cannot
          // do anything yet.
          TgExpandable.list(
            expanded: st.wallpaperColor != null,
            children: [
              Container(height: .5, color: p.divider),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l.wallpaperBubbleGrad,
                          style: TextStyle(
                              color: p.title,
                              fontSize: 16,
                              decoration: TextDecoration.none)),
                      const SizedBox(height: 10),
                      TgSegmented(
                        labels: [
                          l.wallpaperBubbleGradSubtle,
                          l.wallpaperBubbleGradMedium,
                          l.wallpaperBubbleGradStrong
                        ],
                        index: st.wallpaperBubbleGrad,
                        onChanged: st.setWallpaperBubbleGrad,
                      ),
                      const SizedBox(height: 10),
                      Text(l.wallpaperBubbleGradSub,
                          style: TextStyle(
                              color: p.subtitle,
                              fontSize: 13,
                              height: 1.35,
                              decoration: TextDecoration.none)),
                    ]),
              ),
            ],
          ),
        ]),
      ),
      TgGroup(header: l.appearanceTextSize, children: [
        Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Row(children: [
              Expanded(
                  child: Text(l.appearanceSize,
                      style: TextStyle(
                          color: context.p.title,
                          fontSize: 16,
                          decoration: TextDecoration.none,
                          fontWeight: FontWeight.w400))),
              Text(L10n.number('#,##0').format(st.textSize.round()),
                  style: TextStyle(
                      color: context.p.accent,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      decoration: TextDecoration.none))
            ])),
        Padding(
            padding: const EdgeInsets.fromLTRB(2, 0, 2, 6),
            child: TgSlider(
                value: st.textSize,
                min: 12,
                max: 30,
                onChanged: st.setTextSize)),
      ]),
      TgGroup(header: l.appearanceCorners, children: [
        Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Row(children: [
              Expanded(
                  child: Text(l.appearanceRadius,
                      style: TextStyle(
                          color: context.p.title,
                          fontSize: 16,
                          decoration: TextDecoration.none,
                          fontWeight: FontWeight.w400))),
              Text(L10n.number('#,##0').format(st.bubbleRadius.round()),
                  style: TextStyle(
                      color: context.p.accent,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      decoration: TextDecoration.none))
            ])),
        Padding(
            padding: const EdgeInsets.fromLTRB(2, 0, 2, 6),
            child: TgSlider(
                value: st.bubbleRadius,
                min: 0,
                max: 17,
                onChanged: st.setRadius)),
      ]),
      const SizedBox(height: 12),
      TgGroup(children: [
        TgSettingsCell(
          icon: Ic.regen,
          colors: _gray,
          title: l.appearanceReset,
          last: true,
          onTap: () {
            st.setTextSize(16);
            st.setRadius(17);
          },
        ),
      ]),
    ];
  }

  List<Widget> _notifications(BuildContext context) {
    final st = context.store;
    final l = context.l;
    return [
      TgGroup(header: l.notifAlerts, children: [
        TgSettingsCell(
            icon: Ic.bell,
            colors: _red,
            title: l.notifVibrate,
            sub: l.notifVibrateSub,
            trailing: TgSwitch(value: st.haptics, onChanged: st.setHaptics),
            onTap: () => st.setHaptics(!st.haptics)),
        TgSettingsCell(
            icon: Ic.mute,
            colors: _orange,
            title: l.notifCountMuted,
            sub: l.notifCountMutedSub,
            last: true,
            trailing:
                TgSwitch(value: st.countMuted, onChanged: st.setCountMuted),
            onTap: () => st.setCountMuted(!st.countMuted)),
      ]),
      Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
          child: Text(l.notifFooter,
              style: TextStyle(
                  color: context.p.subtitle,
                  fontSize: 13,
                  height: 1.3,
                  decoration: TextDecoration.none,
                  fontWeight: FontWeight.w400))),
    ];
  }

  List<Widget> _data(BuildContext context) {
    final st = context.store;
    final l = context.l;
    final msgs = st.chats.fold<int>(0, (a, c) => a + c.msgs.length);
    final media = st.chats.fold<int>(
        0,
        (a, c) =>
            a +
            c.msgs
                .where((m) =>
                    m.kind == MsgKind.photo ||
                    m.kind == MsgKind.video ||
                    m.kind == MsgKind.file ||
                    m.kind == MsgKind.music)
                .length);
    Future<void> ask(
        String title, String msg, String action, VoidCallback run) async {
      final r = await showTgDialog<bool>(context,
          title: title,
          message: msg,
          actions: [
            DialogAction(l.actionCancel, false),
            DialogAction(action, true, danger: true)
          ]);
      if (r == true) run();
    }

    return [
      TgGroup(header: l.dataUsage, children: [
        TgSettingsCell(
            icon: Ic.chats,
            colors: _blue,
            title: l.dataChats,
            value: L10n.number('#,##0').format(st.chats.length)),
        TgSettingsCell(
            icon: Ic.send,
            colors: _green,
            title: l.dataMessages,
            value: L10n.number('#,##0').format(msgs)),
        TgSettingsCell(
            icon: Ic.image,
            colors: _orange,
            title: l.dataMedia,
            value:
                '${L10n.number('#,##0').format(media)} · ${fileSize(st.attachBytes)}',
            last: true),
      ]),
      TgGroup(header: l.dataClear, children: [
        TgSettingsCell(
            icon: Ic.search,
            colors: _gray,
            title: l.dataClearSearch,
            onTap: st.clearRecentSearch),
        TgSettingsCell(
            icon: Ic.file,
            colors: _orange,
            title: l.dataClearMedia,
            onTap: () => ask(l.dataClearMediaTitle, l.dataClearMediaMessage,
                l.actionClear, st.clearMedia)),
        TgSettingsCell(
            icon: Ic.trash,
            colors: _red,
            title: l.dataClearAll,
            last: true,
            danger: true,
            onTap: () => ask(l.dataClearAllTitle, l.dataClearAllMessage,
                l.actionClear, st.clearAll)),
      ]),
      TgGroup(header: l.dataBackup, children: [
        TgSettingsCell(
            icon: Ic.share,
            colors: _blue,
            title: l.humanExport,
            sub: l.dataBackupExportSub,
            onTap: () => _exportBackup(context)),
        TgSettingsCell(
            icon: Ic.file,
            colors: _green,
            title: l.humanImportFile,
            sub: l.dataBackupImportSub,
            last: true,
            onTap: () => _importBackup(context)),
      ]),
      TgGroup(children: [
        TgSettingsCell(
          icon: Ic.storage,
          colors: _gray,
          title: l.storageTitle,
          sub: l.storageSub,
          last: true,
          onTap: () => Navigator.of(context)
              .push(TgRoute(builder: (_) => const StoragePage())),
        ),
      ]),
      TgGroup(header: l.autoBackupTitle, children: [
        TgSettingsCell(
          icon: Ic.download,
          colors: _green,
          title: _autoBackupModeLabel(st, l),
          sub: _autoBackupLastLabel(st, l),
          last: true,
          onTap: () => _autoBackupPick(context),
        ),
      ]),
      TgGroup(header: l.remoteBackupTitle, children: [
        TgSettingsCell(
          icon: Ic.storage,
          colors: _blueDeep,
          title: l.remoteBackupTitle,
          sub: _remoteSummary(st, l),
          last: true,
          onTap: () => Navigator.of(context)
              .push(TgRoute(builder: (_) => const RemoteBackupPage())),
        ),
      ]),
    ];
  }

  /// One line for the remote row: which protocol, and whether auto upload is on.
  static String _remoteSummary(Store st, AppLocalizations l) {
    final cfg = st.remoteBackup;
    if (!cfg.isConfigured) return l.remoteBackupSub;
    final kind = cfg.kind == RemoteKind.s3
        ? l.remoteBackupKindS3
        : l.remoteBackupKindWebdav;
    return '$kind · ${cfg.enabled ? l.remoteBackupOn : l.remoteBackupOff}';
  }

  static String _clockMin(int m) =>
      '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

  static String _autoBackupModeLabel(Store st, AppLocalizations l) {
    final ab = st.autoBackup;
    return switch (ab.mode) {
      'interval' =>
        l.autoBackupModeInterval((ab.intervalMin / 60).round().clamp(1, 999)),
      'window' => l.autoBackupModeWindow(
          _clockMin(ab.windowStart), _clockMin(ab.windowEnd)),
      'off' => l.autoBackupOff,
      _ => l.autoBackupModeChange,
    };
  }

  static String _autoBackupLastLabel(Store st, AppLocalizations l) {
    final at = st.autoBackup.lastAt;
    if (at == 0) return l.autoBackupNever;
    final d = DateTime.fromMillisecondsSinceEpoch(at);
    String p(int v) => v.toString().padLeft(2, '0');
    return l.autoBackupLast(
        '${d.year}-${p(d.month)}-${p(d.day)} ${p(d.hour)}:${p(d.minute)}');
  }

  /// One dialog with every schedule preset; turning the feature off goes
  /// through its own warning first, per the "closing loses data" rule.
  Future<void> _autoBackupPick(BuildContext context) async {
    final st = context.store;
    final l = context.l;
    final r = await showTgDialog<String>(
      context,
      title: l.autoBackupTitle,
      message: l.autoBackupSub,
      actions: [
        DialogAction(l.autoBackupModeChange, 'change'),
        DialogAction(l.autoBackupModeInterval(1), 'interval:60'),
        DialogAction(l.autoBackupModeInterval(6), 'interval:360'),
        DialogAction(l.autoBackupModeInterval(12), 'interval:720'),
        DialogAction(l.autoBackupModeInterval(24), 'interval:1440'),
        DialogAction(
            l.autoBackupModeWindow('03:00', '05:00'), 'window:180:300'),
        DialogAction(l.autoBackupOff, 'off', danger: true),
        DialogAction(l.actionCancel, ''),
      ],
    );
    if (r == null || r.isEmpty || !context.mounted) return;
    if (r == 'off') {
      final ok = await showTgDialog<bool>(
        context,
        title: l.autoBackupOffTitle,
        message: l.autoBackupOffMessage,
        actions: [
          DialogAction(l.actionCancel, false),
          DialogAction(l.autoBackupOffAction, true, danger: true),
        ],
      );
      if (ok != true || !context.mounted) return;
      await st.setAutoBackup(mode: 'off');
      return;
    }
    final parts = r.split(':');
    if (parts[0] == 'interval') {
      await st.setAutoBackup(
          mode: 'interval', intervalMin: int.parse(parts[1]));
    } else if (parts[0] == 'window') {
      await st.setAutoBackup(
          mode: 'window',
          windowStart: int.parse(parts[1]),
          windowEnd: int.parse(parts[2]));
    } else {
      await st.setAutoBackup(mode: parts[0]);
    }
  }

  /// Hands the whole account to the system save dialog.
  ///
  /// Not the app's own exports directory: that is private storage, so a backup
  /// written there is a file the user cannot reach, cannot attach to a message
  /// and cannot put in a cloud drive. The save dialog puts it wherever they
  /// choose, which is the only place a backup is actually a backup.
  ///
  /// The clipboard is only the fallback for when that dialog cannot be used at
  /// all. It is not the primary route: a large history will not fit in a
  /// clipboard, and the string has to be in memory twice to get there.
  Future<void> _exportBackup(BuildContext context) async {
    final st = context.store;
    final l = context.l;
    var includeSecrets = false;
    if (st.aiOrNull?.hasAnyKey() == true) {
      final choice = await showTgDialog<bool>(
        context,
        title: l.humanExport,
        message: l.dataBackupExportKeysMessage,
        actions: [
          DialogAction(l.dataBackupExportWithoutKeys, false),
          DialogAction(l.dataBackupExportWithKeys, true),
          DialogAction(l.actionCancel, null),
        ],
      );
      if (choice == null || !context.mounted) return;
      includeSecrets = choice;
    }

    Uint8List bytes;
    try {
      bytes = await st.exportBackupArchive(includeSecrets: includeSecrets);
    } catch (_) {
      if (context.mounted) showBulletin(context, l.dataBackupSaveFailed);
      return;
    }

    try {
      final saved = await FilePicker.saveFile(
        fileName: 'paradise-${_stamp()}.zip',
        bytes: bytes,
        mimeType: 'application/zip',
        allowedExtensions: const ['zip'],
        dialogTitle: l.humanExport,
      );
      // null means the user backed out of the dialog, which is not a failure
      if (saved == null) return;
      if (context.mounted) showBulletin(context, l.dataBackupSaved);
    } catch (_) {
      if (context.mounted) showBulletin(context, l.dataBackupSaveFailed);
    }
  }

  /// A filename a human can sort by, instead of a millisecond count.
  static String _stamp() {
    String p(int v) => v.toString().padLeft(2, '0');
    final n = DateTime.now();
    return '${n.year}${p(n.month)}${p(n.day)}-${p(n.hour)}${p(n.minute)}';
  }

  Future<void> _importBackup(BuildContext context) async {
    final st = context.store;
    final l = context.l;
    final picked = await FilePicker.pickFiles(
        type: FileType.custom, allowedExtensions: const ['zip']);
    final path = picked.firstOrNull?.path;
    if (path == null || !context.mounted) return;

    // asked before anything is read, because merge and replace are not
    // recoverable once they have run
    final overwrite = await showTgDialog<bool>(
      context,
      title: l.humanImportTitle,
      message: l.humanImportFooter,
      actions: [
        DialogAction(l.actionCancel, null),
        DialogAction(l.humanMerge, false),
        DialogAction(l.humanOverwrite, true, danger: true),
      ],
    );
    if (overwrite == null || !context.mounted) return;

    try {
      final report = await st.importBackupArchive(
          await File(path).readAsBytes(),
          overwrite: overwrite);
      if (!context.mounted) return;
      showBulletin(
          context,
          !report.hasChanges
              ? l.dataBackupNothing
              : l.dataBackupRestored(report.chats, report.messages));
    } on FormatException catch (e) {
      // the message says which file or which version, which is the useful part
      if (context.mounted) showBulletin(context, e.message);
    } catch (_) {
      if (context.mounted) showBulletin(context, l.humanInvalidFile);
    }
  }

  // language picker, the same mark on every card but the globe reads as settings
  void _openLanguage(BuildContext context) {
    final st = context.store;
    showTgSheet<void>(context, (_) => _LanguageSheet(current: st.localeTag));
  }
}

/// Every entry names itself in its own language, so the list is readable
/// whichever one the reader already knows.
/// One line for the voice row: which engine is live, and whether the
/// endpoint it needs has been filled in.
String speechSummary(BuildContext context, AppLocalizations l) {
  final cfg = SpeechScope.of(context);
  if (cfg.engine == TtsEngine.off) return l.profileOff;
  if (cfg.engine == TtsEngine.system) return l.speechSummarySystem;
  if (!cfg.apiReady) return l.speechNotReady;
  return '${l.speechEngineApi} · ${cfg.model} · ${cfg.voice}';
}

String languageLabel(String? tag, AppLocalizations l) => switch (tag) {
      'en' => l.languageEnglish,
      'zh' => l.languageChineseSimplified,
      'zh_Hant' => l.languageChineseTraditional,
      _ => l.settingsLanguageSystem,
    };

const _languageTags = <String?>[null, 'en', 'zh', 'zh_Hant'];

class _LanguageSheet extends StatelessWidget {
  const _LanguageSheet({required this.current});
  final String? current;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    return TgSheet(
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
              child: Text(l.settingsLanguage,
                  style: TextStyle(
                      color: p.title,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none)),
            ),
            for (final tag in _languageTags)
              Tap(
                scale: .99,
                onTap: () {
                  context.store.setLocale(tag);
                  Navigator.of(context).pop();
                },
                child: Container(
                  margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                      color: current == tag ? p.accent.withAlpha(28) : p.bg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: current == tag
                              ? p.accent
                              : const Color(0x00000000),
                          width: .6)),
                  child: Row(children: [
                    Expanded(
                        child: Text(languageLabel(tag, l),
                            style: TextStyle(
                                color: p.title,
                                fontSize: 16,
                                decoration: TextDecoration.none))),
                    if (current == tag)
                      TgIcon(Ic.check, color: p.accent, size: 20, stroke: 2.2),
                  ]),
                ),
              ),
            const SizedBox(height: 8),
          ]),
    );
  }
}

// live preview of text size and corner radius on the chat wallpaper
class _Preview extends StatelessWidget {
  const _Preview();

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final now = DateTime.now().millisecondsSinceEpoch;
    final l = context.l;
    final st = context.store;
    final a = Msg(
        id: 'pa',
        out: false,
        text: l.previewSampleIncoming,
        time: now,
        read: true);
    final b = Msg(
        id: 'pb',
        out: true,
        text: l.previewSampleOutgoing,
        time: now,
        read: true);
    // bubbles sit inside one unconstrained column that gets scaled down as a whole,
    // so the outgoing one still lands hard against the right edge of the frame
    return SizedBox(
      height: 172,
      child: LayoutBuilder(builder: (context, box) {
        return Stack(fit: StackFit.expand, children: [
          // the preview has to show the wallpaper too, otherwise setting one
          // means picking blind and only seeing the result after backing out
          ChatWallpaper(
              path: st.wallpaperPath,
              blur: st.wallpaperBlur,
              colors: p.wall,
              accent: p.accent,
              phase: 0),
          ClipRect(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: box.maxWidth - 8,
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Align(
                            alignment: Alignment.centerLeft,
                            child: BubbleView(
                                msg: a,
                                tail: true,
                                topNear: false,
                                maxWidth: box.maxWidth - 8)),
                        const SizedBox(height: 6),
                        Align(
                            alignment: Alignment.centerRight,
                            child: BubbleView(
                                msg: b,
                                tail: true,
                                topNear: false,
                                maxWidth: box.maxWidth - 8)),
                      ]),
                ),
              ),
            ),
          ),
        ]);
      }),
    );
  }
}

/// One line under the workspace settings row: how many there are and whether
/// the tools are on, so the row says something before it is opened.
String wsSettingsSummary(Store st) {
  final ws = st.workspace;
  final n = ws.all.length;
  return '${wsTitles(n)} · ${ws.toolsEnabled ? L10n.current.wsToolsOn : L10n.current.wsToolsOff}';
}

/// One line under the skills row: how many are installed, or the empty hint.
String skillSettingsSummary(Store st, AppLocalizations l) {
  final n = st.skills.skills.length;
  final state = st.skillsEnabled ? l.profileOn : l.profileOff;
  return '$state · ${n == 0 ? l.skillSubEmpty : l.skillSubCount(n)}';
}

String wsTitles(int n) => L10n.number('#,##0').format(n);

String humanSettingsSummary(Store st, AppLocalizations l) {
  final h = st.human;
  if (h == null) return l.profileOff;
  final engine = h.settings.enabled ? l.profileOn : l.profileOff;
  final tools =
      h.settings.toolsEnabled ? l.humanToolsOnShort : l.humanToolsOffShort;
  return '$engine · $tools';
}
