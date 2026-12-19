import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart' as ip;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/anim.dart';
import '../core/overlays.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../data/ai/schema.dart';
import '../data/models.dart';
import '../data/picked_files.dart';
import '../data/persona/tavern_card.dart';
import '../data/store.dart';
import '../data/world_book/world_book.dart';
import '../l10n/x.dart';
import 'ai_model_picker.dart';
import 'ai_widgets.dart';
import 'skills_page.dart' show pickRoleSkills, openSkillsSettings;
import 'world_book_page.dart';
import 'recall_settings_page.dart' show MemoryAccessCell;
import 'tg_cells.dart';

/// Emoji, the one line pitch the user sees and the system prompt that goes to
/// the model. Only the first two are translated, the prompt stays english so
/// the model reads the same instructions in every language.
const _presets = <(String, String, String, String)>[
  (
    'Assistant',
    '✨',
    'presetAssistantBio',
    'You are a helpful, concise assistant.'
  ),
  (
    'Coder',
    '💻',
    'presetCoderBio',
    'You are a senior software engineer. Answer with short explanations and runnable code in fenced blocks.'
  ),
  (
    'Translator',
    '🌐',
    'presetTranslatorBio',
    'You translate between English and Chinese. Detect the language and reply only with the translation.'
  ),
  (
    'Writer',
    '✍️',
    'presetWriterBio',
    'You are a sharp editor and writer. Improve clarity and rhythm and keep the voice of the author.'
  ),
  (
    'Tutor',
    '🎓',
    'presetTutorBio',
    'You are a patient tutor. Explain step by step with simple examples and check understanding.'
  ),
];

/// The preset one liner, resolved from the key the tuple carries.
String _presetBio(AppLocalizations l, int i) => switch (_presets[i].$3) {
      'presetAssistantBio' => l.presetAssistantBio,
      'presetCoderBio' => l.presetCoderBio,
      'presetTranslatorBio' => l.presetTranslatorBio,
      'presetWriterBio' => l.presetWriterBio,
      _ => l.presetTutorBio,
    };

// full page persona card with a live profile style preview
Future<Chat?> openPersonaCard(BuildContext context,
    {Chat? chat, bool importCard = false}) {
  return Navigator.of(context).push<Chat>(TgRoute(
      builder: (_) => PersonaCardPage(chat: chat, importCard: importCard)));
}

class PersonaCardPage extends StatefulWidget {
  const PersonaCardPage({super.key, this.chat, this.importCard = false});
  final Chat? chat;
  final bool importCard;

  @override
  State<PersonaCardPage> createState() => _PersonaCardPageState();
}

class _PersonaCardPageState extends State<PersonaCardPage> {
  late final TextEditingController _name =
      TextEditingController(text: widget.chat?.persona.name ?? '');
  late final TextEditingController _bio =
      TextEditingController(text: widget.chat?.persona.bio ?? '');
  late final TextEditingController _prompt =
      TextEditingController(text: widget.chat?.persona.prompt ?? '');
  late final TextEditingController _greet =
      TextEditingController(text: widget.chat?.persona.greeting ?? '');
  late final TextEditingController _examples =
      TextEditingController(text: widget.chat?.persona.examples ?? '');
  List<WorldEntry> _importedEntries = [];
  late int _color = widget.chat?.persona.color ?? 5;
  late String _emoji = widget.chat?.persona.emoji ?? '';

  /// local photo, empty falls back to the emoji or the initial
  late String _avatar = widget.chat?.persona.avatarPath ?? '';

  /// A save waits for the picked photo to be copied out of the cache, so a
  /// second tap while that runs must not create a second chat or a second file.
  bool _saving = false;
  // model override, an empty provider means this persona follows the chain
  late String _modelProvider = widget.chat?.persona.modelProvider ?? '';
  late String _modelId = widget.chat?.persona.modelId ?? '';
  late bool _modelFallback = widget.chat?.persona.modelFallback ?? true;
  late ReasoningEffort? _modelReasoning = widget.chat?.persona.modelReasoning;
  // per persona answer to the unified process model, null follows global
  late bool? _processDetails = widget.chat?.persona.processDetails;
  late bool? _thinking = widget.chat?.persona.thinking;
  late bool? _showToolCalls = widget.chat?.persona.showToolCalls;
  // Per-character organic proactive check-in frequency (defaults to off).
  late ProactiveFreq _proactiveFreq =
      widget.chat?.persona.proactiveFreq ?? ProactiveFreq.off;
  // skills this role may use, null follows the global set
  late List<String>? _skillIds = widget.chat?.persona.skillIds == null
      ? null
      : [...widget.chat!.persona.skillIds!];
  // world books this role plays with, an explicit list (empty means no world)
  late List<String> _worldBookIds = [...?widget.chat?.persona.worldBookIds];
  late String _ttsVoice = widget.chat?.persona.ttsVoice ?? '';
  late AutoSpeakOverride _ttsAutoSpeak =
      widget.chat?.persona.ttsAutoSpeak ?? AutoSpeakOverride.inherit;
  late MemoryAccess _memoryAccess = widget.chat?.persona.memoryAccess ??
      Store.read(context).recallSettings.defaultAccess;
  int _preset = -1;
  bool _advancedExpanded = false;
  bool? _lastDirty;

  bool get _editing => widget.chat != null;

