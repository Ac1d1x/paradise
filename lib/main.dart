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
  runApp(TgApp(store: store, ai: ai));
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
  unawaited(() async {
    final launchChatId = await Notifier.instance.launchPayload();
    if (launchChatId != null && launchChatId.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        openChatById(store, launchChatId);
      });
    }
  }());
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
  const TgApp({super.key, required this.store, required this.ai});
  final Store store;
  final AiConfig ai;

  @override
  State<TgApp> createState() => _TgAppState();
}

class _TgAppState extends State<TgApp> with WidgetsBindingObserver {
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
  }

  @override
  void dispose() {
    widget.store.removeListener(_updateSettings);
    _settings.dispose();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(widget.store.shutdownForReplace());
    super.dispose();
  }

  @override
  void didHaveMemoryPressure() {
    unawaited(RecallEmbeddingRuntime.unload());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.store.setForeground(true);
    } else if (state == AppLifecycleState.detached) {
      widget.store.setForeground(false);
      unawaited(widget.store.shutdownForReplace());
    } else {
      widget.store.setForeground(false);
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
                      child: child!,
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
