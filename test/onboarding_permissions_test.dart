import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/l10n/x.dart';
import 'package:paradise/ui/onboarding/common.dart';
import 'package:paradise/ui/onboarding/step_permissions.dart';
import 'package:permission_handler/permission_handler.dart' as ph;
import 'package:photo_manager/photo_manager.dart' as pm;

void main() {
  testWidgets('onboarding requests notifications and media only on tap',
      (tester) async {
    const permissions =
        MethodChannel('flutter.baseflow.com/permissions/methods');
    const photos = MethodChannel('com.fluttercandies/photo_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    final notification = ph.Permission.notification.value;
    final notificationRequests = <Object?>[];
    var mediaRequests = 0;
    var settingsOpened = 0;

    messenger.setMockMethodCallHandler(permissions, (call) async {
      switch (call.method) {
        case 'checkPermissionStatus':
          expect(call.arguments, notification);
          return ph.PermissionStatus.denied.index;
        case 'requestPermissions':
          notificationRequests.add(call.arguments);
          return {notification: ph.PermissionStatus.permanentlyDenied.index};
        case 'openAppSettings':
          settingsOpened++;
          return true;
        default:
          throw UnsupportedError(call.method);
      }
    });
    messenger.setMockMethodCallHandler(photos, (call) async {
      switch (call.method) {
        case 'getPermissionState':
          return pm.PermissionState.denied.index;
        case 'requestPermissionExtend':
          mediaRequests++;
          return pm.PermissionState.limited.index;
        default:
          throw UnsupportedError(call.method);
      }
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(permissions, null);
      messenger.setMockMethodCallHandler(photos, null);
    });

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

    final allow = find.text('Allow');
    expect(find.text('Notifications'), findsOneWidget);
    expect(find.text('Media access'), findsOneWidget);
    expect(allow, findsNWidgets(2));
    expect(notificationRequests, isEmpty);
    expect(mediaRequests, 0);

    await tester.tap(allow.first);
    await tester.pumpAndSettle();
    expect(notificationRequests, [
      [notification],
    ]);
    expect(mediaRequests, 0);
    await tester.tap(find.text('Open Settings'));
    await tester.pumpAndSettle();
    expect(settingsOpened, 1);

    await tester.tap(allow);
    await tester.pumpAndSettle();
    expect(mediaRequests, 1);
    expect(find.text('Granted'), findsOneWidget);
    expect(notificationRequests, hasLength(1));
  });
}

class _UnusedFlow extends Fake implements OnboardingFlow {}