  /// both halves have to be there, a provider with no model is treated as unset
  bool get _override =>
      _modelProvider.trim().isNotEmpty && _modelId.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    // PopScope.canPop is refreshed when the dirty state changes.
    for (final c in [_name, _bio, _prompt, _greet, _examples]) {
      c.addListener(_onFieldChange);
    }
    _lastDirty = _dirty;
    if (widget.importCard) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _importCard();
      });
    }
  }

  void _onFieldChange() {
    final dirty = _dirty;
    if (dirty == _lastDirty) return;
    _lastDirty = dirty;
    setState(() {});
  }

  @override
  void dispose() {
    for (final c in [_name, _bio, _prompt, _greet, _examples]) {
      c.removeListener(_onFieldChange);
    }
    _name.dispose();
    _bio.dispose();
    _prompt.dispose();
    _greet.dispose();
    _examples.dispose();
    super.dispose();
  }

  void _pickPreset(int i) {
    final e = _presets[i];
    setState(() {
      _preset = i;
      _emoji = e.$2;
      if (_name.text.trim().isEmpty) _name.text = e.$1;
      _bio.text = _presetBio(context.l, i);
      _prompt.text = e.$4;
    });
  }

  Future<void> _pickModel() async {
    final cfg = AiScope.read(context);
    final l = context.l;
    final picked = await showAiModelPicker(
      context,
      cfg: cfg,
      title: l.personaModelForThis,
      allowFollowChain: true,
      followTitle: l.personaModelGlobal,
      followSubtitle: l.personaModelGlobalSub,
    );
    if (picked == null) return;
    setState(() {
      _modelProvider = picked.providerId;
      _modelId = picked.modelId;
    });
  }

  Future<void> _pickPhoto() async {
    try {
      final x = await ip.ImagePicker()
          .pickImage(source: ip.ImageSource.gallery, imageQuality: 92);
      if (x != null && mounted) setState(() => _avatar = x.path);
    } catch (_) {
      if (mounted) showBulletin(context, context.l.galleryUnavailable);
    }
  }

  void _save() {
    if (_saving) return;
    final name = _name.text.trim();
    if (name.isEmpty) return;
    // The preview can point at the picker's cache file; the card may not be
    // saved until a durable copy exists. Everything else stays synchronous.
    _saving = true;
    unawaited(_saveAfterPersist(name));
  }

  Future<void> _saveAfterPersist(String name) async {
    try {
      final source = _avatar;
      final existing = widget.chat?.persona.avatarPath ?? '';
      final stored = source == existing ? source : await persistAvatar(source);
      if (!mounted || _avatar != source) {
        if (stored != null && stored != source) await discardAvatarCopy(stored);
        return;
      }
      if (stored == null) {
        showBulletin(context, context.l.galleryUnavailable);
        return;
      }
      _avatar = stored;
      if (_importedEntries.isNotEmpty) {
        final books = Store.read(context).worldBooks;
        final book = await books.create(
          name: '$name World',
          entries: [
            for (final entry in _importedEntries)
              entry.copy(id: books.newEntryId())
          ],
        );
        _worldBookIds = [..._worldBookIds, book.id];
        _importedEntries = [];
      }
      _commit(name);
    } catch (_) {
      if (mounted) showBulletin(context, context.l.galleryUnavailable);
    } finally {
      _saving = false;
    }
  }

  void _commit(String name) {
    final prompt = _prompt.text.trim().isEmpty
        ? 'You are a helpful assistant.'
        : _prompt.text.trim();
    final st = Store.read(context);
    // an override that was never completed is stored as no override at all
    final mp = _override ? _modelProvider.trim() : '';
    final mi = _override ? _modelId.trim() : '';
    final mr = _override ? _modelReasoning : null;
    if (_editing) {
      st.editPersona(widget.chat!, name, prompt,
          bio: _bio.text.trim(),
          greeting: _greet.text.trim(),
          examples: _examples.text.trim(),
          emoji: _emoji,
          avatarPath: _avatar,
          color: _color,
          modelProvider: mp,
          modelId: mi,
          modelFallback: _modelFallback,
          modelReasoning: mr,
          processDetails: _processDetails,
          thinking: _thinking,
          showToolCalls: _showToolCalls,
          proactiveFreq: _proactiveFreq,
          skillIds: _skillIds == null ? null : [..._skillIds!],
          worldBookIds: [..._worldBookIds],
          clearSkillIds: _skillIds == null,
          ttsVoice: _ttsVoice,
          ttsAutoSpeak: _ttsAutoSpeak,
          memoryAccess: _memoryAccess);
      Navigator.of(context).pop(widget.chat);
    } else {
      Navigator.of(context).pop(st.createChat(name, prompt,
          bio: _bio.text.trim(),
          greeting: _greet.text.trim(),
          examples: _examples.text.trim(),
          emoji: _emoji,
          avatarPath: _avatar,
          color: _color,
          modelProvider: mp,
          modelId: mi,
          modelFallback: _modelFallback,
          modelReasoning: mr,
          processDetails: _processDetails,
          thinking: _thinking,
          showToolCalls: _showToolCalls,
          proactiveFreq: _proactiveFreq,
          skillIds: _skillIds == null ? null : [..._skillIds!],
          worldBookIds: [..._worldBookIds],
          ttsVoice: _ttsVoice,
          ttsAutoSpeak: _ttsAutoSpeak,
          memoryAccess: _memoryAccess));
    }
  }

  /// 'Follow global' / 'On' / 'Off' as the row on the right
  String _tri(bool? v) {
    final l = context.l;
    return v == null
        ? l.personaReplyFollowGlobal
        : (v ? l.profileOn : l.profileOff);
  }

  Future<void> _pickOverride(
      String title, bool? current, void Function(bool?) set) async {
    final l = context.l;
    final picked = await showAiSelectOptional<bool>(
      context,
      title: title,
      value: current,
      options: [
        (
          value: null,
          label: l.personaReplyFollowGlobal,
          sub: l.personaReplyUseGlobal
        ),
        (value: true, label: l.profileOn, sub: l.personaReplyAlwaysOn),
        (value: false, label: l.profileOff, sub: l.personaReplyAlwaysOff),
      ],
    );
    if (picked == null || picked.value == current) return;
    setState(() => set(picked.value));
  }

  // anything typed counts as a change worth confirming before leaving
  bool get _dirty {
    final c = widget.chat?.persona;
    if (c == null)
      return _name.text.trim().isNotEmpty ||
          _bio.text.trim().isNotEmpty ||
          _prompt.text.trim().isNotEmpty ||
          _greet.text.trim().isNotEmpty ||
          _examples.text.trim().isNotEmpty ||
          _skillIds != null ||
          _memoryAccess != Store.read(context).recallSettings.defaultAccess;
    return _name.text != c.name ||
        _bio.text != c.bio ||
        _prompt.text != c.prompt ||
        _greet.text != c.greeting ||
        _examples.text != c.examples ||
        _emoji != c.emoji ||
        _avatar != c.avatarPath ||
        _color != c.color ||
        _modelProvider != c.modelProvider ||
        _modelId != c.modelId ||
        _modelFallback != c.modelFallback ||
        _modelReasoning != c.modelReasoning ||
        _processDetails != c.processDetails ||
        _thinking != c.thinking ||
        _showToolCalls != c.showToolCalls ||
        _proactiveFreq != c.proactiveFreq ||
        !_sameSkills(_skillIds, c.skillIds) ||
        !_sameBooks(_worldBookIds, c.worldBookIds) ||
        _ttsVoice != c.ttsVoice ||
        _ttsAutoSpeak != c.ttsAutoSpeak ||
        _memoryAccess != c.memoryAccess;
  }

  static bool _sameBooks(List<String> a, List<String>? b) {
    if (b == null) return a.isEmpty;
    if (a.length != b.length) return false;
    final set = b.toSet();
    return a.every(set.contains);
  }

  static bool _sameSkills(List<String>? a, List<String>? b) {
    if (a == null || b == null) return a == null && b == null;
    if (a.length != b.length) return false;
    final set = b.toSet();
    return a.every(set.contains);
  }

  /// Whether leaving is safe: true pops, false stays. The close button, the
  /// system back and the right-swipe gesture all funnel through here so no
  /// exit path skips the discard confirmation.
  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    final l = context.l;
    final r = await showTgDialog<bool>(context,
        title: l.accountDiscardTitle,
        message: _editing ? l.personaDiscardExisting : l.personaDiscardNew,
        actions: [
          DialogAction(l.actionCancel, false),
          DialogAction(l.actionDiscard, true, danger: true),
        ]);
    return r == true;
  }

  Future<void> _back() async {
    if (await _confirmLeave() && mounted) Navigator.of(context).pop();
  }

  double _offset = 0;

  Widget _cardIoSection() {
    final l = context.l;
    return TgSection(children: [
      TgTextCell(icon: Ic.ai, title: l.tavernImport, onTap: _importCard),
      if (_editing)
        TgTextCell(
            icon: Ic.share,
            title: l.tavernExport,
            divider: false,
            onTap: _exportCard),
    ]);
  }

  Future<void> _importCard() async {
    final l = context.l;
    try {
      final picked = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['png', 'json', 'charx']);
      if (picked.isEmpty || !mounted) return;
      final file = picked.single;
      final bytes =
          file.path == null ? null : await File(file.path!).readAsBytes();
      if (bytes == null) {
        throw const FormatException('Could not read card file');
      }
      if (!mounted) return;
      final card = TavernCardCodec.decodeBytes(bytes,
          name: p.basenameWithoutExtension(file.name));
      final accepted = await showTgDialog<bool>(
        context,
        title: card.name,
        message:
            '${card.prompt.length > 220 ? '${card.prompt.substring(0, 220)}…' : card.prompt}\n\n${l.tavernImportPreviewEntries(card.worldEntries.length)}',
        actions: [
          DialogAction(l.actionCancel, false),
          DialogAction(l.actionOk, true)
        ],
      );
      if (accepted != true || !mounted) return;
      var greeting = card.greeting;
      if (card.alternateGreetings.isNotEmpty) {
        final selected = await showTgDialog<int>(
          context,
          title: l.personaGreetingHeader,
          message: card.greeting,
          actions: [
            DialogAction(_greetingOption(card.greeting, 0), 0),
            for (var index = 0; index < card.alternateGreetings.length; index++)
              DialogAction(
                _greetingOption(card.alternateGreetings[index], index + 1),
                index + 1,
              ),
          ],
        );
        if (selected == null || !mounted) return;
        greeting = selected == 0
            ? card.greeting
            : card.alternateGreetings[selected - 1];
      }
      String avatar = card.image == null ? '' : _avatar;
      if (card.image != null) {
        final temporary = await getTemporaryDirectory();
        final source = File(p.join(temporary.path,
            'tavern_${DateTime.now().microsecondsSinceEpoch}.png'));
        final decoded = img.decodeImage(Uint8List.fromList(card.image!));
        if (decoded == null) {
          throw const FormatException('Invalid card image');
        }
        await source.writeAsBytes(img.encodePng(decoded), flush: true);
        final saved = await persistAvatar(source.path);
        await source.delete();
        if (saved == null) {
          throw const FormatException('Could not save avatar');
        }
        avatar = saved;
      }
      _name.text = card.name;
      _prompt.text = card.prompt;
      _greet.text = greeting;
      _examples.text = card.examples;
      _bio.text = card.bio;
      setState(() {
        _avatar = avatar;
        _importedEntries = card.worldEntries;
        final extension = card.paradise;
        if (extension['emoji'] is String) _emoji = extension['emoji'] as String;
        if (extension['color'] is num) {
          _color = (extension['color'] as num)
              .toInt()
              .clamp(0, avatarColorCount - 1);
        }
        if (extension.containsKey('proactiveFreq')) {
          _proactiveFreq = proactiveFreqOf(extension['proactiveFreq']);
        }
        if (extension.containsKey('memoryAccess')) {
          _memoryAccess = MemoryAccess.values.firstWhere(
            (value) => value.name == extension['memoryAccess'],
            orElse: () => _memoryAccess,
          );
        }
      });
    } catch (_) {
      if (mounted) showBulletin(context, l.tavernImportFailed);
    }
  }

  String _greetingOption(String greeting, int index) {
    final preview = greeting.replaceAll(RegExp(r'\s+'), ' ').trim();
    final label =
        preview.length > 48 ? '${preview.substring(0, 48)}…' : preview;
    return '${index + 1}. $label';
  }

  Future<void> _exportCard() async {
    final l = context.l;
    try {
      final store = Store.read(context);
      final persona = Persona(
          name: _name.text.trim(),
          prompt: _prompt.text.trim(),
          color: _color,
          bio: _bio.text.trim(),
          greeting: _greet.text,
          examples: _examples.text,
          avatarPath: _avatar,
          emoji: _emoji);
      final data = TavernCardCodec.encodeJson(
          persona, store.worldBooks.resolve(_worldBookIds));
      var png = false;
      if (_avatar.isNotEmpty) {
        final choice = await showTgDialog<bool>(
          context,
          title: l.tavernExport,
          actions: [
            DialogAction(l.tavernExportPng, true),
            DialogAction(l.tavernExportJson, false),
            DialogAction(l.actionCancel, null),
          ],
        );
        if (choice == null || !mounted) return;
        png = choice;
      }
      final Uint8List bytes;
      if (png) {
        final decoded = img.decodeImage(await File(_avatar).readAsBytes());
        if (decoded == null) {
          throw const FormatException('Could not decode avatar');
        }
        bytes = Uint8List.fromList(
            TavernCardCodec.encodePng(img.encodePng(decoded), data));
      } else {
        bytes = Uint8List.fromList(
            utf8.encode(const JsonEncoder.withIndent('  ').convert(data)));
      }
      await FilePicker.saveFile(
          fileName: '${persona.name}.${png ? 'png' : 'json'}',
          bytes: bytes,
          allowedExtensions: [png ? 'png' : 'json']);
    } catch (_) {
      if (mounted) showBulletin(context, l.dataBackupSaveFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    final mq = MediaQuery.of(context);
    final top = mq.padding.top;
    // the bar fades from transparent over the cover to the solid action bar
    final heroH = 268 + top;
    final solid = ((_offset - (heroH - top - 56 - 40)) / 40).clamp(0.0, 1.0);
    // Every exit asks before discarding: system back goes through PopScope,
    // the finger swipe through SwipeBack.confirm, the close button through
    // _back, and all three end up in _confirmLeave.
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || !mounted) return;
        // confirmed: a direct pop, so the guard does not see its own attempt
        if (await _confirmLeave() && context.mounted)
          Navigator.of(context).pop();
      },
      child: SwipeBack(
        confirm: _confirmLeave,
        child: ColoredBox(
          color: p.gray,
          child: Stack(children: [
            Positioned.fill(
              child: NotificationListener<ScrollNotification>(
                onNotification: (n) {
                  if (n.metrics.axis == Axis.vertical &&
                      n.metrics.pixels != _offset)
                    setState(() => _offset = n.metrics.pixels);
                  return false;
                },
                child: ListView(
                  padding: EdgeInsets.only(
                      bottom: mq.padding.bottom + mq.viewInsets.bottom + 96),
                  physics: const ClampingScrollPhysics(),
                  children: [
                    _preview(p, top, heroH),
                    const SizedBox(height: 12),
                    _templates(p),
                    _cardIoSection(),
                    TgSection(header: l.personaNameHeader, children: [
                      TgEditCell(controller: _name, hint: l.personaNameHint)
                    ]),
                    TgSection(
                      header: l.personaAboutHeader,
                      footer: l.personaAboutFooter,
                      children: [
                        TgEditCell(
                            controller: _bio, hint: l.accountBioHint, lines: 3)
                      ],
                    ),
                    _appearance(p),
                    TgSection(
                      header: l.personaInstructionsHeader,
                      footer: l.personaInstructionsFooter,
                      children: [
                        TgEditCell(
                            controller: _prompt,
                            hint: l.personaInstructionsHint,
                            lines: 8)
                      ],
                    ),
                    TgSection(
                      header: l.personaGreetingHeader,
                      footer: l.personaGreetingFooter,
                      children: [
                        TgEditCell(
                            controller: _greet,
                            hint: l.personaGreetingHint,
                            lines: 4)
                      ],
                    ),
                    TgSection(
                      header: l.personaExamplesHeader,
                      children: [
                        TgEditCell(
                            controller: _examples,
                            hint: l.personaExamplesHint,
                            lines: 5)
                      ],
                    ),
                    TgSection(
                      children: [
                        TgCheckCell(
                          icon: Ic.gear,
                          title: l.personaAdvancedHeader,
                          divider: false,
                          value: _advancedExpanded,
                          onChanged: (value) =>
                              setState(() => _advancedExpanded = value),
                        ),
                      ],
                    ),
                    TgExpandable(
                      expanded: _advancedExpanded,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _modelSection(p),
                          _replySection(),
                          _proactiveSection(),
                          _voiceSection(),
                          _skillsSection(),
                          _worldBookSection(),
                          _memoryAccessSection(),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // ActionBar over the cover, white icons that turn into the regular bar
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: Container(
                height: top + 56,
                padding: EdgeInsets.only(top: top),
                decoration: BoxDecoration(
                  color: Color.lerp(const Color(0x00000000), p.bar, solid),
                  boxShadow: [
                    if (solid >= 1)
                      BoxShadow(
                          color: p.dark
                              ? const Color(0x40000000)
                              : const Color(0x1A000000),
                          blurRadius: 3,
                          offset: const Offset(0, 1))
                  ],
                ),
                child: Row(children: [
                  Tap(
                      scale: .88,
                      onTap: _back,
                      child: SizedBox(
                          width: 56,
                          height: 56,
                          child: Center(
                              child: TgIcon(Ic.back,
                                  color: Color.lerp(
                                      const Color(0xFFFFFFFF), p.icon, solid)!,
                                  size: 24)))),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Opacity(
                      opacity: solid,
                      child: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _name,
                        builder: (_, v, __) => Text(
                            v.text.trim().isEmpty
                                ? (_editing
                                    ? l.headerMenuEditPersona
                                    : l.chatsNewPersona)
                                : v.text.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: p.title,
                                fontSize: 20,
                                fontWeight: FontWeight.w600,
                                decoration: TextDecoration.none)),
                      ),
                    ),
                  ),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _name,
                    builder: (_, v, __) => TgDoneAction(
                        visible: v.text.trim().isNotEmpty,
                        onTap: _save,
                        color: Color.lerp(
                            const Color(0xFFFFFFFF), p.icon, solid)!),
                  ),
                ]),
              ),
            ),
            // the large bottom button newer Telegram flows end with
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: EdgeInsets.fromLTRB(
                    16, 12, 16, mq.padding.bottom + mq.viewInsets.bottom + 12),
                decoration: BoxDecoration(
                    gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [p.gray.withAlpha(0), p.gray, p.gray],
                        stops: const [0, .35, 1])),
                child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _name,
                    builder: (_, v, __) => TgButton(
                        label: _editing ? l.personaSave : l.personaCreate,
                        enabled: v.text.trim().isNotEmpty,
                        onTap: _save)),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  // presets as the rounded chips Telegram uses for folder and topic suggestions
  Widget _templates(Pal p) {
    final l = context.l;
    return TgSection(
      header: l.personaTemplatesHeader,
      children: [
        SizedBox(
          height: 52,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
            itemCount: _presets.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final on = _preset == i;
              return Tap(
                scale: .95,
                onTap: () => _pickPreset(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: TgCurves.easeOut,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: on ? p.accent.withAlpha(30) : p.gray,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                        color: on ? p.accent : const Color(0x00000000),
                        width: 1.2),
                  ),
                  child: Text('${_presets[i].$2}  ${_presets[i].$1}',
                      style: TextStyle(
                          color: on ? p.accent : p.title,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          decoration: TextDecoration.none)),
                ),
              );
            },
          ),
        ),
      ],
      footer: _preset < 0 ? null : _presetBio(l, _preset),
    );
  }

  // Profile color picker, the two tone circles with a check on the active one,
  // followed by the emoji that is drawn on the cover pattern
  Widget _appearance(Pal p) {
    final hasPhoto = _avatar.isNotEmpty;
    final l = context.l;
    return TgSection(
      header: l.personaAppearanceHeader,
      footer: hasPhoto
          ? l.personaAppearanceFooterPhoto
          : l.personaAppearanceFooterColor,
      children: [
        // the photo row, tap to pick and long press to drop it again
        SizedBox(
          height: 84,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(21, 12, 21, 12),
            child: Row(children: [
              Tap(
                scale: .9,
                onTap: _pickPhoto,
                onLongPress:
                    hasPhoto ? () => setState(() => _avatar = '') : null,
                child: Container(
                  width: 60,
                  height: 60,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: p.avatar(_color)),
                  ),
                  child: _avatar.isEmpty
                      ? Center(
                          child: Text(
                              _name.text.trim().isEmpty
                                  ? '?'
                                  : _name.text
                                      .trim()
                                      .characters
                                      .first
                                      .toUpperCase(),
                              style: const TextStyle(
                                  color: Color(0xFFFFFFFF),
                                  fontSize: 25,
                                  fontWeight: FontWeight.w500,
                                  decoration: TextDecoration.none)))
                      : Image.file(File(_avatar),
                          fit: BoxFit.cover,
                          cacheWidth: 240,
                          errorBuilder: (_, __, ___) => const Center(
                              child: TgIcon(Ic.camera,
                                  color: Color(0xFFFFFFFF),
                                  size: 22,
                                  stroke: 1.8))),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          hasPhoto
                              ? l.personaPhotoTitle
                              : l.personaPhotoTitleEmpty,
                          style: TextStyle(
                              color: p.title,
                              fontSize: 16,
                              decoration: TextDecoration.none)),
                      const SizedBox(height: 2),
                      Text(
                          hasPhoto
                              ? l.personaPhotoSubFull
                              : l.personaPhotoSubEmpty,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: p.subtitle,
                              fontSize: 13.5,
                              decoration: TextDecoration.none,
                              fontWeight: FontWeight.w400)),
                    ]),
              ),
              // a plain text button, TgTextCell is a full width row and cannot
              // sit inside another Row, its stack asks for unbounded width
              Tap(
                scale: .95,
                onTap:
                    hasPhoto ? () => setState(() => _avatar = '') : _pickPhoto,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                  child: Text(hasPhoto ? l.actionRemove : l.personaChoose,
                      style: TextStyle(
                          color: hasPhoto ? p.danger : p.accent,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          decoration: TextDecoration.none)),
                ),
              ),
            ]),
          ),
        ),
        if (!hasPhoto) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: LayoutBuilder(builder: (_, box) {
              final n = avatarColorCount;
              final d = ((box.maxWidth - (n - 1) * 8) / n).clamp(28.0, 44.0);
              return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (var i = 0; i < n; i++)
                      Tap(
                        scale: .88,
                        onTap: () => setState(() => _color = i),
                        child: Container(
                          width: d,
                          height: d,
                          decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: p.avatar(i))),
                          child: AnimatedScale(
                            duration: const Duration(milliseconds: 220),
                            curve: TgCurves.easeOutBack,
                            scale: _color == i ? 1 : .2,
                            child: AnimatedOpacity(
                              duration: const Duration(milliseconds: 160),
                              opacity: _color == i ? 1 : 0,
                              child: Container(
                                margin: const EdgeInsets.all(3),
                                decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border:
                                        Border.all(color: p.bg, width: 2.5)),
                                child: const Center(
                                    child: TgIcon(Ic.check,
                                        color: Color(0xFFFFFFFF),
                                        size: 18,
                                        stroke: 2.6)),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ]);
            }),
          ),
        ],
      ],
    );
  }

  // The unified process model as a per persona decision. Three states
  // instead of two because a persona that says nothing has to be able to follow
  // the global switch it was born before it was ever edited.
  Widget _replySection() {
    final l = context.l;
    return TgSection(
      header: l.personaProcessHeader,
      footer: l.personaReplyFooter,
      children: [
        TgTextCell(
          icon: Ic.list,
          title: l.personaProcessTitle,
          subtitle: _processDetails == null ? l.personaProcessFollowing : null,
          value: _tri(_processDetails),
          divider: _processDetails != false,
          onTap: () => _pickOverride(l.personaProcessTitle, _processDetails,
              (v) => _processDetails = v),
        ),
        TgExpandable.list(
          expanded: _processDetails != false,
          children: [
            TgTextCell(
              icon: Ic.ai,
              title: l.personaProcessThinking,
              subtitle:
                  _thinking == null ? l.personaReplyFollowingGlobal : null,
              value: _tri(_thinking),
              onTap: () => _pickOverride(
                  l.personaProcessThinking, _thinking, (v) => _thinking = v),
            ),
            TgTextCell(
              icon: Ic.gear,
              title: l.personaProcessTools,
              subtitle:
                  _showToolCalls == null ? l.personaReplyFollowingGlobal : null,
              value: _tri(_showToolCalls),
              divider: false,
              onTap: () => _pickOverride(l.personaProcessTools, _showToolCalls,
                  (v) => _showToolCalls = v),
            ),
          ],
        ),
      ],
    );
  }

  // Per-role organic check-in frequency: off (default), occasional, or frequent.
  Widget _proactiveSection() {
    final l = context.l;
    String labelOf(ProactiveFreq f) => switch (f) {
          ProactiveFreq.off => l.personaProactiveOff,
          ProactiveFreq.occasional => l.personaProactiveOccasional,
          ProactiveFreq.frequent => l.personaProactiveFrequent,
        };
    return TgSection(
      header: l.personaClingyHeader,
      footer: l.personaClingyFooter,
      children: [
        TgTextCell(
          icon: Ic.bell,
          title: l.personaProactiveFreqTitle,
          value: labelOf(_proactiveFreq),
          divider: false,
          onTap: () async {
            final v = await showAiSelect<ProactiveFreq>(
              context,
              title: l.personaProactiveFreqTitle,
              value: _proactiveFreq,
              options: [
                (
                  value: ProactiveFreq.off,
                  label: l.personaProactiveOff,
                  sub: l.personaProactiveOffSub,
                ),
                (
                  value: ProactiveFreq.occasional,
                  label: l.personaProactiveOccasional,
                  sub: l.personaProactiveOccasionalSub,
                ),
                (
                  value: ProactiveFreq.frequent,
                  label: l.personaProactiveFrequent,
                  sub: l.personaProactiveFrequentSub,
                ),
              ],
            );
            if (v != null) setState(() => _proactiveFreq = v);
          },
        ),
      ],
    );
  }

  // Skills this role may use. Null follows the global set (every enabled
  // skill), an explicit list names exactly the ones in its prompt.
  Widget _skillsSection() {
    final l = context.l;
    final st = Store.read(context);
    final installed = st.skills.skills;
    final label = _skillIds == null
        ? l.personaSkillsFollowGlobal
        : l.personaSkillsCount(_skillIds!.length);
    return TgSection(
      header: l.personaSkillsHeader,
      footer: l.personaSkillsFooter,
      children: [
        TgTextCell(
          icon: Ic.fileCode,
          title: label,
          subtitle: installed.isEmpty ? l.skillSubEmpty : null,
          value: installed.isEmpty ? null : l.actionEdit,
          divider: false,
          onTap: () => _pickSkills(),
        ),
      ],
    );
  }

  // The world books this role plays in. One row naming what is bound plus the
  // multi-select, the same shape as the skills row: books are global and a
  // role picks the ones it lives by, so one book can serve a whole cast.
  Widget _worldBookSection() {
    final l = context.l;
    final st = Store.read(context);
    final bound = st.worldBooks.resolve(_worldBookIds);
    return TgSection(
      header: l.worldBookBind,
      footer: l.worldBookBindSub,
      children: [
        TgTextCell(
          icon: Ic.book,
          title: _worldBookIds.isEmpty
              ? l.worldBookBindNone
              : l.worldBookBindCount(_worldBookIds.length),
          subtitle: bound.isEmpty ? null : bound.map((b) => b.name).join(' · '),
          value: l.actionEdit,
          divider: false,
          onTap: () => _pickWorldBooks(),
        ),
      ],
    );
  }

  Widget _memoryAccessSection() {
    final l = context.l;
    return TgSection(
      header: l.personaMemoryAccess,
      children: [
        MemoryAccessCell(
          title: l.personaMemoryAccess,
          value: _memoryAccess,
          onChanged: (value) => setState(() => _memoryAccess = value),
        ),
      ],
    );
  }

  Future<void> _pickWorldBooks() async {
    final picked = await pickWorldBooks(context, _worldBookIds);
    if (picked == null || !mounted) return;
    setState(() => _worldBookIds = picked);
  }

  Widget _voiceSection() {
    final l = context.l;
    return TgSection(
      header: l.speechTitle,
      footer: l.speechPersonaFooter,
      children: [
        TgTextCell(
          icon: Ic.unmute,
          title: l.speechVoice,
          subtitle: _ttsVoice.isEmpty ? l.personaReplyFollowGlobal : _ttsVoice,
          value: l.personaModelChange,
          onTap: _pickVoice,
        ),
        TgTextCell(
          icon: Ic.music,
          title: l.speechAutoSpeak,
          value: switch (_ttsAutoSpeak) {
            AutoSpeakOverride.inherit => l.personaReplyFollowGlobal,
            AutoSpeakOverride.off => l.profileOff,
            AutoSpeakOverride.on => l.profileOn,
          },
          divider: false,
          onTap: _pickAutoSpeak,
        ),
      ],
    );
  }

  Future<void> _pickAutoSpeak() async {
    final l = context.l;
    final value = await showAiSelect<AutoSpeakOverride>(
      context,
      title: l.speechAutoSpeak,
      value: _ttsAutoSpeak,
      options: [
        (
          value: AutoSpeakOverride.inherit,
          label: l.personaReplyFollowGlobal,
          sub: null
        ),
        (value: AutoSpeakOverride.off, label: l.profileOff, sub: null),
        (value: AutoSpeakOverride.on, label: l.profileOn, sub: l.speechAll),
      ],
    );
    if (value != null && mounted) setState(() => _ttsAutoSpeak = value);
  }

  /// The voice id is free text: a gateway with cloned voices takes ids no fixed
  /// list could carry, so the documented set is only a hint in the field.
  Future<void> _pickVoice() async {
    final l = context.l;
    final v = await showTgInput(
      context,
      title: l.speechVoice,
      initial: _ttsVoice,
      hint: l.personaReplyFollowGlobal,
    );
    if (v == null || !mounted) return;
    setState(() => _ttsVoice = v.trim());
  }

  Future<void> _pickSkills() async {
    final st = Store.read(context);
    if (st.skills.skills.isEmpty) {
      openSkillsSettings(context);
      return;
    }
    final (changed, ids) = await pickRoleSkills(context, _skillIds);
    if (!changed || !mounted) return;
    setState(() => _skillIds = ids == null ? null : [...ids]);
  }

  Widget _modelSection(Pal p) {
    final cfg = AiScope.read(context);
    final provider = _modelProvider.trim().isEmpty
        ? null
        : findProvider(cfg.settings, _modelProvider.trim());
    final l = context.l;
    return TgSection(
      header: l.profileLabelModel,
      footer:
          _override ? l.personaModelFooterOverride : l.personaModelFooterGlobal,
      children: [
        TgTextCell(
          icon: Ic.ai,
          title: _override ? _modelId.trim() : l.personaModelGlobalChain,
          subtitle: _override
              ? '${provider?.name ?? _modelProvider} · ${l.personaModelOnlyThis}'
              : l.personaModelFollowsSettings,
          value: _override ? null : l.personaModelChange,
          divider: _override,
          onTap: _pickModel,
        ),
        TgExpandable.list(
          expanded: _override,
          children: [
            TgTextCell(
              icon: Ic.ai,
              title: l.aiNodeReasoning,
              value: _modelReasoning?.name ?? l.aiPoolInherit,
              onTap: () async {
                final picked = await showAiSelectOptional<ReasoningEffort>(
                  context,
                  title: l.aiNodeReasoning,
                  value: _modelReasoning,
                  options: [
                    (value: null, label: l.aiPoolInherit, sub: null),
                    for (final r in ReasoningEffort.values)
                      (value: r, label: r.name, sub: null),
                  ],
                );
                if (picked == null) return;
                setState(() => _modelReasoning = picked.value);
              },
            ),
            TgCheckCell(
              icon: Ic.regen,
              title: l.personaModelFallback,
              value: _modelFallback,
              onChanged: (v) => setState(() => _modelFallback = v),
            ),
            TgTextCell(
              icon: Ic.close,
              title: l.personaModelUseGlobal,
              color: p.danger,
              divider: false,
              onTap: () => setState(() {
                _modelProvider = '';
                _modelId = '';
                _modelReasoning = null;
              }),
            ),
          ],
        ),
      ],
    );
  }

  // coloured profile cover with the emoji pattern, the avatar and the name
  Widget _preview(Pal p, double top, double height) {
    final g = p.avatar(_color);
    return TweenAnimationBuilder<List<Color>>(
      tween: _GradTween(end: g),
      duration: const Duration(milliseconds: 380),
      curve: TgCurves.easeOutQuint,
      builder: (_, cols, __) => Container(
        height: height,
        decoration: BoxDecoration(
            gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: cols)),
        child: CustomPaint(
          painter: _PatternPainter(_emoji.isEmpty ? '✦' : _emoji),
          child: Padding(
            padding: EdgeInsets.only(top: top + 44),
            child: ListenableBuilder(
              listenable: Listenable.merge([_name, _bio]),
              builder: (_, __) {
                final n = _name.text.trim();
                final initial =
                    n.isEmpty ? '?' : n.characters.first.toUpperCase();
                return Column(children: [
                  _avatar.isEmpty
                      // no photo, the glyph sits on a translucent disc
                      ? Container(
                          width: 100,
                          height: 100,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0x33FFFFFF),
                              border: Border.all(
                                  color: const Color(0x66FFFFFF), width: 2)),
                          child: Text(_emoji.isEmpty ? initial : _emoji,
                              style: TextStyle(
                                  color: const Color(0xFFFFFFFF),
                                  fontSize: _emoji.isEmpty ? 42 : 48,
                                  fontWeight: FontWeight.w500,
                                  decoration: TextDecoration.none)),
                        )
                      // a photo is clipped into a circle with a white ring
                      : Container(
                          width: 100,
                          height: 100,
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                  color: const Color(0x66FFFFFF), width: 2)),
                          child: Image.file(File(_avatar),
                              fit: BoxFit.cover,
                              cacheWidth: 360,
                              errorBuilder: (_, __, ___) => Center(
                                  child: Text(initial,
                                      style: const TextStyle(
                                          color: Color(0xFFFFFFFF),
                                          fontSize: 42,
                                          fontWeight: FontWeight.w500,
                                          decoration: TextDecoration.none)))),
                        ),
                  const SizedBox(height: 14),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                        n.isEmpty
                            ? (_editing
                                ? context.l.headerMenuEditPersona
                                : context.l.chatsNewPersona)
                            : n,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Color(0xFFFFFFFF),
                            fontSize: 24,
                            fontWeight: FontWeight.w600,
                            decoration: TextDecoration.none)),
                  ),
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                        _bio.text.trim().isEmpty
                            ? context.l.chatStatusBot
                            : _bio.text.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Color(0xD9FFFFFF),
                            fontSize: 14,
                            decoration: TextDecoration.none,
                            fontWeight: FontWeight.w400)),
                  ),
                ]);
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _GradTween extends Tween<List<Color>> {
  _GradTween({required List<Color> end}) : super(end: end);
  @override
  List<Color> lerp(double t) {
    final a = begin ?? end!;
    return [Color.lerp(a[0], end![0], t)!, Color.lerp(a[1], end![1], t)!];
  }
}

// ring of the persona emoji around the avatar at low alpha
class _PatternPainter extends CustomPainter {
  _PatternPainter(this.glyph);
  final String glyph;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(3);
    final cx = size.width / 2;
    final cy = size.height - 120;
    for (var ring = 0; ring < 3; ring++) {
      final r = 74.0 + ring * 52;
      final n = 8 + ring * 4;
      for (var i = 0; i < n; i++) {
        final a = i / n * math.pi * 2 + ring * .4;
        final o = Offset(cx + math.cos(a) * r * 1.5, cy + math.sin(a) * r * .8);
        if (o.dx < -10 ||
            o.dx > size.width + 10 ||
            o.dy < 0 ||
            o.dy > size.height) continue;
        final tp = TextPainter(
            text: TextSpan(
                text: glyph,
                style: TextStyle(
                    fontSize: 14 + rnd.nextDouble() * 8,
                    color: const Color(0x2EFFFFFF))),
            textDirection: TextDirection.ltr)
          ..layout();
        canvas.save();
        canvas.translate(o.dx, o.dy);
        canvas.rotate(rnd.nextDouble() * .8 - .4);
        tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
        tp.dispose();
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_PatternPainter o) => o.glyph != glyph;
}
