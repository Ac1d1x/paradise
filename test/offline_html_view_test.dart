import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/ui/canvas_cards.dart';
import 'package:paradise/ui/offline_html_view.dart';
import 'package:paradise/ui/workspace/html_svg_view.dart';
import 'package:paradise/ui/workspace/preview_kind.dart';
import 'package:webview_flutter/webview_flutter.dart' show WebViewWidget;
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

const _escape = HtmlEscape(HtmlEscapeMode.attribute);
const _networkChannel = MethodChannel('app.offlineHtml');
const _svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 4 4">'
    '<circle cx="2" cy="2" r="2"/></svg>';
const _fragment = '<p id="greeting">Rock &amp; roll</p>'
    '<style>p {color: green}</style>'
    '<script>document.body.className = "ready";</script>$_svg';

String _escapedFrame(String shell) {
  final frame =
      RegExp(r'<iframe sandbox="allow-scripts" srcdoc="([^"]*)"></iframe>')
          .firstMatch(shell);
  expect(frame, isNotNull);
  return frame!.group(1)!;
}

String _heightReportPrefix(String shell) =>
    RegExp(r"ParaCardH\.postMessage\('([^']+)' \+ String\(height\)\)")
        .firstMatch(shell)!
        .group(1)!;

Widget _host(Widget child) => Directionality(
      textDirection: TextDirection.ltr,
      child: child,
    );

Widget _example(String source) => _host(OfflineHtmlView(
      source: source,
      backgroundColor: const Color(0xFFFFFFFF),
      errorBuilder: (context, error) => const Text('Preview unavailable'),
    ));

