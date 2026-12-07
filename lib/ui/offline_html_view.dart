import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

const offlineHtmlHeightChannel = 'ParaCardH';
const _maxHeight = 2000;

const _viewport =
    '<meta name="viewport" content="width=device-width, initial-scale=1">';

String _startDocument(String frameSource) => '''<!doctype html><html><head>
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; connect-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src data: blob:; frame-src $frameSource; object-src 'none'; worker-src 'none'; base-uri 'none'; form-action 'none';">
<meta charset="utf-8">
<meta name="referrer" content="no-referrer">
<meta http-equiv="x-dns-prefetch-control" content="off">
''';

final _leadingComment = RegExp(r'\s*<!--');
final _documentStart = RegExp(
  r'\s*(?:<!doctype\s+html|<(?:html|head|body))(?=[\s/>]|$)',
  caseSensitive: false,
);

bool _looksLikeDocument(String markup) {
  var offset = 0;
  while (true) {
    final comment = _leadingComment.matchAsPrefix(markup, offset);
    if (comment == null) {
      return _documentStart.matchAsPrefix(markup, offset) != null;
    }
    final end = markup.indexOf('-->', comment.end);
    if (end == -1) return false;
    offset = end + 3;
  }
}

/// Both heads are app-owned. The document/fragment check only chooses layout;
/// both branches start with the same trusted CSP before any source bytes.
String buildOfflineHtmlDocument(
  String source, {
  String fragmentHead = '',
  String fullDocumentHead = '',
  bool enableHeightBridge = false,
}) =>
    _buildOfflineHtmlDocument(
      source,
      fragmentHead: fragmentHead,
      fullDocumentHead: fullDocumentHead,
      heightReportPrefix: enableHeightBridge ? _newHeightReportPrefix() : null,
    );

/// Native JavaScript channels can be exposed in subframes too. A fresh prefix
/// known only to the shell and Dart authenticates reports forwarded by it.
String _newHeightReportPrefix() {
  final random = Random.secure();
  return '${base64UrlEncode(List.generate(16, (_) => random.nextInt(256)))}:';
}

String _buildOfflineHtmlDocument(
  String source, {
  required String fragmentHead,
  required String fullDocumentHead,
  required String? heightReportPrefix,
}) {
  final markup = source.startsWith('\uFEFF') ? source.substring(1) : source;
  final prefix = _startDocument("'none'");
  final content = _looksLikeDocument(markup)
      ? '$prefix$fullDocumentHead$markup'
      : '$prefix$_viewport$fragmentHead</head><body>$markup</body></html>';
  final srcdoc = const HtmlEscape(HtmlEscapeMode.attribute).convert(content);
  final bridge = heightReportPrefix == null
      ? ''
      : '''
<script>
window.addEventListener('message', (event) => {
  const iframe = document.querySelector('iframe');
  if (!iframe || event.source !== iframe.contentWindow) return;
  const data = event.data;
  if (data === null || typeof data !== 'object') return;
  const height = data.__paraCardH;
  if (Number.isFinite(height) && height > 0 && height <= $_maxHeight) {
    window.$offlineHtmlHeightChannel.postMessage('$heightReportPrefix' + String(height));
  }
});
</script>
''';
  return '''${_startDocument('about:')}$_viewport
<style>html,body,iframe{margin:0;border:0;width:100%;height:100%;}body{overflow:hidden;}iframe{display:block;}</style>
${bridge}</head><body><iframe sandbox="allow-scripts" srcdoc="$srcdoc"></iframe></body></html>''';
}

/// Loads one sandboxed document with no network base URL. A controller is
/// never reused for a different source or passed to the caller.
class OfflineHtmlView extends StatefulWidget {
  const OfflineHtmlView({
    super.key,
    required this.source,
    required this.backgroundColor,
    required this.errorBuilder,
    this.fragmentHead = '',
    this.fullDocumentHead = '',
    this.placeholder = const SizedBox.shrink(),
    this.wrapView,
    this.onFailed,
    this.onHeight,
  });

  final String source;
  final Color backgroundColor;
  final String fragmentHead;
  final String fullDocumentHead;
  final Widget placeholder;
  final Widget Function(Widget view)? wrapView;
  final Widget Function(BuildContext context, Object error) errorBuilder;
  final void Function(Object error)? onFailed;
  final ValueChanged<double>? onHeight;

  @override
  State<OfflineHtmlView> createState() => _OfflineHtmlViewState();
}

