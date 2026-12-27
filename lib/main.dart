import 'dart:async';

import 'package:flutter/material.dart' show MaterialApp, ThemeData, NoSplash;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app_bootstrap.dart';
import 'core/theme.dart';
import 'data/ai_config.dart';
import 'data/human/notifications.dart';
import 'data/speech_config.dart';
import 'data/store.dart';
import 'data/recall/embedding/embedder.dart';
import 'l10n/x.dart';
import 'ui/ai_model_picker.dart' show AiScope;
import 'ui/dialogs_page.dart';
import 'ui/nav.dart' show appNav;
import 'ui/onboarding/onboarding_page.dart';
import 'ui/update_sheet.dart' show checkAndShowUpdate;
import 'ui/whats_new.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  final (store, ai) = await loadAppState();
  final launch = Notifier.instance
      .init(onTap: (chatId) => openChatById(store, chatId))
      .then((_) => Notifier.instance.launchPayload());
  final notificationReady = launch.then<void>((_) {});
  runApp(TgApp(
    store: store,
    ai: ai,
    launchChat: launch,
    startServices: (store, closing) => bootStore(
      store,
      closing,
      notificationReady: notificationReady,
    ),
  ));
  // one automatic update check per launch, a couple of seconds after the
  // first frame so it never covers the launch paint. Lives here rather than
  // in a widget initState so widget tests pumping TgApp directly never see
  // the timer or the network call.
  Future.delayed(const Duration(seconds: 2), () {
    final ctx = appNav.currentState?.overlay?.context;
    if (ctx == null || !ctx.mounted) return;
    unawaited(checkAndShowUpdate(ctx));
    maybeShowWhatsNew(ctx);
  });

}

// android reports zh_TW and zh_HK without a script tag often enough that the
// default resolution hands traditional users the simplified table
Locale? resolveLocale(Locale? device, Iterable<Locale> supported) {
  if (device?.languageCode == 'zh' && device?.scriptCode == null) {
    const trad = ['TW', 'HK', 'MO'];
    if (trad.contains(device!.countryCode)) return const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
  }
  return basicLocaleListResolution(<Locale>[if (device != null) device], supported);
}

class TgApp extends StatefulWidget {
  const TgApp({
    super.key,
    required this.store,
    required this.ai,
    this.startServices,
    this.launchChat,
  });
  final Future<void> Function(Store, bool Function())? startServices;
  final Future<String?>? launchChat;
  final Store store;
  final AiConfig ai;

  @override
  State<TgApp> createState() => _TgAppState();
}

class _TgAppState extends State<TgApp> with WidgetsBindingObserver {
  bool _closing = false;
  late bool _ready = widget.startServices == null;
  Future<void>? _services;

  Future<void> _start() async {
    if (!mounted || _closing) return;
    final launch = widget.launchChat;
    final start = widget.startServices;
    if (start != null) {
      _services = start(widget.store, () => _closing);
      try {
        await _services;
      } finally {
        if (mounted && !_closing) setState(() => _ready = true);
      }
    }
    final chatId = await launch;
    if (!mounted || _closing) return;
    if (chatId != null && chatId.isNotEmpty) {
      setNotificationNavigationReady(true);
      openChatById(widget.store, chatId);
    } else {
      openPendingNotification(widget.store);
    }
  }

  Future<void> _shutdown() async {
    if (_closing) return;
    _closing = true;
    setNotificationNavigationReady(false);
    final store = widget.store;
    try {
      await _services;
    } finally {
      await store.shutdownForReplace();
    }
  }

  late final _settings = ValueNotifier((widget.store.locale, widget.store.onboarded));

  void _updateSettings() {
    _settings.value = (widget.store.locale, widget.store.onboarded);
  }

  @override
  void didUpdateWidget(TgApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.store != oldWidget.store) {
      oldWidget.store.removeListener(_updateSettings);
      widget.store.addListener(_updateSettings);
    }
    _updateSettings();
  }

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_updateSettings);
    WidgetsBinding.instance.addObserver(this);
    setNotificationNavigationReady(widget.startServices == null);
    if (widget.startServices != null || widget.launchChat != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_start()));
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_updateSettings);
    _settings.dispose();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_shutdown());
    super.dispose();
  }

  @override
  void didHaveMemoryPressure() {
    RecallEmbeddingRuntime.onMemoryPressure();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_closing) return;
      if (_ready) {
        widget.store.setForeground(true);
      } else {
        widget.store.humanMode.setForeground(true);
      }
    } else if (state == AppLifecycleState.detached) {
      widget.store.setForeground(false);
      unawaited(_shutdown());
    } else {
      widget.store.setForeground(false);
      // paused/inactive: release the embedding model while no embedding job
      // can run; a pending drain still respects in-flight work.
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.detached) {
        RecallEmbeddingRuntime.onAppBackgrounded();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final ai = widget.ai;
    return StoreScope(
      store: store,
      child: AiScope(
        config: ai,
        child: SpeechScope(
          config: store.speechConfig,
          child: ThemeScope(
            controller: themeCtl,
            child: ValueListenableBuilder(
              valueListenable: _settings,
              builder: (context, settings, _) {
              final p = context.p;
              final dark = p.dark;
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: SystemUiOverlayStyle(
                  statusBarColor: const Color(0x00000000),
                  systemNavigationBarColor: const Color(0x00000000),
                  statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
                  systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
                  systemNavigationBarContrastEnforced: false,
                ),
                child: MaterialApp(
                  onGenerateTitle: (context) => context.l.appTitle,
                  navigatorKey: appNav,
                  onGenerateRoute: buildChatRoute,
                  debugShowCheckedModeBanner: false,
                  locale: settings.$1,
                  localizationsDelegates: AppLocalizations.localizationsDelegates,
                  supportedLocales: AppLocalizations.supportedLocales,
                  localeResolutionCallback: resolveLocale,
                  theme: ThemeData(splashFactory: NoSplash.splashFactory),
                  builder: (context, child) => L10nSync(
                    child: DefaultTextStyle(
                      style: const TextStyle(fontSize: 16, color: Color(0xFF000000), decoration: TextDecoration.none, fontWeight: FontWeight.w400),
                      child: IgnorePointer(ignoring: !_ready, child: child!),
                    ),
                  ),
                  home: settings.$2 ? const DialogsPage() : const OnboardingPage(),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}