void main() {
  test('trusted policies precede markup and the fragment is escaped as srcdoc',
      () {
    final shell = buildOfflineHtmlDocument(_fragment);
    final frame = _escapedFrame(shell);
    const prefix = '<!doctype html><html><head>\n'
        '<meta http-equiv="Content-Security-Policy" content="';
    expect(shell, startsWith(prefix));
    expect(shell, isNot(contains(_fragment)));
    expect(frame, startsWith(_escape.convert(prefix)));
    expect(frame, endsWith(_escape.convert('<body>$_fragment</body></html>')));
    for (final directive in [
      "default-src 'none'",
      "connect-src 'none'",
      "base-uri 'none'",
      "form-action 'none'",
      "object-src 'none'",
      "worker-src 'none'",
      "script-src 'unsafe-inline'",
      "style-src 'unsafe-inline'",
      'img-src data: blob:',
    ]) {
      expect(shell, contains('$directive;'));
      expect(frame, contains('$directive;'));
    }
    expect(shell, contains('frame-src about:;'));
    expect(frame, contains("frame-src 'none';"));
  });

  test('full documents keep author markup with or without a head', () {
    for (final document in [
      '<!doctype html><html lang="en"><head><title>Preview</title></head>'
          '<body>$_fragment</body></html>',
      '<!-- heading --><!DOCTYPE HTML><html><body>$_fragment',
      '<html><head><title>Preview</title>',
    ]) {
      final shell = buildOfflineHtmlDocument(
        '\uFEFF$document',
        fragmentHead: '<style>body {padding: 14px}</style>',
      );
      final frame = _escapedFrame(shell);
      expect(
          frame, startsWith('&lt;!doctype html&gt;&lt;html&gt;&lt;head&gt;'));
      expect(frame, contains("frame-src 'none';"));
      expect(frame, endsWith(_escape.convert(document)));
      expect(frame, isNot(contains('padding: 14px')));
    }
  });

  test('an opt-in bridge checks the frame source and bounds in the shell', () {
    final plain = buildOfflineHtmlDocument(_fragment);
    final bridged =
        buildOfflineHtmlDocument(_fragment, enableHeightBridge: true);
    const listener = "window.addEventListener('message'";
    expect(plain, isNot(contains(listener)));
    expect(plain, isNot(contains(offlineHtmlHeightChannel)));
    expect(bridged, contains(listener));
    expect(bridged.indexOf(listener), lessThan(bridged.indexOf('<iframe')));
    expect(bridged, contains('event.source !== iframe.contentWindow'));
    expect(bridged, contains("data === null || typeof data !== 'object'"));
    expect(bridged,
        contains('Number.isFinite(height) && height > 0 && height <= 2000'));
    final frame = _escapedFrame(bridged);
    expect(frame, _escapedFrame(plain));
    expect(frame, isNot(contains(_heightReportPrefix(bridged))));
  });

  testWidgets('waits for policy installation and only allows local bootstrap',
      (tester) async {
    final registration = Completer<void>();
    final platform = _RecordingPlatform()..nextRegistration = registration;
    WebViewPlatform.instance = platform;
    await tester.pumpWidget(_example(_fragment));
    final controller = platform.controllers.single;
    final policy = platform.delegates.single;
    expect(controller.document, isNull);
    expect(find.byType(WebViewWidget), findsNothing);
    expect(await policy.decide('about:blank'), NavigationDecision.prevent);

    registration.complete();
    await tester.pump();
    await tester.pump();
    expect(controller.document, buildOfflineHtmlDocument(_fragment));
    expect(controller.baseUrl, isNull);
    expect(controller.calls,
        ['delegate', 'permissions', 'background', 'script', 'load']);
    expect(find.byType(WebViewWidget), findsOneWidget);
    for (final url in [
      '',
      'https://offline.invalid/',
      'about:blank#example',
      'file:///example.html'
    ]) {
      expect(await policy.decide(url), NavigationDecision.prevent);
      expect(await policy.decide(url, mainFrame: false),
          NavigationDecision.prevent);
    }
    expect(await policy.decide('about:srcdoc'), NavigationDecision.prevent);
    expect(await policy.decide('about:blank', mainFrame: false),
        NavigationDecision.prevent);
    expect(await policy.decide('about:blank'), NavigationDecision.navigate);
    expect(await policy.decide('about:blank'), NavigationDecision.prevent);
    expect(await policy.decide('about:srcdoc', mainFrame: false),
        NavigationDecision.navigate);
    expect(await policy.decide('about:srcdoc', mainFrame: false),
        NavigationDecision.prevent);
  });

  testWidgets('reports setup failure without loading any HTML', (tester) async {
    final registration = Completer<void>();
    final platform = _RecordingPlatform()..nextRegistration = registration;
    WebViewPlatform.instance = platform;
    await tester.pumpWidget(_example(_fragment));
    registration.completeError(StateError('Setup unavailable'));
    await tester.pump();
    await tester.pump();
    expect(platform.controllers.single.document, isNull);
    expect(find.text('Preview unavailable'), findsOneWidget);
  });

  testWidgets('does not load a source replaced during setup', (tester) async {
    final registration = Completer<void>();
    final platform = _RecordingPlatform()..nextRegistration = registration;
    WebViewPlatform.instance = platform;
    await tester.pumpWidget(_example(_fragment));
    await tester.pumpWidget(_example('<p>Another preview</p>'));
    registration.complete();
    await tester.pump();
    expect(platform.controllers.first.document, isNull);
    expect(platform.controllers.last.document, contains('Another preview'));
    expect(await platform.delegates.first.decide('about:blank'),
        NavigationDecision.prevent);
  });

  testWidgets('Android refuses to load if native network blocking fails',
      (tester) async {
    final platform = _RecordingPlatform(android: true);
    WebViewPlatform.instance = platform;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_networkChannel, (call) async {
      throw PlatformException(code: 'offline_setup_unavailable');
    });
    addTearDown(
        () => messenger.setMockMethodCallHandler(_networkChannel, null));

    await tester.pumpWidget(_example(_fragment));
    await tester.pump();
    expect(platform.controllers.single.document, isNull);
    expect(platform.controllers.single.calls, isNot(contains('script')));
    expect(find.text('Preview unavailable'), findsOneWidget);
  });

  testWidgets('both viewers apply Android restrictions and keep the SVG path',
      (tester) async {
    final platform = _RecordingPlatform(android: true);
    WebViewPlatform.instance = platform;
    final messenger = tester.binding.defaultBinaryMessenger;
    final networkSetup = Completer<void>();
    final nativeCalls = <MethodCall>[];
    messenger.setMockMethodCallHandler(_networkChannel, (call) async {
      nativeCalls.add(call);
      await networkSetup.future;
      return null;
    });
    addTearDown(
        () => messenger.setMockMethodCallHandler(_networkChannel, null));

    final heights = <double>[];
    await tester.pumpWidget(_host(HtmlDoc(
      source: _fragment,
      align: CardAlign.right,
      onFailed: (error) => fail(error),
      onHeight: heights.add,
    )));
    final card = platform.controllers.single;
    expect(nativeCalls.single.method, 'blockNetwork');
    expect(nativeCalls.single.arguments, 1);
    expect(card.document, isNull);
    expect(card.calls, isNot(contains('script')));
    networkSetup.complete();
    await tester.pump();
    await tester.pump();
    const restrictions = [
      'delegate',
      'permissions',
      'file:false',
      'content:false',
      'location:false',
      'background',
      'script'
    ];
    expect(card.calls, [...restrictions, 'channel', 'load']);
    final cardDocument = card.document!;
    final frame = _escapedFrame(cardDocument);
    expect(frame, contains('align-items:flex-end'));
    expect(
        frame,
        contains(_escape
            .convert("window.parent.postMessage({__paraCardH: height}, '*')")));
    expect(frame, isNot(contains(offlineHtmlHeightChannel)));
    final prefix = _heightReportPrefix(cardDocument);
    final send = card.channel!.onMessageReceived;
    send(const JavaScriptMessage(message: '120'));
    send(const JavaScriptMessage(message: 'other:120'));
    for (final message in [
      'NaN',
      'Infinity',
      '0',
      '-1',
      '2000.01',
      'Example text',
      '120',
      '2000',
    ]) {
      send(JavaScriptMessage(message: '$prefix$message'));
    }
    expect(heights, [124, 2004]);
    final cardPolicy = platform.delegates.single;
    expect(await cardPolicy.decide('about:blank'), NavigationDecision.prevent);
    expect(await cardPolicy.decide('about:srcdoc', mainFrame: false),
        NavigationDecision.navigate);
    expect(await cardPolicy.decide('about:srcdoc', mainFrame: false),
        NavigationDecision.prevent);

    await tester.pumpWidget(
        _host(const HtmlSvgView(kind: PreviewKind.html, source: _fragment)));
    await tester.pump();
    expect(card.calls.last, 'remove channel');
    send(JavaScriptMessage(message: '${prefix}140'));
    expect(heights, [124, 2004]);
    final preview = platform.controllers.last;
    expect(preview.calls, [...restrictions, 'load']);
    expect(preview.document, contains('padding:14px'));
    expect(preview.document, isNot(contains(offlineHtmlHeightChannel)));
    expect(nativeCalls.map((call) => call.method),
        ['blockNetwork', 'blockNetwork']);
    expect(nativeCalls.map((call) => call.arguments), [1, 2]);

    await tester.pumpWidget(
        _host(const HtmlSvgView(kind: PreviewKind.image, source: _svg)));
    expect(find.byType(SvgPicture), findsOneWidget);
    expect(find.byType(WebViewWidget), findsNothing);
    expect(platform.controllers, hasLength(2));
  });
}

