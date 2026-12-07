import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/l10n/x.dart';
import 'package:paradise/ui/ai_model_picker.dart';
import 'package:paradise/ui/attach_sheet.dart';
import 'package:photo_manager/photo_manager.dart';

void main() {
  testWidgets('the gallery loads albums and switches the media filter',
      (tester) async {
    final requests = <int>[];
    _mockPhotoManager(tester, (call) {
      switch (call.method) {
        case 'requestPermissionExtend':
          return PermissionState.authorized.index;
        case 'getAssetPathList':
          requests.add(call.arguments['type'] as int);
          return {
            'data': [
              {'id': 'library', 'name': 'Library', 'isAll': true},
            ],
          };
        case 'getAssetListPaged':
          return {'data': []};
        default:
          throw UnsupportedError(call.method);
      }
    });

    await _openAttachSheet(tester);
    expect(find.text('Gallery'), findsOneWidget);
    expect(find.text('Library'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
    expect(find.byType(GridView), findsOneWidget);

    await tester.tap(find.text('Videos'));
    await tester.pumpAndSettle();
    expect(requests, [RequestType.common.value, RequestType.video.value]);
    expect(find.text('Library'), findsOneWidget);
    expect(find.byType(GridView), findsOneWidget);
  });

  testWidgets('the file picker still uploads when photo access is denied',
      (tester) async {
    _mockPhotoManager(
        tester,
        (call) => switch (call.method) {
              'requestPermissionExtend' => PermissionState.denied.index,
              _ => throw UnsupportedError(call.method),
            });
    final picker = _FilePicker();
    final originalPicker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = originalPicker);

    final store = await _openAttachSheet(tester);
    expect(find.text('Allow access to your photos'), findsOneWidget);
    expect(find.text('Open Settings'), findsOneWidget);

    await tester.tap(find.text('Upload files'));
    await tester.pumpAndSettle();

    expect(picker.requestType, FileType.any);
    expect(store.replyId, 'quoted-message');
    final attachment = store.items.single;
    expect(attachment.kind, MsgKind.file);
    expect(attachment.data,
        {'path': picker.file.path, 'name': 'notes.txt', 'size': 42});
    expect(find.text('Gallery'), findsNothing);
  });
}

void _mockPhotoManager(
    WidgetTester tester, Object? Function(MethodCall) handle) {
  const channel = MethodChannel('com.fluttercandies/photo_manager');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async => handle(call));
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

Future<_AttachmentStore> _openAttachSheet(WidgetTester tester) async {
  final store = _AttachmentStore();
  final ai = _AttachmentConfig();
  final chat =
      Chat(id: 'chat', persona: Persona(name: 'Test', prompt: '', color: 0));
  addTearDown(store.dispose);
  addTearDown(ai.dispose);
  await tester.pumpWidget(
    StoreScope(
      store: store,
      child: AiScope(
        config: ai,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(builder: (context) {
            return Scaffold(
              body: TextButton(
                onPressed: () => showAttachSheet(context,
                    chat: chat, replyId: 'quoted-message'),
                child: const Text('Open attachments'),
              ),
            );
          }),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open attachments'));
  await tester.pumpAndSettle();
  return store;
}

class _AttachmentConfig extends ChangeNotifier implements AiConfig {
  @override
  final AiSettings settings = defaultAiSettings();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AttachmentStore extends ChangeNotifier implements Store {
  String? replyId;
  List<({MsgKind kind, Map<String, dynamic> data, String text})> items = [];

  @override
  List<ChainNode> chainFor(Chat chat) => const [];

  @override
  void sendBatch(Chat chat,
      List<({MsgKind kind, Map<String, dynamic> data, String text})> items,
      {String? reply}) {
    this.items = items;
    replyId = reply;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FilePicker extends FilePickerPlatform {
  final file = _PickedFile();
  FileType? requestType;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    requestType = type;
    return [file];
  }
}

final class _PickedFile extends PlatformFile {
  @override
  final name = 'notes.txt';

  @override
  final uri = Uri.parse('file:///picked/notes.txt');

  @override
  Future<int> length() async => 42;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
