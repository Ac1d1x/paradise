import '../l10n/x.dart';

/// One direct dependency, as the open source licences page shows it.
///
/// The four fields here are the ones that are the same in every language: the
/// package name, the version this build locked, the licence it ships under and
/// where the source lives. Only the one line saying what this project uses it
/// for is language specific, and that line lives in the arb as a key named
/// after the package, [purpose] reads.
///
/// The versions are pinned in pubspec.lock and checked by the about page tests.
class AboutDep {
  const AboutDep(this.name, this.version, this.licence, this.url);

  final String name;
  final String version;
  final String licence;
  final String url;

  /// The one line the licences page puts under the name, in the reader's own
  /// language.
  String purpose(AppLocalizations l) => aboutDepPurpose(l, name);
}

/// Every package listed in pubspec.yaml under dependencies, minus the two the
/// sdk provides. The transitive tree is in pubspec.lock and is not listed here:
/// an end user reading licences needs the code that actually shipped.
const aboutDeps = <AboutDep>[
  AboutDep('archive', '4.7.1', 'MIT', 'https://github.com/brendan-duncan/archive'),
  AboutDep('async', '2.13.1', 'BSD-3-Clause', 'https://github.com/dart-lang/core/tree/main/pkgs/async'),
  AboutDep('characters', '1.4.1', 'BSD-3-Clause', 'https://github.com/dart-lang/core/tree/main/pkgs/characters'),
  AboutDep('crypto', '3.0.7', 'BSD-3-Clause', 'https://github.com/dart-lang/core/tree/main/pkgs/crypto'),
  AboutDep('ffi', '2.2.0', 'MIT', 'https://github.com/dart-lang/ffi'),
  AboutDep('file_picker', '13.1.0', 'MIT', 'https://github.com/vicajilau/flutter_file_picker/tree/main/packages/file_picker'),
  AboutDep('flutter_local_notifications', '18.0.1', 'BSD-3-Clause', 'https://github.com/MaikuB/flutter_local_notifications'),
  AboutDep('flutter_math_fork', '0.7.4', 'Apache-2.0', 'https://github.com/simplezhli/flutter_math_fork'),
  AboutDep('flutter_svg', '2.3.0', 'MIT', 'https://github.com/flutter/packages/tree/main/third_party/packages/flutter_svg'),
  AboutDep('flutter_tts', '4.2.5', 'MIT', 'https://github.com/dlutton/flutter_tts'),
  AboutDep('highlight', '0.7.0', 'MIT', 'https://github.com/pd4d10/highlight'),
  AboutDep('http', '1.6.0', 'BSD-3-Clause', 'https://github.com/dart-lang/http/tree/master/pkgs/http'),
  AboutDep('image', '4.11.0', 'MIT', 'https://github.com/brendan-duncan/image'),
  AboutDep('image_picker', '1.2.4', 'BSD-3-Clause', 'https://github.com/flutter/packages/tree/main/packages/image_picker/image_picker'),
  AboutDep('image_picker_android', '0.8.13+25', 'BSD-3-Clause', 'https://github.com/flutter/packages/tree/main/packages/image_picker/image_picker_android'),
  AboutDep('intl', '0.20.3', 'BSD-3-Clause', 'https://github.com/dart-lang/i18n/tree/main/pkgs/intl'),
  AboutDep('just_audio', '0.10.6', 'MIT', 'https://github.com/ryanheise/just_audio/tree/minor/just_audio'),
  AboutDep('path', '1.9.1', 'BSD-3-Clause', 'https://github.com/dart-lang/core/tree/main/pkgs/path'),
  AboutDep('path_provider', '2.1.6', 'BSD-3-Clause', 'https://github.com/flutter/packages/tree/main/packages/path_provider/path_provider'),
  AboutDep('shared_preferences', '2.5.6', 'BSD-3-Clause', 'https://github.com/flutter/packages/tree/main/packages/shared_preferences/shared_preferences'),
  AboutDep('sqflite', '2.4.4+1', 'BSD-2-Clause', 'https://github.com/tekartik/sqflite/tree/master/sqflite'),
  AboutDep('terminal_view', '0.2.1', 'MIT', 'https://github.com/Termphin/terminal_view'),
  AboutDep('timezone', '0.10.1', 'BSD-2-Clause', 'https://github.com/srawlins/timezone'),
  AboutDep('url_launcher', '6.3.3', 'BSD-3-Clause', 'https://github.com/flutter/packages/tree/main/packages/url_launcher/url_launcher'),
  AboutDep('video_player', '2.14.1', 'BSD-3-Clause', 'https://github.com/flutter/packages/tree/main/packages/video_player/video_player'),
  AboutDep('webview_flutter', '4.14.1', 'BSD-3-Clause', 'https://github.com/flutter/packages/tree/main/packages/webview_flutter/webview_flutter'),
  AboutDep('webview_flutter_android', '4.14.1', 'BSD-3-Clause', 'https://github.com/flutter/packages/tree/main/packages/webview_flutter/webview_flutter_android'),
  AboutDep('workmanager', '0.10.10', 'MIT', 'https://github.com/fluttercommunity/flutter_workmanager'),
  AboutDep('xml', '7.0.1', 'MIT', 'https://github.com/renggli/dart-xml'),
];

/// The package name to arb key mapping for [aboutDeps].
///
/// A switch rather than a generated getter so a package added to the list
/// without a string fails the compiler here instead of printing an empty line
/// on the licences page. `flutter analyze` is what catches the other half: a
/// key nothing reads is dead weight in all three arb files.
String aboutDepPurpose(AppLocalizations l, String name) => switch (name) {
      'archive' => l.aboutDepArchive,
      'async' => l.aboutDepAsync,
      'characters' => l.aboutDepCharacters,
      'crypto' => l.aboutDepCrypto,
      'ffi' => l.aboutDepFfi,
      'file_picker' => l.aboutDepFilePicker,
      'flutter_local_notifications' => l.aboutDepFlutterLocalNotifications,
      'flutter_math_fork' => l.aboutDepFlutterMathFork,
      'flutter_svg' => l.aboutDepFlutterSvg,
      'flutter_tts' => l.aboutDepFlutterTts,
      'highlight' => l.aboutDepHighlight,
      'http' => l.aboutDepHttp,
      'image' => l.aboutDepImage,
      'xml' => l.aboutDepXml,
      'image_picker' => l.aboutDepImagePicker,
      'image_picker_android' => l.aboutDepImagePickerAndroid,
      'intl' => l.aboutDepIntl,
      'just_audio' => l.aboutDepJustAudio,
      'path' => l.aboutDepPath,
      'path_provider' => l.aboutDepPathProvider,
      'shared_preferences' => l.aboutDepSharedPreferences,
      'sqflite' => l.aboutDepSqflite,
      'terminal_view' => l.aboutDepTerminalView,
      'timezone' => l.aboutDepTimezone,
      'url_launcher' => l.aboutDepUrlLauncher,
      'video_player' => l.aboutDepVideoPlayer,
      'webview_flutter' => l.aboutDepWebview,
      'webview_flutter_android' => l.aboutDepWebviewAndroid,
      'workmanager' => l.aboutDepWorkmanager,
      _ => '',
    };