class _RecordingPlatform extends WebViewPlatform {
  _RecordingPlatform({this.android = false});

  final bool android;
  final controllers = <_RecordingController>[];
  final delegates = <_RecordingDelegate>[];
  Completer<void>? nextRegistration;

  @override
  PlatformWebViewController createPlatformWebViewController(
      PlatformWebViewControllerCreationParams params) {
    final controller = android
        ? _RecordingAndroidController(params, controllers.length + 1)
        : _RecordingController(params);
    controllers.add(controller);
    return controller;
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
      PlatformNavigationDelegateCreationParams params) {
    final delegate = _RecordingDelegate(params, nextRegistration);
    nextRegistration = null;
    delegates.add(delegate);
    return delegate;
  }

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
          PlatformWebViewWidgetCreationParams params) =>
      _RecordingWidget(params);
}

class _RecordingDelegate extends PlatformNavigationDelegate {
  _RecordingDelegate(super.params, this.registration) : super.implementation();

  final Completer<void>? registration;
  late NavigationRequestCallback callback;

  @override
  Future<void> setOnNavigationRequest(
      NavigationRequestCallback onNavigationRequest) async {
    callback = onNavigationRequest;
    await registration?.future;
  }

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async {}

  @override
  Future<void> setOnPageFinished(PageEventCallback onPageFinished) async {}

  Future<NavigationDecision> decide(String url,
          {bool mainFrame = true}) async =>
      callback(NavigationRequest(url: url, isMainFrame: mainFrame));
}

class _RecordingController extends PlatformWebViewController {
  _RecordingController(super.params) : super.implementation();

  final calls = <String>[];
  String? document;
  String? baseUrl;
  JavaScriptChannelParams? channel;

  @override
  Future<void> setPlatformNavigationDelegate(
          PlatformNavigationDelegate handler) async =>
      calls.add('delegate');

  @override
  Future<void> setOnPlatformPermissionRequest(
          void Function(PlatformWebViewPermissionRequest)
              onPermissionRequest) async =>
      calls.add('permissions');

  @override
  Future<void> setBackgroundColor(Color color) async => calls.add('background');

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async =>
      calls.add('script');

  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async {
    calls.add('channel');
    channel = params;
  }

  @override
  Future<void> removeJavaScriptChannel(String channelName) async =>
      calls.add('remove channel');

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    calls.add('load');
    document = html;
    this.baseUrl = baseUrl;
  }
}

class _RecordingAndroidController extends _RecordingController
    implements AndroidWebViewController {
  _RecordingAndroidController(super.params, this.webViewIdentifier);

  @override
  final int webViewIdentifier;

  @override
  Future<void> setAllowFileAccess(bool allow) async => calls.add('file:$allow');

  @override
  Future<void> setAllowContentAccess(bool enabled) async =>
      calls.add('content:$enabled');

  @override
  Future<void> setGeolocationEnabled(bool enabled) async =>
      calls.add('location:$enabled');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingWidget extends PlatformWebViewWidget {
  _RecordingWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
