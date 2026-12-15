import 'dart:async';

import 'package:flutter/material.dart' show MaterialApp, ThemeData, NoSplash;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app_bootstrap.dart';
import 'core/theme.dart';
import 'data/ai_config.dart';
import 'data/human/notifications.dart';
import 'data/image_gen_config.dart';
import 'data/speech_config.dart';
import 'data/store.dart';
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

Future<void> _reloadRestoredApp() async {
  final (store, ai) = await loadAppState();
  if (appNav.currentState != null) {
    // Unmount the old navigator so its GlobalKey cannot reparent the old routes.
    final detached = Completer<void>();
    runApp(Builder(builder: (context) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!detached.isCompleted) detached.complete();
      });
      return const SizedBox.shrink();
    }));
    await detached.future;
  }
  runApp(TgApp(key: ObjectKey(store), store: store, ai: ai));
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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.store.setForeground(true);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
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
          child: ImageGenScope(
            config: store.imageGenConfig,
            child: ThemeScope(
            controller: themeCtl,
            child: Builder(builder: (context) {
              // Both dependencies have to be taken here, and neither of them is
              // obvious. context.p only subscribes to the palette, so a language
              // change would notify the store and rebuild the pages underneath
              // while MaterialApp kept the old locale and its delegate tree with
              // it, which reads as "the change lands after a restart". Reading the
              // store registers it, so MaterialApp is rebuilt and the whole
              // Localizations subtree follows in the same frame.
              final p = context.p;
              final st = context.store;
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
                  locale: st.locale,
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
                  home: st.onboarded ? const DialogsPage() : const OnboardingPage(onRestored: _reloadRestoredApp),
                ),
              );
            }),
          ),
        ),
        ),
      ),
    );
  }
}