class _OfflineHtmlViewState extends State<OfflineHtmlView> {
  ({WebViewController controller, bool hasHeightChannel})? _active;
  Object? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load(_generation));
  }

  @override
  void didUpdateWidget(covariant OfflineHtmlView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        oldWidget.backgroundColor != widget.backgroundColor ||
        oldWidget.fragmentHead != widget.fragmentHead ||
        oldWidget.fullDocumentHead != widget.fullDocumentHead ||
        (oldWidget.onHeight == null) != (widget.onHeight == null)) {
      _retire();
      _error = null;
      unawaited(_load(_generation));
    }
  }

  Future<void> _load(int generation) async {
    bool isCurrent() => mounted && generation == _generation;
    WebViewController? pending;
    var hasHeightChannel = false;
    try {
      await Future<void>.value();
      if (!isCurrent()) return;
      final controller = pending = WebViewController();
      final platform = controller.platform;
      final android = platform is AndroidWebViewController;
      final delegate = NavigationDelegate();
      var allowShell = false;
      var allowFrame = false;

      await delegate.platform.setOnNavigationRequest((request) {
        if (!isCurrent()) return NavigationDecision.prevent;
        if (allowShell && request.isMainFrame && request.url == 'about:blank') {
          allowShell = false;
          return NavigationDecision.navigate;
        }
        if (allowFrame &&
            !request.isMainFrame &&
            request.url == 'about:srcdoc') {
          allowFrame = false;
          return NavigationDecision.navigate;
        }
        return NavigationDecision.prevent;
      });
      await delegate.platform.setOnPageStarted((_) => allowShell = false);
      await delegate.platform.setOnPageFinished((_) {
        allowShell = false;
        allowFrame = false;
      });
      await controller.setNavigationDelegate(delegate);
      await platform.setOnPlatformPermissionRequest((request) {
        unawaited(request.deny());
      });
      if (android) {
        await platform.setAllowFileAccess(false);
        await platform.setAllowContentAccess(false);
        await platform.setGeolocationEnabled(false);
        await const MethodChannel('app.offlineHtml')
            .invokeMethod<void>('blockNetwork', platform.webViewIdentifier);
      }
      if (!isCurrent()) return;
      await controller.setBackgroundColor(widget.backgroundColor);
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (!isCurrent()) return;
      final heightReportPrefix =
          widget.onHeight == null ? null : _newHeightReportPrefix();
      if (heightReportPrefix != null) {
        hasHeightChannel = true;
        await controller.addJavaScriptChannel(offlineHtmlHeightChannel,
            onMessageReceived: (message) {
          if (!isCurrent() || !message.message.startsWith(heightReportPrefix)) {
            return;
          }
          final height = double.tryParse(
            message.message.substring(heightReportPrefix.length),
          );
          if (height != null &&
              height.isFinite &&
              height > 0 &&
              height <= _maxHeight) {
            widget.onHeight?.call(height);
          }
        });
      }
      if (!isCurrent()) return;
      final document = _buildOfflineHtmlDocument(
        widget.source,
        fragmentHead: widget.fragmentHead,
        fullDocumentHead: widget.fullDocumentHead,
        heightReportPrefix: heightReportPrefix,
      );
      // Android's app-initiated shell load bypasses the navigation delegate.
      allowShell = !android;
      allowFrame = true;
      await controller.loadHtmlString(document);
      if (!isCurrent()) return;
      setState(() => _active =
          (controller: controller, hasHeightChannel: hasHeightChannel));
      pending = null;
    } catch (error) {
      if (!isCurrent()) return;
      _retire();
      setState(() => _error = error);
      widget.onFailed?.call(error);
    } finally {
      if (pending != null && hasHeightChannel) {
        await _removeHeightChannel(pending);
      }
    }
  }

  Future<void> _removeHeightChannel(WebViewController controller) async {
    try {
      await controller.removeJavaScriptChannel(offlineHtmlHeightChannel);
    } on Object {
      // The native view may already be gone. The generation guard still
      // ignores any messages queued by the retired page.
    }
  }

  void _retire() {
    _generation++;
    final active = _active;
    _active = null;
    if (active != null && active.hasHeightChannel) {
      unawaited(_removeHeightChannel(active.controller));
    }
  }

  @override
  void dispose() {
    _retire();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (error != null) return widget.errorBuilder(context, error);
    final active = _active;
    if (active == null) return widget.placeholder;
    final view = WebViewWidget(controller: active.controller);
    return widget.wrapView?.call(view) ?? view;
  }
}
