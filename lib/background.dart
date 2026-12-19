import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import 'data/ai_config.dart';
import 'data/human/notifications.dart';
import 'data/store.dart';
import 'data/store_lease.dart';

const bgTaskName = 'lib3.proactive.sweep';

/// WorkManager entry point, runs in its own isolate.
@pragma('vm:entry-point')
void backgroundDispatcher() {
  Workmanager().executeTask((task, input) async {
    StoreLease? lease;
    Store? store;
    try {
      WidgetsFlutterBinding.ensureInitialized();
      DartPluginRegistrant.ensureInitialized();
      lease = await StoreLease.acquire(background: true);
      if (lease == null) return true;
      await Notifier.instance.init();
      store = await Store.load(headless: true);
      if (!store.humanOn || !(store.human?.settings.proactive ?? false)) {
        return true;
      }
      final ai = await AiConfig.load(useDiskCatalog: true);
      store.attachAi(ai);
      await store.runDueHeadless();
    } catch (_) {
      return false;
    } finally {
      try {
        await store?.shutdownForReplace();
      } finally {
        await lease?.release();
      }
    }
    return true;
  });
}

Future<void> registerBackground() async {
  try {
    await Workmanager().initialize(backgroundDispatcher);
    await Workmanager().registerPeriodicTask(
      bgTaskName,
      bgTaskName,
      frequency: const Duration(minutes: 15),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    );
  } catch (_) {
    // Unsupported platform.
  }
}
