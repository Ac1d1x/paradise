import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:paradise/core/ui_kit.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/l10n/x.dart';
import 'package:paradise/ui/ai_model_picker.dart';
import 'package:paradise/ui/attach_sheet.dart';
import 'package:path/path.dart' as paths;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'fake_paths.dart';

void main() {
  testWidgets('system picker media can be removed and sent with one caption',
      (tester) async {
    final removed = _media('remove.jpg');
    final video = _media('clip.MP4');
    final photo = _media('keep.png');
    final picker = _installImagePicker([removed, video, photo]);
    final store = await _openAttachSheet(tester,
        caps: const ModelCaps(vision: true, video: true));
    expect(picker.mediaOptions, isNull);
    expect(picker.useAndroidPhotoPicker, isFalse);
    expect(find.byType(GridView), findsNothing);

    await tester.tap(find.text('Gallery'));
    await tester.pumpAndSettle();
    expect(picker.useAndroidPhotoPicker, isTrue);
    expect(picker.mediaOptions?.allowMultiple, isTrue);
    expect(picker.mediaOptions?.limit, 10);
    expect(picker.mediaOptions?.imageOptions.maxWidth, 1568);
    expect(picker.mediaOptions?.imageOptions.maxHeight, 1568);
    expect(picker.mediaOptions?.imageOptions.imageQuality, 92);
    expect(picker.mediaOptions?.imageOptions.requestFullMetadata, isFalse);
    expect(picker.multiImageOptions, isNull);
    expect(find.text('3 selected'), findsOneWidget);
    expect(find.text(video.name), findsOneWidget);
    expect(store.items, isEmpty);

    await tester.tap(find.descendant(
        of: find.byKey(ValueKey(removed.path)), matching: _glyph(Ic.close)));
    await tester.pumpAndSettle();
    expect(find.text(removed.name), findsNothing);
    expect(find.text('2 selected'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'Batch caption');
    await tester.tap(_glyph(Ic.send));
    await tester.pumpAndSettle();

    expect(store.replyId, 'quoted-message');
    expect(
        store.items.map((item) => item.kind), [MsgKind.video, MsgKind.photo]);
    expect(store.items.map((item) => item.text), ['Batch caption', '']);
    expect(store.items.first.data,
        {'path': video.path, 'name': video.name, 'size': 42, 'duration': 0});
    expect(find.text('Gallery'), findsNothing);
  });

  testWidgets(
      'vision-only models use the image picker and share the cap with the camera',
      (tester) async {
    final cameraPhoto = _media('camera.jpg');
    final picker = _installImagePicker([
      _media('not-supported.mp4'),
      for (var index = 0; index < 12; index++) _media('photo-$index.jpg'),
    ], captured: cameraPhoto);
    final store =
        await _openAttachSheet(tester, caps: const ModelCaps(vision: true));

    await tester.tap(find.text('Camera'));
    await tester.pumpAndSettle();
    expect(picker.imageSource, ImageSource.camera);
    expect(picker.cameraOptions?.imageQuality, 92);
    expect(find.text(cameraPhoto.name), findsOneWidget);

    await tester.tap(find.text('Gallery'));
    await tester.pumpAndSettle();
    expect(picker.useAndroidPhotoPicker, isTrue);
    expect(picker.mediaOptions, isNull);
    expect(picker.multiImageOptions?.limit, 9);
    expect(find.text('10 selected'), findsOneWidget);
    expect(find.textContaining('does not accept videos'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    await tester.tap(_glyph(Ic.send));
    await tester.pumpAndSettle();
    expect(store.items, hasLength(10));
    expect(store.items.every((item) => item.kind == MsgKind.photo), isTrue);
    expect(store.items.first.data['path'], cameraPhoto.path);
  });

  testWidgets(
      'file picker accepts a document and rejects media for a text-only model',
      (tester) async {
    final document = _PickedFile('notes.txt');
    final picker = _FilePicker(
        [_PickedFile('clip.mov'), _PickedFile('photo.webp'), document]);
    final originalPicker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = originalPicker);

    final store = await _openAttachSheet(tester);
    await tester.tap(find.text('Upload files'));
    await tester.pumpAndSettle();
    expect(picker.requestType, FileType.any);
    expect(find.text(document.name), findsOneWidget);
    expect(find.text('clip.mov'), findsNothing);
    expect(find.text('photo.webp'), findsNothing);
    expect(store.items, isEmpty);

    await tester.tap(_glyph(Ic.send));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(store.replyId, 'quoted-message');
    final attachment = store.items.single;
    expect(attachment.kind, MsgKind.file);
    expect(attachment.data,
        {'path': document.path, 'name': document.name, 'size': 42});
    expect(find.text('Gallery'), findsNothing);
  });
}

Finder _glyph(Ic icon) =>
    find.byWidgetPredicate((widget) => widget is TgIcon && widget.ic == icon);

XFile _media(String name) =>
    XFile.fromData(Uint8List(42), path: paths.join('picked', name), name: name);

_ImagePicker _installImagePicker(List<XFile> files, {XFile? captured}) {
  final original = ImagePickerPlatform.instance;
  final picker = _ImagePicker(files, captured);
  ImagePickerPlatform.instance = picker;
  addTearDown(() => ImagePickerPlatform.instance = original);
  return picker;
}

Future<_AttachmentStore> _openAttachSheet(WidgetTester tester,
    {ModelCaps caps = const ModelCaps()}) async {
  final originalPaths = PathProviderPlatform.instance;
  PathProviderPlatform.instance = FakePathProvider(paths.absolute('app-fixture'));
  addTearDown(() => PathProviderPlatform.instance = originalPaths);
  final store = _AttachmentStore();
  final ai = _AttachmentConfig(caps);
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
  _AttachmentConfig(ModelCaps caps)
      : settings = defaultAiSettings().copyWith(providers: [
          Provider.defaults(id: 'fixture', name: 'Fixture', models: [
            emptyModel('fixture-model')
                .copyWith(vision: caps.vision, video: caps.video),
          ]),
        ]);

  @override
  final AiSettings settings;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AttachmentStore extends ChangeNotifier implements Store {
  String? replyId;
  List<({MsgKind kind, Map<String, dynamic> data, String text})> items = [];

  @override
  List<ChainNode> chainFor(Chat chat) => const [
        ChainNode(
            id: 'fixture-node',
            providerId: 'fixture',
            modelId: 'fixture-model'),
      ];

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

class _ImagePicker extends ImagePickerAndroid {
  _ImagePicker(this.files, this.captured);

  final List<XFile> files;
  final XFile? captured;
  MediaOptions? mediaOptions;
  MultiImagePickerOptions? multiImageOptions;
  ImageSource? imageSource;
  ImagePickerOptions? cameraOptions;

  @override
  Future<List<XFile>> getMedia({required MediaOptions options}) async {
    mediaOptions = options;
    return files;
  }

  @override
  Future<List<XFile>> getMultiImageWithOptions(
      {MultiImagePickerOptions options =
          const MultiImagePickerOptions()}) async {
    multiImageOptions = options;
    return files;
  }

  @override
  Future<XFile?> getImageFromSource(
      {required ImageSource source,
      ImagePickerOptions options = const ImagePickerOptions()}) async {
    imageSource = source;
    cameraOptions = options;
    return captured;
  }
}

class _FilePicker extends FilePickerPlatform {
  _FilePicker(this.files);

  final List<PlatformFile> files;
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
    return files;
  }
}

final class _PickedFile extends PlatformFile {
  _PickedFile(this.name);

  @override
  final String name;

  @override
  Uri get uri => Uri.file(paths.absolute('picked', name));

  @override
  Future<int> length() async => 42;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
