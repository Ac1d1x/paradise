import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/l10n/x.dart';
import 'package:paradise/ui/onboarding/common.dart';
import 'package:paradise/ui/onboarding/step_permissions.dart';

const _settings = MethodChannel('paradise/app_settings');
const _notifications =
    MethodChannel('dexterous.com/flutter/local_notifications');

void main() {
  testWidgets(
      'onboarding asks for notifications on tap and refreshes settings on resume',
      (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    addTearDown(() {
      messenger.setMockMethodCallHandler(_settings, null);
      messenger.setMockMethodCallHandler(_notifications, null);
    });
    final settingsCalls = <String>[];
    final requests = <String>[];
    var grantedInSettings = false;

    messenger.setMockMethodCallHandler(_settings, (call) async {
      settingsCalls.add(call.method);
      expect(call.arguments, isNull);
      return switch (call.method) {
        'notificationPermissionStatus' =>
          grantedInSettings ? 'granted' : 'denied',
        'openAppSettings' => true,
        _ => throw UnsupportedError(call.method),
      };
    });
    messenger.setMockMethodCallHandler(_notifications, (call) async {
      requests.add(call.method);
      expect(call.arguments, isNull);
      return false;
    });

    await _openPermissions(tester);
    final allow = find.text('Allow');
    expect(find.text('Notifications'), findsOneWidget);
    expect(find.text('Media access'), findsNothing);
    expect(allow, findsOneWidget);
    expect(requests, isEmpty);
    expect(settingsCalls, ['notificationPermissionStatus']);

    await tester.tap(allow);
    await tester.pumpAndSettle();
    expect(requests, ['requestNotificationsPermission']);
    expect(settingsCalls, ['notificationPermissionStatus']);
    expect(allow, findsOneWidget);

    await tester.tap(find.text('Open Settings'));
    await tester.pumpAndSettle();
    expect(settingsCalls.last, 'openAppSettings');

    grantedInSettings = true;
    for (final state in [
      'AppLifecycleState.inactive',
      'AppLifecycleState.resumed'
    ]) {
      await messenger.handlePlatformMessage(
        SystemChannels.lifecycle.name,
        const StringCodec().encodeMessage(state),
        null,
      );
    }
    await tester.pumpAndSettle();
    expect(settingsCalls.last, 'notificationPermissionStatus');
    expect(find.text('Granted'), findsOneWidget);
    expect(allow, findsNothing);
    expect(find.text('Open Settings'), findsNothing);
    expect(requests, hasLength(1));
  });

  testWidgets('a granted status from the settings channel needs no request',
      (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(_settings, null));
    messenger.setMockMethodCallHandler(_settings, (call) async {
      expect(call.method, 'notificationPermissionStatus');
      return 'granted';
    });
    await _openPermissions(tester);
    expect(find.text('Granted'), findsOneWidget);
    expect(find.text('Allow'), findsNothing);
  });

  testWidgets('missing native plugins fall back to denied without throwing',
      (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    for (final channel in [_settings, _notifications]) {
      messenger.setMockMethodCallHandler(channel, (_) async => throw MissingPluginException());
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    expect(await notificationPermissionStatus(), AppPermState.denied);
    expect(await requestNotificationPermission(), AppPermState.denied);
    expect(await openAppSettings(), isFalse);
  });
}

Future<void> _openPermissions(WidgetTester tester) async {
  final step = buildPermissionsStep();
  await tester.pumpWidget(MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Builder(
        builder: (context) =>
            Scaffold(body: step.build(context, _UnusedFlow()))),
  ));
  await tester.pumpAndSettle();
}

class _UnusedFlow extends Fake implements OnboardingFlow {}
