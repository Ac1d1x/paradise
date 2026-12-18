// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'l10n.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get tavernImport => 'Import character card';

  @override
  String get tavernImportFailed =>
      'Unable to import this character card. Check the file format.';

  @override
  String tavernImportPreviewEntries(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count world-book entries',
      one: '1 world-book entry',
      zero: 'No world-book entries',
    );
    return '$_temp0';
  }

  @override
  String get personaAdvancedHeader => 'Advanced settings and abilities';

  @override
  String get cardAdvancedInjection => 'Advanced injection options';

  @override
  String get tavernExport => 'Export character card';

  @override
  String get tavernExportPng => 'PNG character card';

  @override
  String get tavernExportJson => 'JSON character card';

  @override
  String get personaExamplesHeader => 'Example dialogue';

  @override
  String get personaExamplesHint =>
      'One speaker per line, for example User: Hello';

  @override
  String get appTitle => 'Paradise';

  @override
  String get actionOk => 'OK';

  @override
  String get actionCancel => 'Cancel';

  @override
  String get actionClear => 'Clear';

  @override
  String get actionDelete => 'Delete';

  @override
  String get actionDone => 'Done';

  @override
  String get actionSave => 'Save';

  @override
  String get actionRetry => 'Retry';

  @override
  String get actionCopy => 'Copy';

  @override
  String get actionAdd => 'Add';

  @override
  String get actionRemove => 'Remove';

  @override
  String get actionDiscard => 'Discard';

  @override
  String get accountTitle => 'Edit Profile';

  @override
  String get accountNameHeader => 'Your name';

  @override
  String get accountNameFooter =>
      'Enter your name and add an optional profile photo. Personas in the list below keep their own names.';

  @override
  String get accountNameHint => 'Name';

  @override
  String get accountBioHeader => 'Your bio';

  @override
  String get accountBioFooter =>
      'You can add a few lines about yourself. Characters may read it to get to know you.';

  @override
  String get accountBioHint => 'Bio';

  @override
  String get accountPhotoFooter =>
      'Hold the avatar above to remove the photo quickly.';

  @override
  String get accountSetNewPhoto => 'Set New Photo';

  @override
  String get accountSetPhoto => 'Set Profile Photo';

  @override
  String get accountRemovePhoto => 'Remove Photo';

  @override
  String get accountRemovePhotoTitle => 'Remove photo';

  @override
  String get accountRemovePhotoMessage =>
      'Are you sure you want to remove your profile photo?';

  @override
  String get accountPhotoRemoved => 'Photo removed';

  @override
  String get accountPhotoActionSet => 'Set Photo';

  @override
  String get accountPhotoActionChange => 'Change Photo';

  @override
  String get accountOnlineFallback => 'online';

  @override
  String get accountNameEmptyPreview => 'Your name';

  @override
  String get accountNameRequired => 'Name cannot be empty';

  @override
  String get accountDiscardTitle => 'Discard changes?';

  @override
  String get accountDiscardMessage =>
      'You have unsaved changes to your profile.';

  @override
  String get galleryUnavailable => 'Gallery is not available';

  @override
  String get actionEdit => 'Edit';

  @override
  String get aiTabProviders => 'Providers';

  @override
  String get aiTitle => 'AI Configuration';

  @override
  String get aiAddProvider => 'Add provider';

  @override
  String get aiNodeReasoning => 'Reasoning effort';

  @override
  String get aiNetTimeouts => 'Timeouts (ms)';

  @override
  String get aiDiagTitle => 'Request log';

  @override
  String get aiDiagRecord => 'Record requests';

  @override
  String get aiDiagEmpty => 'No requests recorded';

  @override
  String get aiDiagCopyAll => 'Copy all';

  @override
  String get aiDiagCopied => 'Request log copied';

  @override
  String get aiCompactionHeader => 'Context compaction';

  @override
  String get aiCompactionAdvanced => 'Advanced compaction settings';

  @override
  String get aiCompactionAdvancedSub =>
      'Trigger threshold, summary length, and reasoning effort';

  @override
  String get aiNetworkAdvanced => 'Network and diagnostics (advanced)';

  @override
  String get aiNetworkAdvancedSub =>
      'Retries, timeouts, headers, and request logs';

  @override
  String get aiCompactionToggle => 'Compact long conversations';

  @override
  String get aiSummaryModel => 'Summary model';

  @override
  String get aiSummaryLength => 'Summary length';

  @override
  String get aiCompactTestTitle => 'Compaction test';

  @override
  String get aiCompactTestChats => 'Pick a chat';

  @override
  String get aiCompactTestFooter =>
      'Summarizes the chat now, the same way a reply would, and writes the checkpoint the next reply would use. It costs one request to the summary model.';

  @override
  String get aiCompactTestNoChats => 'No chats yet';

  @override
  String get aiCompactTestCompacted => 'compacted';

  @override
  String get aiCompactTestReport => 'Run';

  @override
  String get aiCompactTestReportFooter =>
      'The summary is what the model is told the earlier conversation was. The budget is cut at a sentence boundary when the model runs past it.';

  @override
  String get aiCompactTestBefore => 'Before';

  @override
  String get aiCompactTestAfter => 'After';

  @override
  String get aiCompactTestSummary => 'Summary';

  @override
  String aiCompactTestTarget(String chars) {
    return 'Budget $chars';
  }

  @override
  String get aiCompactTestFolded => 'Messages';

  @override
  String get aiCompactTestKeptNote => 'Summarized, then kept verbatim';

  @override
  String get aiCompactTestModel => 'Summary model';

  @override
  String aiCompactTestWindow(String window) {
    return 'Context window $window';
  }

  @override
  String get aiCompactTestDuration => 'Took';

  @override
  String get aiCompactTestTrigger => 'Over the 75% threshold';

  @override
  String get aiCompactTestFired => 'already due';

  @override
  String get aiCompactTestIdle => 'under the threshold';

  @override
  String aiCompactTestFailed(String reason) {
    return 'Failed: $reason';
  }

  @override
  String get aiCompactTestClear => 'Clear this checkpoint';

  @override
  String get aiCompactTestClearFooter =>
      'Drops the summary so the next run starts from the full transcript again.';

  @override
  String get aiSummaryModelPickerTitle => 'Model used for summaries';

  @override
  String get aiSamplingHeader => 'Sampling';

  @override
  String get aiSamplingFooter => 'No model details are ever shown in the chat.';

  @override
  String get aiTemperature => 'Temperature';

  @override
  String get aiTempDeterministic => 'Deterministic';

  @override
  String get aiTempFocused => 'Focused';

  @override
  String get aiTempBalanced => 'Balanced';

  @override
  String get aiTempLoose => 'Loose';

  @override
  String get aiMaxOutput => 'Max output';

  @override
  String get aiModelDefault => 'Model default';

  @override
  String get aiUseCatalogDefault => 'Use the catalog default';

  @override
  String get aiSummaryNoNodes => 'The model pool is empty';

  @override
  String get aiSummaryNoKey => 'No API key configured';

  @override
  String get aiTokensUnknown => 'unknown';

  @override
  String get tabChats => 'Chats';

  @override
  String get tabSettings => 'Settings';

  @override
  String get tabProfile => 'Profile';

  @override
  String get chatsTitle => 'Chats';

  @override
  String get chatsSearchHint => 'Search';

  @override
  String get chatsEmptyTitle => 'No chats yet';

  @override
  String get chatsEmptySub => 'Create a persona to start a conversation.';

  @override
  String get chatsNewPersona => 'New Persona';

  @override
  String get chatsMenuReadAll => 'Read All';

  @override
  String get chatsRowTyping => 'typing';

  @override
  String get chatsRowDraft => 'Draft: ';

  @override
  String get chatsRowEmpty => 'No messages yet';

  @override
  String get chatsRowYou => 'You: ';

  @override
  String get menuPin => 'Pin';

  @override
  String get menuUnpin => 'Unpin';

  @override
  String get menuMute => 'Mute';

  @override
  String get menuUnmute => 'Unmute';

  @override
  String get menuMarkAsRead => 'Mark as Read';

  @override
  String get menuClearHistory => 'Clear History';

  @override
  String get menuDeleteChat => 'Delete Chat';

  @override
  String get dialogClearHistoryTitle => 'Clear history';

  @override
  String dialogClearHistoryMessage(String personaName) {
    return 'Delete all messages in $personaName?';
  }

  @override
  String get dialogDeleteChatTitle => 'Delete chat';

  @override
  String dialogDeleteChatMessage(String personaName) {
    return 'This removes $personaName and its history.';
  }

  @override
  String get chatEmptyPill => 'No messages here yet...';

  @override
  String get chatSearchHint => 'Search messages';

  @override
  String get chatSearchNoResults => 'No results';

  @override
  String chatSearchCount(int index, int total) {
    return '$index of $total';
  }

  @override
  String get chatSearchModeChat => 'Chat';

  @override
  String get chatSearchModeList => 'List';

  @override
  String get chatStatusTyping => 'typing';

  @override
  String get chatStatusBot => 'bot';

  @override
  String get chatMenuReply => 'Reply';

  @override
  String get chatMenuCopy => 'Copy';

  @override
  String get chatMenuRegenerate => 'Regenerate';

  @override
  String get chatMenuDelete => 'Delete';

  @override
  String get toastMessageCopied => 'Message copied';

  @override
  String get headerMenuSearch => 'Search';

  @override
  String get headerMenuViewProfile => 'View Profile';

  @override
  String get headerMenuEditPersona => 'Edit Persona';

  @override
  String get headerMenuMutedSub => 'Notifications are off';

  @override
  String get headerMenuLockPersona => 'Lock My Persona';

  @override
  String get headerMenuClearHistory => 'Clear History';

  @override
  String get headerMenuDeleteChat => 'Delete Chat';

  @override
  String get dialogClearHistoryHereTitle => 'Clear history';

  @override
  String get dialogClearHistoryHereMessage =>
      'Delete all messages in this chat?';

  @override
  String get dialogDeleteChatHereTitle => 'Delete chat';

  @override
  String get lockSheetTitle => 'Lock my persona';

  @override
  String get lockSheetSub => 'This chat always answers as the card you pick.';

  @override
  String get lockSheetUnnamed => 'Unnamed';

  @override
  String get lockSheetNone => 'No lock';

  @override
  String get lockSheetNoneSub => 'Use the card selected in My Account';

  @override
  String get lockSheetEmpty => 'No persona card yet. Make one in My Account.';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsAccount => 'My Account';

  @override
  String get settingsAccountSub => 'Name and bio';

  @override
  String get settingsAi => 'AI';

  @override
  String get settingsAiSubNone => 'No model in the pool';

  @override
  String get settingsAppearance => 'Chat Appearance';

  @override
  String get settingsAppearanceSub => 'Night mode, text size, corners';

  @override
  String get settingsNotifications => 'Notifications';

  @override
  String get settingsVibrationOn => 'Vibration on';

  @override
  String get settingsVibrationOff => 'Vibration off';

  @override
  String get settingsData => 'Data and Storage';

  @override
  String settingsDataSub(int chats, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      chats,
      locale: localeName,
      other: '$chats chats',
      one: '1 chat',
    );
    return '$_temp0 · $size of media';
  }

  @override
  String get settingsAbout => 'About';

  @override
  String get aboutLinkFailed => 'Could not open the link';

  @override
  String settingsAboutSub(String version) {
    return 'Version $version';
  }

  @override
  String get aboutSourceCode => 'Source code';

  @override
  String get aboutCommunity => 'Community';

  @override
  String get aboutQqGroup => 'QQ group';

  @override
  String get aboutAcknowledgements => 'Acknowledgements';

  @override
  String get aboutThanksKelivo => 'ToolCall reference';

  @override
  String get aboutThanksSillyTavern => 'Persona card reference';

  @override
  String get aboutLicenses => 'Open source licenses';

  @override
  String get aboutLicensesSub =>
      'These are the packages this app ships, each under its own licence. The full text sits in its repository.';

  @override
  String get aboutDepArchive => 'Zipping workspaces and backups';

  @override
  String get aboutDepAsync => 'Combining workspace event streams';

  @override
  String get aboutDepCharacters => 'Grapheme clusters for text measurement';

  @override
  String get aboutDepCrypto =>
      'Verifying downloads and backup attachments, and signing S3 requests';

  @override
  String get aboutDepFfi =>
      'Allocating native memory for on-device embedding inference';

  @override
  String get aboutDepFilePicker => 'Picking documents and audio files';

  @override
  String get aboutDepFlutterLocalNotifications => 'Local notifications';

  @override
  String get aboutDepFlutterMathFork => 'Rendering LaTeX inside a bubble';

  @override
  String get aboutDepFlutterSvg => 'Provider logos and vector icons';

  @override
  String get aboutDepFlutterTts =>
      'Speaking chat messages with the system voice';

  @override
  String get aboutDepHighlight => 'The grammar data behind the code preview';

  @override
  String get aboutDepHttp => 'OpenAI compatible endpoints';

  @override
  String get aboutDepImage => 'Resizing and encoding image attachments';

  @override
  String get aboutDepXml => 'Reading text from Office documents and EPUB books';

  @override
  String get aboutDepImagePicker =>
      'Taking photos and choosing media attachments';

  @override
  String get aboutDepImagePickerAndroid =>
      'Choosing attachments with Android\'s system Photo Picker';

  @override
  String get aboutDepIntl => 'Date and number formatting';

  @override
  String get aboutDepJustAudio => 'Playing speech from a remote voice provider';

  @override
  String get aboutDepPath => 'Path arithmetic in the workspace sandbox';

  @override
  String get aboutDepPathProvider => 'App directory for stickers and exports';

  @override
  String get aboutDepSharedPreferences => 'Settings and chat storage';

  @override
  String get aboutDepSqflite => 'Message history and per chat paging';

  @override
  String get aboutDepTerminalView =>
      'The VT100 parser and renderer behind the workspace terminal, a vendored fork';

  @override
  String get aboutDepTimezone => 'Timezone data for scheduled messages';

  @override
  String get aboutDepUrlLauncher => 'Opening the links on this page';

  @override
  String get aboutDepVideoPlayer => 'Video playback in chat bubbles';

  @override
  String get aboutDepWebview =>
      'Rendering offline HTML chat cards and file previews';

  @override
  String get aboutDepWebviewAndroid =>
      'Keeping Android WebView previews offline';

  @override
  String get aboutDepWorkmanager =>
      'Background delivery when the app is killed';

  @override
  String get aboutContributors => 'Contributors';

  @override
  String aboutContributions(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n contributions',
      one: '1 contribution',
    );
    return '$_temp0';
  }

  @override
  String get aboutContributorsFailed =>
      'Couldn\'t load the list. Tap to retry.';

  @override
  String get settingsContributorsThanks => 'Thanks to all contributors';

  @override
  String get previewSampleIncoming => 'Good morning! How can I help today?';

  @override
  String get previewSampleOutgoing => 'Explain how transformers work';

  @override
  String get settingsLanguage => 'Language';

  @override
  String get settingsLanguageSystem => 'System default';

  @override
  String get languageEnglish => 'English';

  @override
  String get languageChineseSimplified => '简体中文';

  @override
  String get languageChineseTraditional => '繁體中文';

  @override
  String get appearanceTheme => 'Theme';

  @override
  String get wallpaperHeader => 'Chat Wallpaper';

  @override
  String get wallpaperRow => 'Wallpaper';

  @override
  String get wallpaperDefault => 'Default';

  @override
  String get wallpaperChoose => 'Choose photo';

  @override
  String get wallpaperNone => 'Plain gradient';

  @override
  String get wallpaperFollowGlobal => 'Follow global';

  @override
  String get wallpaperBlur => 'Blur wallpaper';

  @override
  String get wallpaperBlurSub => 'Keeps the bubbles readable over a photo';

  @override
  String get wallpaperColorHeader => 'Accent from wallpaper';

  @override
  String get wallpaperColorFooter =>
      'Pick a colour to recolour the accent and your own bubbles.';

  @override
  String get wallpaperNoColors => 'This photo has no colour to take';

  @override
  String get wallpaperBubbleGrad => 'Bubble gradient';

  @override
  String get wallpaperBubbleGradSubtle => 'Subtle';

  @override
  String get wallpaperBubbleGradMedium => 'Medium';

  @override
  String get wallpaperBubbleGradStrong => 'Strong';

  @override
  String get wallpaperBubbleGradSub =>
      'How far your own bubbles fade from top to bottom.';

  @override
  String get wallpaperChatTitle => 'Wallpaper of this chat';

  @override
  String get appearanceNightMode => 'Night Mode';

  @override
  String get appearancePreview => 'Message Preview';

  @override
  String get appearanceTextSize => 'Message Text Size';

  @override
  String get appearanceSize => 'Size';

  @override
  String get appearanceCorners => 'Message Corners';

  @override
  String get appearanceRadius => 'Radius';

  @override
  String get appearanceReset => 'Reset to Default';

  @override
  String get notifAlerts => 'Alerts';

  @override
  String get notifVibrate => 'Vibrate on Reply';

  @override
  String get notifVibrateSub => 'A light tap when an answer arrives';

  @override
  String get notifCountMuted => 'Count Muted Chats';

  @override
  String get notifCountMutedSub => 'Include them in the tab badge';

  @override
  String get notifFooter =>
      'Each chat can also be muted from its menu or profile.';

  @override
  String get dataUsage => 'Usage';

  @override
  String get dataChats => 'Chats';

  @override
  String get dataMessages => 'Messages';

  @override
  String get dataMedia => 'Media and Files';

  @override
  String get dataClear => 'Clear';

  @override
  String get dataClearSearch => 'Clear Search History';

  @override
  String get dataClearMedia => 'Clear Media and Files';

  @override
  String get dataClearMediaTitle => 'Clear media';

  @override
  String get dataClearMediaMessage =>
      'Photos, files and music are removed from every chat.';

  @override
  String get dataClearAll => 'Clear All Chats';

  @override
  String get dataClearAllTitle => 'Clear all chats';

  @override
  String get dataClearAllMessage =>
      'This deletes every message in every chat. Personas stay.';

  @override
  String get dataBackup => 'Backup';

  @override
  String get dataBackupExportSub =>
      'Chats, personas, world books, skills, stickers, memory and settings';

  @override
  String get dataBackupImportSub => 'From a file you exported before';

  @override
  String dataBackupRestored(int chats, int messages) {
    String _temp0 = intl.Intl.pluralLogic(
      chats,
      locale: localeName,
      other: '$chats conversations',
      one: '1 conversation',
    );
    return '$_temp0 and $messages messages';
  }

  @override
  String get dataBackupNothing => 'There was nothing in that file to restore';

  @override
  String get dataBackupSaved => 'Backup saved';

  @override
  String get dataBackupSaveFailed => 'Could not save the file';

  @override
  String get dayToday => 'Today';

  @override
  String get dayYesterday => 'Yesterday';

  @override
  String get emojiNothingFound => 'Nothing found';

  @override
  String get personaDiscardExisting =>
      'Your edits to this persona will be lost.';

  @override
  String get personaDiscardNew => 'This persona has not been created yet.';

  @override
  String get personaNameHeader => 'Name';

  @override
  String get personaNameHint => 'Persona name';

  @override
  String get personaAboutHeader => 'About';

  @override
  String get personaAboutFooter =>
      'A short line shown on the profile. It is not sent to the model.';

  @override
  String get personaInstructionsHeader => 'Instructions';

  @override
  String get personaInstructionsFooter =>
      'This becomes the system prompt of every request in this chat.';

  @override
  String get personaInstructionsHint => 'How should the AI behave?';

  @override
  String get personaGreetingHeader => 'Greeting';

  @override
  String get personaGreetingFooter =>
      'Optional. Sent as the first message when the chat opens.';

  @override
  String get personaGreetingHint => 'First message from the persona';

  @override
  String get personaSave => 'Save Changes';

  @override
  String get personaCreate => 'Create Persona';

  @override
  String get personaTemplatesHeader => 'Start from a template';

  @override
  String get personaAppearanceHeader => 'Appearance';

  @override
  String get personaAppearanceFooterPhoto =>
      'A photo replaces the emoji everywhere the avatar is shown.';

  @override
  String get personaAppearanceFooterColor =>
      'The colour is used for the avatar and the profile cover.';

  @override
  String get personaPhotoTitle => 'Photo';

  @override
  String get personaPhotoTitleEmpty => 'Profile photo';

  @override
  String get personaPhotoSubFull => 'Tap to change, hold to remove';

  @override
  String get personaPhotoSubEmpty =>
      'Add a photo, or leave it on the colour below';

  @override
  String get personaChoose => 'Choose';

  @override
  String get personaModelForThis => 'Model for this persona';

  @override
  String get personaModelGlobal => 'Global';

  @override
  String get personaModelGlobalSub => 'Follow the global model pool';

  @override
  String get personaModelFooterOverride =>
      'Off means a failure on this model ends the reply instead of falling back to the global model pool.';

  @override
  String get personaModelFooterGlobal =>
      'Global follows the weighted model pool in Settings > AI. Pick a model to pin this persona to it.';

  @override
  String get personaModelGlobalChain => 'Global model pool';

  @override
  String get personaModelOnlyThis => 'this persona only';

  @override
  String get personaModelFollowsSettings => 'Follows Settings > AI';

  @override
  String get personaModelChange => 'Change';

  @override
  String get personaModelFallback => 'Fall back to the global model pool';

  @override
  String get personaModelUseGlobal => 'Use global model pool';

  @override
  String get presetAssistantBio => 'A calm all round helper';

  @override
  String get presetCoderBio => 'Reads stack traces for fun';

  @override
  String get presetTranslatorBio => 'English and Chinese both ways';

  @override
  String get presetWriterBio => 'Tightens every sentence';

  @override
  String get presetTutorBio => 'Explains it like a friend';

  @override
  String get codeGeneric => 'code';

  @override
  String get toastCodeCopied => 'Code copied';

  @override
  String get searchFilterAll => 'All';

  @override
  String get searchRecent => 'Recent';

  @override
  String get searchPeople => 'People';

  @override
  String get searchNoResultsTitle => 'No Results';

  @override
  String get searchEmptyBody => 'Nothing of this kind has been shared yet.';

  @override
  String searchNoResultsBody(String query) {
    return 'There were no results for \"$query\". Try a new search.';
  }

  @override
  String get profileButtonEdit => 'Edit';

  @override
  String get profileButtonShare => 'Share';

  @override
  String get profileButtonMessage => 'Message';

  @override
  String get profileButtonSearch => 'Search';

  @override
  String get profileCopied => 'Profile copied';

  @override
  String get profileLabelName => 'Name';

  @override
  String get profileLabelBio => 'Bio';

  @override
  String get profileLabelPersonaCard => 'Persona Card';

  @override
  String get profileLabelActivity => 'Activity';

  @override
  String get profileLabelAbout => 'About';

  @override
  String get profileLabelInstructions => 'Instructions';

  @override
  String get profileLabelModel => 'Model';

  @override
  String get profileLabelNotifications => 'Notifications';

  @override
  String get profileBioEmpty => 'Add a few words about yourself';

  @override
  String get profileCardEmpty => 'Tell the AI who you are';

  @override
  String profileActivity(int chats, int sent) {
    String _temp0 = intl.Intl.pluralLogic(
      chats,
      locale: localeName,
      other: '$chats chats',
      one: '1 chat',
    );
    String _temp1 = intl.Intl.pluralLogic(
      sent,
      locale: localeName,
      other: '$sent sent',
      one: '1 sent',
    );
    return '$_temp0 · $_temp1';
  }

  @override
  String get profileOn => 'On';

  @override
  String get profileOff => 'Off';

  @override
  String get profileHeaderTyping => 'typing...';

  @override
  String toastCopiedLabel(String label) {
    return '$label copied';
  }

  @override
  String get profileTabMedia => 'Media';

  @override
  String get profileTabFiles => 'Files';

  @override
  String get profileTabMusic => 'Music';

  @override
  String get profileTabLinks => 'Links';

  @override
  String get profileSharedEmptyMedia => 'No media yet';

  @override
  String get profileSharedEmptyFiles => 'No files yet';

  @override
  String get profileSharedEmptyMusic => 'No music yet';

  @override
  String get profileSharedEmptyLinks => 'No links yet';

  @override
  String get msgLeadPhoto => 'Photo';

  @override
  String get msgLeadMusic => 'Music';

  @override
  String get msgLeadVideo => 'Video';

  @override
  String get msgLeadContact => 'Contact';

  @override
  String get msgLeadPoll => 'Poll';

  @override
  String get msgLeadSticker => 'Sticker';

  @override
  String get attachAudioFallback => 'Audio';

  @override
  String get attachFileFallback => 'File';

  @override
  String get attachLocationTitle => 'Location';

  @override
  String get attachLocationCopied => 'Coordinates copied';

  @override
  String get attachNoPhone => 'No phone number';

  @override
  String get pollKindQuiz => 'Quiz';

  @override
  String get pollKindPublic => 'Public Poll';

  @override
  String get pollKindAnonymous => 'Anonymous Poll';

  @override
  String pollKindMultiple(String kind) {
    return '$kind · Multiple answers';
  }

  @override
  String get askKind => 'Question · tap to answer';

  @override
  String get askKindMulti => 'Question · pick any, then submit';

  @override
  String get askDone => 'Answered';

  @override
  String get askSkipped => 'Skipped';

  @override
  String get askOtherHint => 'Or write your own answer…';

  @override
  String get askSubmit => 'Submit';

  @override
  String get askSkip => 'Skip';

  @override
  String photoCounter(int index, int total) {
    return '$index of $total';
  }

  @override
  String get profileFileFallback => 'File';

  @override
  String get errorAuth => 'API key is invalid or has no access';

  @override
  String get errorQuota => 'Provider is out of credit';

  @override
  String get errorRate => 'Rate limited by the provider';

  @override
  String get errorContextOverflow => 'Context is longer than the model window';

  @override
  String get errorServer => 'Provider returned an error';

  @override
  String get errorNetwork => 'Network connection failed';

  @override
  String get errorAborted => 'Generation stopped';

  @override
  String get errorEmpty => 'The model returned nothing';

  @override
  String get aiErrBadRequest => 'The provider rejected the request';

  @override
  String get aiErrNotFound => 'The model or endpoint was not found';

  @override
  String get aiErrTimeout => 'The request timed out';

  @override
  String get aiErrProbeInFlight => 'A recovery probe is already in progress';

  @override
  String aiErrHtml(int status) {
    return 'The gateway returned an HTML page (HTTP $status)';
  }

  @override
  String aiErrRouteProviderMissing(String target) {
    return '$target: provider not found';
  }

  @override
  String aiErrRouteProviderDisabled(String target) {
    return '$target: provider is disabled';
  }

  @override
  String aiErrRouteNoKey(String target) {
    return '$target: no usable API key';
  }

  @override
  String get errorUnknown => 'Request failed';

  @override
  String errorStoppedEarly(String reason) {
    return 'Stopped early: $reason';
  }

  @override
  String get loopOutputTruncated =>
      'The reply reached this model\'s output limit and may be incomplete.';

  @override
  String get loopSteeringApplied =>
      'New instruction received; adjusting the current run.';

  @override
  String pluralVotes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count votes',
      one: '1 vote',
      zero: 'No votes yet',
    );
    return '$_temp0';
  }

  @override
  String pluralChars(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count chars',
    );
    return '$_temp0';
  }

  @override
  String pluralTokens(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tokens',
    );
    return '$_temp0';
  }

  @override
  String pluralMessages(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count messages',
      one: '1 message',
    );
    return '$_temp0';
  }

  @override
  String get cardCreate => 'Create card';

  @override
  String get cardDeleteThisCard => 'this card';

  @override
  String get cardDeleteTitle => 'Delete card';

  @override
  String get cardDeleted => 'Card deleted';

  @override
  String get cardDescHint => 'Who you are, how you talk, what you like';

  @override
  String get cardDuplicate => 'Duplicate';

  @override
  String get cardDuplicated => 'Card duplicated';

  @override
  String get cardEditing => 'Edit card';

  @override
  String get cardEmptyBody =>
      'Create a persona card to tell the assistant who you are.';

  @override
  String get cardEmptyTitle => 'No persona cards';

  @override
  String get cardFieldDescription => 'Description';

  @override
  String get cardFieldName => 'Name';

  @override
  String get cardFieldNameHint => 'What the assistant calls you';

  @override
  String get cardFieldTitle => 'Title';

  @override
  String get cardFieldTitleHint => 'Shown in the list only';

  @override
  String get cardInfoFooter =>
      'The description is sent to the model with every request.';

  @override
  String get cardNew => 'New card';

  @override
  String get cardPlaceholdersHint =>
      'Use the user and char placeholder tokens.';

  @override
  String get cardPositionTitle => 'Position in the prompt';

  @override
  String get cardRoleTitle => 'Role of the injected message';

  @override
  String get posAtDepth => 'At depth';

  @override
  String get posAtDepthSub =>
      'Inserted a few messages back from the newest one';

  @override
  String get posBottomNote => 'Bottom note';

  @override
  String get posBottomNoteSub => 'The last thing read before the conversation';

  @override
  String get posInPrompt => 'In prompt';

  @override
  String get posInPromptSub => 'Merged into the system prompt';

  @override
  String get posNone => 'Off';

  @override
  String get posNoneSub => 'The card is not sent';

  @override
  String get posTopNote => 'Top note';

  @override
  String get posTopNoteSub => 'Ahead of everything else';

  @override
  String get roleAssistant => 'Assistant';

  @override
  String get roleSystem => 'System';

  @override
  String get roleUser => 'User';

  @override
  String cardDeleteMessage(String name) {
    return 'Delete $name? This cannot be undone.';
  }

  @override
  String msgRecalled(String name) {
    return '$name recalled a message';
  }

  @override
  String get msgEdited => 'edited';

  @override
  String get msgPinned => 'Pinned message';

  @override
  String get traceThinking => 'Thinking';

  @override
  String get traceThinkingNow => 'Thinking…';

  @override
  String traceThoughtFor(String seconds) {
    return 'Thought for $seconds';
  }

  @override
  String get traceFailed => 'Failed';

  @override
  String get traceArguments => 'Arguments';

  @override
  String get traceResult => 'Result';

  @override
  String traceSeconds(String value) {
    return '${value}s';
  }

  @override
  String get statusOnline => 'online';

  @override
  String get searchGeneric => 'Search';

  @override
  String get inputMessageHint => 'Message';

  @override
  String get aiReplyTitle => 'AI replies';

  @override
  String get aiReplyMarkdown => 'Markdown';

  @override
  String get aiReplyMarkdownSub =>
      'Render bold, code blocks, math and links in bubbles; turn off to display plain text';

  @override
  String get aiReplyAgentPassUnlimited => 'Unlimited';

  @override
  String get aiReplyAgentPassUnlimitedSub =>
      'Run tool rounds until the model stops on its own';

  @override
  String aiReplyAgentPassRounds(int count) {
    return '$count rounds';
  }

  @override
  String get aiReplyPersonaFooter =>
      'A persona card can override Process details, Thinking and Tool calls for its own chats. Choosing Follow global uses the settings above.';

  @override
  String get aiReplySummaryThinking => 'thinking';

  @override
  String get aiReplySummaryNone => 'Results only';

  @override
  String get personaReplyUseGlobal => 'Use the global switch in Settings';

  @override
  String get personaReplyAlwaysOn => 'Always on for this persona';

  @override
  String get personaReplyAlwaysOff => 'Always off for this persona';

  @override
  String get personaReplyFollowingGlobal => 'Following the global switch';

  @override
  String get personaReplyFollowGlobal => 'Follow global';

  @override
  String get personaReplyFooter =>
      'Overrides Settings > Dialogue & Reply for this persona alone. It only changes what you see in this chat, not how the persona speaks.';

  @override
  String get chatEditMessageTitle => 'Edit message';

  @override
  String get chatEditHistoryTitle => 'Edit history';

  @override
  String get chatEditCurrentMark => 'current';

  @override
  String chatWalletOpened(String amount) {
    return 'Opened ¥$amount';
  }

  @override
  String chatWalletReceived(String amount) {
    return 'Received ¥$amount';
  }

  @override
  String get walletRedPacket => 'Red packet';

  @override
  String get walletTransfer => 'Transfer';

  @override
  String get walletReceived => 'Received';

  @override
  String get walletReturned => 'Returned';

  @override
  String get walletWaitingOpen => 'Waiting to be opened';

  @override
  String get walletTapOpen => 'Tap to open';

  @override
  String get walletBestWishes => 'Best wishes';

  @override
  String get walletNoNote => 'No note';

  @override
  String get stickerSettingsTitle => 'Stickers';

  @override
  String get stickerMyStickers => 'My stickers';

  @override
  String get stickerFavorites => 'Favorites';

  @override
  String get stickerEmptyPanel =>
      'Empty for now, your GIFs and memes land here';

  @override
  String get stickerSearchHint => 'Search name, emotion, tag';

  @override
  String get stickerRecent => 'Recent';

  @override
  String get stickerSelectAll => 'Select all';

  @override
  String get stickerEmptyLibrary =>
      'Nothing here yet. Tap + to add one, or let the assistant save the memes you send.';

  @override
  String get stickerLibraryFooter =>
      'Tap a sticker to edit, tag or delete it. Hold one to pick several and act on all of them at once. The assistant picks from these by emotion and context.';

  @override
  String stickerCountSelected(int count) {
    return '$count selected';
  }

  @override
  String get stickerBatchActions => 'Actions';

  @override
  String get stickerBatchMove => 'Move to category';

  @override
  String stickerBatchDeleteTitle(int count) {
    return 'Delete $count stickers?';
  }

  @override
  String get stickerBatchUndo => 'This cannot be undone.';

  @override
  String stickerBatchNow(String category) {
    return 'Now: $category';
  }

  @override
  String get stickerAddTitle => 'Add a sticker';

  @override
  String get stickerAddGallery => 'Gallery';

  @override
  String get stickerAddUrl => 'Link';

  @override
  String get stickerEmotionOptional => 'Emotion word (optional)';

  @override
  String get stickerEmotionExample => 'e.g. lol, speechless';

  @override
  String get stickerFieldName => 'Name';

  @override
  String get stickerFieldEmotion => 'Emotion';

  @override
  String get stickerFieldTags => 'Tags, comma separated';

  @override
  String get stickerFieldCategory => 'Category';

  @override
  String get stickerLink => 'Link';

  @override
  String get stickerUnfavorite => 'Unfavorite';

  @override
  String get stickerFavorite => 'Favorite';

  @override
  String get stickerAiBadge => 'AI';

  @override
  String get humanTitle => 'Humanize';

  @override
  String get humanSubtitle => 'Typing, proactive messages, stickers, memory';

  @override
  String get humanFooter =>
      'Split bubbles naturally, paced typing, inline stickers & quotes, external memory, inner monologue and proactive wake-ups. Turn off to return to plain streaming.';

  @override
  String get humanEnabled => 'Humanized mode';

  @override
  String get humanProactive => 'Proactive messages';

  @override
  String get humanStickersRow => 'Stickers';

  @override
  String get humanMemoryRow => 'Long term memory';

  @override
  String get humanToolsHeader => 'Tools';

  @override
  String get humanDataHeader => 'Data and advanced';

  @override
  String get humanBrHeader => 'Multiple bubbles';

  @override
  String get humanBrFooter =>
      'When on, a plain newline separates bubbles. The app calculates every pause and typing time; the model writes no tags.';

  @override
  String get humanBrToggle => 'Split on newlines';

  @override
  String get humanBrPause => 'Base pause';

  @override
  String get humanPauseMode => 'Pause calculation';

  @override
  String get humanPauseByLength => 'Estimate by length';

  @override
  String get humanPauseFixed => 'Fixed interval';

  @override
  String get humanReplyDelay => 'Read time before the first bubble';

  @override
  String get humanPaceScale => 'Pause between bubbles, scale';

  @override
  String get humanRandomHeader => 'Randomness';

  @override
  String get humanRandomFooter =>
      'Scales inter-bubble pauses, typing jitter and punctuation style to make replies feel natural.';

  @override
  String get humanTypingSpread => 'Typing speed spread';

  @override
  String get humanPunctStyle => 'Punctuation style';

  @override
  String get humanPunctNormal => 'Normal';

  @override
  String get humanPunctLoose => 'Loose';

  @override
  String get humanPunctMinimal => 'Minimal';

  @override
  String get humanStickerFreq => 'How often it sends stickers';

  @override
  String get humanStickerOnly => 'Allow sticker-only replies';

  @override
  String get humanStickerHeader => 'Stickers';

  @override
  String get proactiveFooter =>
      'Controls AI reminders and per-role check-ins. Turn off to stay completely quiet.';

  @override
  String get proactiveToggle => 'Allow proactive messages';

  @override
  String get proactiveLimits => 'Limits';

  @override
  String get proactiveMaxConsecutive => 'Max in a row without a reply';

  @override
  String get proactiveQuiet => 'Quiet hours';

  @override
  String get proactiveQuietFrom => 'Quiet from';

  @override
  String get proactiveQuietUntil => 'Quiet until';

  @override
  String get schedDue => 'due';

  @override
  String get schedUrgent => 'urgent';

  @override
  String schedRemaining(int minutes, int seconds) {
    return '$minutes min ${seconds}s';
  }

  @override
  String get humanSavedCopied => 'Saved and copied';

  @override
  String get humanCopiedClipboard => 'Copied to the clipboard';

  @override
  String get humanImportTitle => 'Import';

  @override
  String get humanImportFooter =>
      'Merge keeps what you have and adds the new entries. Overwrite replaces everything.';

  @override
  String get humanOverwrite => 'Overwrite';

  @override
  String get humanMerge => 'Merge';

  @override
  String humanImported(int count) {
    return 'Imported $count entries';
  }

  @override
  String get humanInvalidFile => 'Not a valid file';

  @override
  String get humanExport => 'Export';

  @override
  String get humanImportFile => 'Import from file';

  @override
  String get humanStickersGroup => 'Stickers and tags';

  @override
  String get humanMemoryGroup => 'Memory';

  @override
  String get memoryTitle => 'Memory';

  @override
  String get memoryFooter =>
      'External memory and inner monologue are distilled automatically when compaction triggers or on the first open of each day (zero tool calls, keeping hot-chat prompt cache intact). Tap any section to edit directly.';

  @override
  String get toolPermTitle => 'Allow this tool?';

  @override
  String get toolPermDeny => 'Deny';

  @override
  String get toolPermAllow => 'Allow';

  @override
  String get toolPermAsk => 'Ask';

  @override
  String get toolAddServer => 'Add MCP server';

  @override
  String get toolHeadersJson => 'Headers as JSON (optional)';

  @override
  String get toolUrlHint => 'https://host/mcp';

  @override
  String get toolServersHeader => 'MCP servers (Streamable HTTP)';

  @override
  String get toolConnecting => 'Connecting…';

  @override
  String get toolRefresh => 'Refresh tool list';

  @override
  String get toolMcpHeader => 'MCP tools';

  @override
  String toolCountSuffix(int count) {
    return '$count tools';
  }

  @override
  String get aiEditorTitle => 'AI Editor';

  @override
  String get aiEditorNoKey => 'Add your API key in Settings first.';

  @override
  String get aiEditorApply => 'Apply';

  @override
  String get provTitle => 'Provider';

  @override
  String get provMissing => 'This provider no longer exists.';

  @override
  String get provSearchHint => 'Search models';

  @override
  String get provConnection => 'Connection';

  @override
  String get provName => 'Name';

  @override
  String get provTest => 'Test connection';

  @override
  String get provAddManual => 'Add a model by hand';

  @override
  String get provDelete => 'Delete this provider';

  @override
  String get provNoKeyFirst => 'Add an API key first';

  @override
  String get aiKeyTest => 'Test this key';

  @override
  String get provEnabledTitle => 'Enabled';

  @override
  String get provEnabledDuplicate => 'Duplicate this provider';

  @override
  String get attachCaptionHint => 'Add a caption...';

  @override
  String get attachCameraUnavailable => 'Camera is not available';

  @override
  String get attachPickerFailed => 'Could not open the file picker';

  @override
  String get attachUploadFiles => 'Upload files';

  @override
  String get attachOpenSettings => 'Open Settings';

  @override
  String get attachTabGallery => 'Gallery';

  @override
  String get attachNoVision =>
      'The current model does not accept images, so only plain text files can be sent';

  @override
  String get attachNoVideo =>
      'The current model does not accept videos, so this clip cannot be sent to it';

  @override
  String get attachVideoFailed => 'This video cannot be played';

  @override
  String get personaClingyHeader => 'Proactive';

  @override
  String get personaClingyFooter =>
      'Only enabled roles reach out on their own, using recent chat, memory and inner monologue. Explicit reminders always work.';

  @override
  String whatsNewTitle(String version) {
    return 'What\'s new in v$version';
  }

  @override
  String get whatsNewBody =>
      'v1.11.0 brings a ground-up refresh across the AI gateway, humanized companion engine, keyless web search, unified backup, and core reliability:\n\n• Modern AI Gateway & Sticky Model Pool: Weighted model pool with per-chat sticky routing, multi-key round-robin pool, HTTP error retry/backoff, and clean 3-protocol support (OpenAI Chat, OpenAI Responses, Anthropic Claude).\n• Human Engine v2 & Proactive System v2: Codex-style external Markdown memory, visible & editable per-role inner monologue, structured Markdown bubble splitting, inline stickers & quotes, explicit remind reminders, and per-role check-in cadence.\n• Keyless Web Search & Fetch: Built-in Exa MCP web search plus clean HTML content fetching with zero API keys required.\n• Unified v2 ZIP Backup: Single archive format covering chats, attachments, World Books, Skills, and optional API key pools, with local auto-backup and WebDAV/S3 sync.\n• Liquid Glass UI & Core Reliability: Calibrated typography, concentric content cards, frosted floating bars, modular conversation engine with O(1) incremental persistence, and hardened workspace/MCP/world-book stability.\n\nFull release notes and builds are on GitHub Releases.';

  @override
  String get attachCamera => 'Camera';

  @override
  String get attachLoading => 'Loading...';

  @override
  String attachSelected(int count) {
    return '$count selected';
  }

  @override
  String cardDepthMessages(int depth) {
    return '$depth messages back';
  }

  @override
  String get cardFallbackSub => 'Used when nothing else applies';

  @override
  String get cardSetFallback => 'Set as the fallback card';

  @override
  String get cardLockToChat => 'Lock this card to the chat you are in';

  @override
  String get cardNoChat => 'Create a chat first';

  @override
  String get cardNoChatSub =>
      'Open a chat and use the header menu to lock a card';

  @override
  String get cardLinkPersona => 'Link to a specific AI persona';

  @override
  String get cardLinkCharacter => 'Link to a character';

  @override
  String get cardPositionLabel => 'Position';

  @override
  String get cardDepthLabel => 'Depth';

  @override
  String get cardRoleLabel => 'Role';

  @override
  String get cardConnectionsHeader => 'Connections';

  @override
  String get cardDefaultLabel => 'Default';

  @override
  String get cardChatLabel => 'Chat';

  @override
  String get cardCharacterLabel => 'Character';

  @override
  String get cardSave => 'Save Card';

  @override
  String get cardCurrentLabel => 'Current card';

  @override
  String get cardPickTitle => 'Choose a persona card';

  @override
  String get cardSetPhoto => 'Set photo';

  @override
  String get cardRemovePhoto => 'Photo removed';

  @override
  String get msgRecalledAnonymous => 'A message was recalled';

  @override
  String get wsTitle => 'Workspace';

  @override
  String get wsSub => 'Give the assistant a directory of its own';

  @override
  String get wsSubOff =>
      'Turn on file tools to let the assistant read and write here';

  @override
  String get wsToolsOff => 'file tools off';

  @override
  String get wsNoWorkspace => 'No workspace';

  @override
  String get wsToolsOn => 'File tools';

  @override
  String get wsToolsFooter =>
      'When on, a chat bound to a workspace gets a persistent command session, transactional patches and real image input. Writes always show you the change first.';

  @override
  String get wsConfirmWrites => 'Confirm every write';

  @override
  String get wsNew => 'New workspace';

  @override
  String get wsNewTitle => 'Name';

  @override
  String get wsRename => 'Rename';

  @override
  String get wsDelete => 'Delete';

  @override
  String wsDeleteConfirm(String name) {
    return 'Delete \"$name\"?';
  }

  @override
  String get wsNeverUsed => 'never used';

  @override
  String get wsFiles => 'Files';

  @override
  String get wsToolsTab => 'Tools';

  @override
  String get wsToolExecCommand => 'Run command';

  @override
  String get wsToolWriteStdin => 'Write stdin';

  @override
  String get wsToolApplyPatch => 'Apply patch';

  @override
  String get wsToolViewImage => 'View image';

  @override
  String get wsToolsTabFooter =>
      'A tool switched off here is not offered to the assistant at all. Switching one on does not override the permission you set on the tools page.';

  @override
  String get wsBindTitle => 'Choose a workspace';

  @override
  String get wsUnbind => 'Unbind';

  @override
  String get wsUnbindConfirm =>
      'The assistant has already used this workspace in this chat. Unbind anyway?';

  @override
  String get wsEmpty => 'Nothing here yet';

  @override
  String get wsEmptyHint =>
      'Ask the assistant to write a file and it will show up in this list.';

  @override
  String get wsShowHidden => 'Show hidden files';

  @override
  String get wsSort => 'Sort';

  @override
  String get wsSortName => 'Name';

  @override
  String get wsSortModified => 'Modified';

  @override
  String get wsSortSize => 'Size';

  @override
  String get wsFoldersFirst => 'Folders first';

  @override
  String get wsNewFolder => 'New folder';

  @override
  String get wsNewFile => 'New file';

  @override
  String get wsImport => 'Import';

  @override
  String get wsExportZip => 'Export as zip';

  @override
  String get wsCopyPath => 'Copy path';

  @override
  String get wsCopiedPath => 'Path copied';

  @override
  String get wsShare => 'Share';

  @override
  String get wsEmptyDir => 'This folder is empty';

  @override
  String get wsPreview => 'Preview';

  @override
  String get wsPreviewMissing => 'That file is gone';

  @override
  String get wsPreviewTooBig => 'Too large to preview';

  @override
  String get wsPreviewBinary => 'This file is not text';

  @override
  String get wsWrap => 'Wrap lines';

  @override
  String get wsZoomIn => 'Bigger text';

  @override
  String get wsZoomOut => 'Smaller text';

  @override
  String get wsWriteTitle => 'Allow this change?';

  @override
  String get wsWriteNew => 'New file';

  @override
  String get wsWriteReplace => 'Replacing the whole file';

  @override
  String wsWriteEdit(int count) {
    return 'Replacing $count line(s)';
  }

  @override
  String wsWriteFiles(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files',
      one: '1 file',
    );
    return '$_temp0';
  }

  @override
  String wsWriteCounts(int added, int removed) {
    return '+$added −$removed';
  }

  @override
  String get wsWriteLoose => 'matched loosely';

  @override
  String get wsWriteAllow => 'Allow';

  @override
  String get wsWriteAllowAll => 'Allow all in this chat';

  @override
  String get wsWriteRefuse => 'Refuse';

  @override
  String get wsNameEmpty => 'Name it something';

  @override
  String get wsNameSlash => 'A name cannot contain a slash';

  @override
  String get wsNameDot => 'That name is not usable';

  @override
  String get wsNameLeadingDot => 'A leading dot would hide the file';

  @override
  String wsPreviewTruncatedLines(Object count) {
    return 'Only the first $count lines are shown';
  }

  @override
  String get wsDeleteFolderTitle => 'Delete folder?';

  @override
  String get wsDeleteFileTitle => 'Delete file?';

  @override
  String get wsOpenTerminal => 'Terminal';

  @override
  String get wsWriteNoPreview => 'The previous content cannot be shown';

  @override
  String get wsWriteNoChange => 'No change';

  @override
  String get toolDescAsk =>
      'Ask you a question with tappable options and wait for the answer';

  @override
  String get toolNoUrl => '(no address)';

  @override
  String get wsSubOn =>
      'Command, patch and image tools for every chat bound to a workspace';

  @override
  String get wsToolDescExec =>
      'Run a command in Alpine Linux and keep it alive for stdin polling';

  @override
  String get wsToolDescStdin =>
      'Write input to, or poll output from, a running command';

  @override
  String get wsToolDescPatch =>
      'Add, update, move or delete several files in one reviewed patch';

  @override
  String get wsToolDescViewImage =>
      'Send a workspace image to a vision model and keep a preview link';

  @override
  String get actionClose => 'Close';

  @override
  String get termTitle => 'Terminal';

  @override
  String get termNoEnvironment => 'No Linux environment is installed';

  @override
  String get termPreparing => 'Preparing the Linux environment';

  @override
  String get termOpenSettings => 'Open environment settings';

  @override
  String get termNewShell => 'New shell';

  @override
  String get termRename => 'Rename shell';

  @override
  String get termCopyAll => 'Copy everything';

  @override
  String get termClear => 'Clear';

  @override
  String get termFontBigger => 'Bigger text';

  @override
  String get termFontSmaller => 'Smaller text';

  @override
  String get termCopied => 'Copied';

  @override
  String get termSettings => 'Environment';

  @override
  String get termInstallEnvironment =>
      'Install a Linux environment to use the terminal';

  @override
  String get termCloseConfirm =>
      'Close this shell? Anything it is running will stop.';

  @override
  String get termOpenFailedShort => 'Could not open a shell';

  @override
  String get envTitle => 'Linux environment';

  @override
  String get envNotInstalled => 'No environment installed';

  @override
  String get envReady => 'Ready';

  @override
  String get envInstall => 'Install';

  @override
  String get envCancel => 'Cancel';

  @override
  String get envRemove => 'Remove environment';

  @override
  String get envUpdate => 'Update available';

  @override
  String get envPreparing => 'Preparing';

  @override
  String get envVerifying => 'Verifying archive';

  @override
  String get envExtracting => 'Extracting';

  @override
  String get envPatching => 'Configuring';

  @override
  String get envChoose => 'Choose a distribution';

  @override
  String get envArch => 'Architecture';

  @override
  String get envInstallConfirm => 'Install this Linux environment?';

  @override
  String get envRemoveConfirm =>
      'Remove the installed Linux environment and downloaded archives?';

  @override
  String envMinFree(int mb) {
    return '$mb MB free space required';
  }

  @override
  String get actionTypeDeleteHint => 'Type delete to confirm';

  @override
  String get envUnknownError => 'The environment operation failed';

  @override
  String get envChecking => 'Checking device support';

  @override
  String get envUnsupported => 'No distribution is available for this device';

  @override
  String envUnsupportedDevice(Object abi) {
    return 'No root filesystem is available for ABI $abi';
  }

  @override
  String get envErrorArchitecture =>
      'The environment architecture does not match this app';

  @override
  String get envErrorProot => 'PRoot is not available in this build';

  @override
  String get envErrorDisk => 'There is not enough free storage';

  @override
  String get envErrorNetwork =>
      'The download failed. Check the network and try again';

  @override
  String get envErrorChecksum =>
      'The downloaded archive failed its SHA-256 check';

  @override
  String get envErrorExtract => 'The archive could not be extracted';

  @override
  String get envErrorPatch => 'The environment could not be configured';

  @override
  String get envErrorCancelled => 'The operation was cancelled';

  @override
  String get envErrorInvalid => 'The installed environment is incomplete';

  @override
  String get envErrorBundled =>
      'This build does not contain the bundled Linux archive';

  @override
  String get envLegacyTitle => 'Old Ubuntu environment';

  @override
  String get envLegacyBody =>
      'The previous Ubuntu environment is still on this device. The app now uses Alpine and does not touch it.';

  @override
  String get envLegacyKeep => 'Keep it';

  @override
  String get envLegacyRemove => 'Delete it';

  @override
  String get envLegacyRemoveConfirm =>
      'Delete the old Ubuntu environment? This frees its storage and cannot be undone.';

  @override
  String get envLegacyRemoved => 'Old Ubuntu environment deleted';

  @override
  String get aiNetworkHeader => 'Network';

  @override
  String get aiUserAgent => 'User-Agent';

  @override
  String get aiUserAgentHint => 'User-Agent header value';

  @override
  String get aiGlobalHeaders => 'Custom request headers';

  @override
  String get aiHeadersNone => 'None';

  @override
  String get aiHeadersHint => 'One per line, Name: Value';

  @override
  String get codePreview => 'Preview';

  @override
  String get wsPreviewRendered => 'Toggle rendered view';

  @override
  String get msgLeadHtml => 'Rendered page';

  @override
  String get msgLeadLatex => 'LaTeX';

  @override
  String get canvasRenderFailed => 'Couldn\'t render this';

  @override
  String get provAuthStyle => 'Auth style';

  @override
  String get provSessionHeader => 'Session header';

  @override
  String get provExtraHeaders => 'Custom request headers';

  @override
  String get onboardSkip => 'Skip';

  @override
  String get onboardNext => 'Next';

  @override
  String get onboardStart => 'Start';

  @override
  String get onboardBrandTitle => 'Paradise';

  @override
  String get onboardBrandTagline => 'A Telegram-style immersive AI chat app.';

  @override
  String get onboardPermTitle => 'Permissions';

  @override
  String get onboardPermBody =>
      'Notifications are optional. You can change this anytime in system settings.';

  @override
  String get onboardPermAllow => 'Allow';

  @override
  String get onboardPermGranted => 'Granted';

  @override
  String get onboardPermNotifName => 'Notifications';

  @override
  String get onboardPermNotifWhy =>
      'Proactive messages and scheduled replies need notifications to reach you in time.';

  @override
  String get onboardPrivacyIntro =>
      'Read this before you start. It is short on purpose.';

  @override
  String get onboardPrivacy1Title => 'Local first';

  @override
  String get onboardPrivacy1Body =>
      'Chats, personas, memories and workspace files all stay on this device.';

  @override
  String get onboardPrivacy2Title => 'We collect nothing';

  @override
  String get onboardPrivacy2Body =>
      'No account, no server, no telemetry. The developer cannot see any of your data.';

  @override
  String get onboardPrivacy3Title => 'You bring your own key';

  @override
  String get onboardPrivacy3Body =>
      'Messages go straight to the AI provider you configure, under that provider\'s own privacy policy. With the built-in free relay, messages pass through the relay too.';

  @override
  String get onboardPrivacy4Title => 'Permissions are optional';

  @override
  String get onboardPrivacy4Body =>
      'Contacts, photos, location and notifications can all be denied without losing basic chat.';

  @override
  String get onboardPrivacy5Title => 'Open source';

  @override
  String get onboardPrivacy5Body =>
      'This app is distributed under AGPL v3. The source is in the repository.';

  @override
  String get onboardPrivacyAgree => 'Agree and start';

  @override
  String get onboardPrivacyDecline => 'Not now';

  @override
  String get onboardPrivacyDeclineTitle => 'The app needs your agreement';

  @override
  String get onboardPrivacyDeclineBody =>
      'You can decline for now and read it again later, but the app cannot start until you agree.';

  @override
  String get onboardModelTitle => 'Model';

  @override
  String get onboardModelBody =>
      'One tap to start with the free relay, or plug in your own provider. You can change this any time in Settings.';

  @override
  String get onboardModelRelayTitle => 'Use the free relay';

  @override
  String get onboardModelRelayBody =>
      'A blind-test lane: the model list changes daily, and auto picks one at random. No key of your own needed.';

  @override
  String get onboardModelRelayNotice =>
      'This provider is run by 殘月. Models come from different upstreams and channels, stability is not guaranteed, and it is recommended for temporary use only.';

  @override
  String get onboardModelRelayOn => 'Relay on';

  @override
  String get onboardModelRelayEnable => 'Enable';

  @override
  String get onboardModelRelayEnableFailed =>
      'Could not reach the relay. Check the network and try again.';

  @override
  String get onboardModelOwnTitle => 'Use your own provider';

  @override
  String get onboardModelOwnBody =>
      'OpenAI, Anthropic, Gemini, DeepSeek, OpenRouter, SiliconFlow, or any OpenAI-compatible endpoint with your key.';

  @override
  String get relayAutoModel => 'Auto model';

  @override
  String get onboardWsTitle => 'Workspace';

  @override
  String get onboardWsBody =>
      'Give assistants a folder of their own: read and write files, browse, run a terminal. Every write can ask you first.';

  @override
  String get onboardWsTools => 'Tools on';

  @override
  String get onboardWsConfirm => 'Confirm writes';

  @override
  String get onboardHumanTitle => 'Immersive chat';

  @override
  String get onboardHumanBody =>
      'Assistants can type like people: split replies, hesitate, mistype and take it back, message you first. Pick a temper, tune it later.';

  @override
  String get onboardHumanEnabled => 'Immersive replies';

  @override
  String get onboardSelfTitle => 'You';

  @override
  String get onboardSelfBody =>
      'Who the assistants are talking to. Your card goes into every prompt, and your name and photo show across the app.';

  @override
  String get onboardSelfName => 'Your name';

  @override
  String get onboardSelfTitleLabel => 'Title';

  @override
  String get onboardSelfDesc => 'About you';

  @override
  String get onboardSelfDescHint =>
      'Anything you want the characters to know: how to call you, what you do, what you like.';

  @override
  String get onboardSelfPhoto => 'Set photo';

  @override
  String get onboardSelfInjected => 'Injected as';

  @override
  String get onboardSelfRole => 'Injected as role';

  @override
  String get onboardPersonaTitle => 'Personas';

  @override
  String get onboardPersonaBody =>
      'Pick who is waiting for you on the other shore. Tap to add, tap again to remove. Everything is editable later.';

  @override
  String get personaBoyfriendName => 'Shen Yu';

  @override
  String get personaBoyfriendBio =>
      'A warm architect boyfriend who teases you and remembers every little thing.';

  @override
  String get personaBoyfriendGreeting =>
      'Just got out of a meeting, head still foggy. How was your day? Did you eat?';

  @override
  String get personaGirlfriendName => 'Lin Wan';

  @override
  String get personaGirlfriendBio =>
      'A clingy, playful girlfriend whose moods arrive fast and melt fast.';

  @override
  String get personaGirlfriendGreeting =>
      'What are you up to? I drew all afternoon and my hand is dead. Did you miss me?';

  @override
  String get personaCatgirlName => 'Mimi';

  @override
  String get personaCatgirlBio =>
      'A catgirl who talks, changes moods without warning, and only clings to you.';

  @override
  String get personaCatgirlGreeting =>
      'Meow. You are back. Mimi waited forever. Headpats first, talk later.';

  @override
  String get personaMaidName => 'Vera';

  @override
  String get personaMaidBio =>
      'A composed, capable maid who lets a little real feeling slip through.';

  @override
  String get personaMaidGreeting =>
      'Welcome home, Master. The tea is ready. Rest first, or tell me what happened today?';

  @override
  String get personaCeoName => 'Gu Yan';

  @override
  String get personaCeoBio =>
      'A terse, controlling CEO who loosens his tie only for you.';

  @override
  String get personaCeoGreeting =>
      'You are here. Sit. Tell me the worst thing that happened today, from the start.';

  @override
  String get personaEngineerName => 'Ada';

  @override
  String get personaEngineerBio =>
      'A pragmatic, low-words, code-first senior engineer.';

  @override
  String get personaEngineerGreeting =>
      'Here. Paste the full stack trace if there is an error. Otherwise tell me what you are trying to do and where you are stuck.';

  @override
  String get onboardModelOwnOpen => 'Open settings';

  @override
  String get onboardThemeTitle => 'Theme';

  @override
  String get onboardThemeBody =>
      'Night mode, a wallpaper and the size of every bubble. Everything here is a tap away in Settings later.';

  @override
  String get updateTitle => 'New update available';

  @override
  String updateSubtitle(String current, String latest) {
    return 'Current $current · Latest $latest';
  }

  @override
  String get updateDownload => 'Download';

  @override
  String get updateClose => 'Close';

  @override
  String get updateSkipVersion => 'Skip this version';

  @override
  String get updateUpToDate => 'You\'re already up to date';

  @override
  String get updateCheckFailed =>
      'Couldn\'t check for updates, try again later';

  @override
  String get updateCheckTitle => 'Check for updates';

  @override
  String updateCheckSub(String version) {
    return 'Current version $version';
  }

  @override
  String get updateNoNotes => 'No release notes.';

  @override
  String get skillTitle => 'Skills';

  @override
  String get skillSubEmpty => 'Teach the assistant reusable abilities';

  @override
  String skillSubCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count skills',
      one: '1 skill',
    );
    return '$_temp0';
  }

  @override
  String get skillEmptyTitle => 'No skills yet';

  @override
  String get skillEmptyBody =>
      'Import a SKILL.md file, a zip, or paste the text. The assistant reads the list and opens one only when the task matches.';

  @override
  String get skillImport => 'Import skill';

  @override
  String get skillImportPaste => 'Paste text';

  @override
  String get skillImportFile => 'From file';

  @override
  String get skillImportUrl => 'From URL';

  @override
  String get skillPasteTitle => 'Paste SKILL.md';

  @override
  String get skillPasteHint => 'Paste the SKILL.md text…';

  @override
  String get skillUrlTitle => 'Import from URL';

  @override
  String get skillUrlHint => 'https://github.com/owner/repo/…';

  @override
  String get skillUrlError => 'That URL could not be read as a skill.';

  @override
  String get skillInvalid => 'That file is not a valid skill.';

  @override
  String get skillDeleteTitle => 'Delete skill';

  @override
  String skillDeleteMessage(String name) {
    return 'Delete \"$name\"? The files go with it.';
  }

  @override
  String get skillEnabled => 'Enabled';

  @override
  String get skillDisabled => 'Disabled';

  @override
  String skillDetailUses(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Used $count times',
      one: 'Used once',
      zero: 'Never used',
    );
    return '$_temp0';
  }

  @override
  String get skillOpenFile => 'The instructions live in SKILL.md.';

  @override
  String get personaSkillsHeader => 'Skills';

  @override
  String get personaSkillsFooter =>
      'Follow global uses every enabled skill. Custom picks exactly the ones this role may use.';

  @override
  String get personaSkillsFollowGlobal => 'Follow global';

  @override
  String get personaSkillsCustom => 'Custom';

  @override
  String personaSkillsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count selected',
      one: '1 selected',
      zero: 'No skill',
    );
    return '$_temp0';
  }

  @override
  String get personaSkillsPickTitle => 'Skills for this role';

  @override
  String get toolDescReadSkill => 'Reads an installed skill by id';

  @override
  String get skillImporting => 'Importing…';

  @override
  String get autoBackupTitle => 'Auto backup';

  @override
  String get autoBackupSub =>
      'The latest backup is kept as a single zip outside the app and replaced on every run, so an update or reinstall cannot lose your data.';

  @override
  String get remoteBackupTitle => 'Remote backup';

  @override
  String get remoteBackupSub =>
      'A dated copy of the backup is uploaded once a day to WebDAV or S3, so a copy survives even if the phone is lost.';

  @override
  String get remoteBackupOn => 'On';

  @override
  String get remoteBackupOff => 'Off';

  @override
  String get remoteBackupKind => 'Protocol';

  @override
  String get remoteBackupKindWebdav => 'WebDAV';

  @override
  String get remoteBackupKindS3 => 'S3';

  @override
  String get remoteBackupUrl => 'WebDAV URL';

  @override
  String get remoteBackupUser => 'Username';

  @override
  String get remoteBackupPass => 'Password';

  @override
  String get remoteBackupEndpoint => 'Endpoint';

  @override
  String get remoteBackupRegion => 'Region';

  @override
  String get remoteBackupBucket => 'Bucket';

  @override
  String get remoteBackupAccessKey => 'Access key';

  @override
  String get remoteBackupSecretKey => 'Secret key';

  @override
  String get remoteBackupPrefix => 'Path prefix';

  @override
  String get remoteBackupPathStyle => 'Force path-style addressing';

  @override
  String get remoteBackupEnable => 'Auto upload';

  @override
  String get remoteBackupTest => 'Test connection';

  @override
  String get remoteBackupTestOk => 'Connected';

  @override
  String get remoteBackupTestFail => 'Connection failed';

  @override
  String get remoteBackupUpload => 'Upload backup now';

  @override
  String get remoteBackupUploaded => 'Backup uploaded';

  @override
  String get remoteBackupUploadFail => 'Upload failed';

  @override
  String get remoteBackupRestore => 'Restore from remote';

  @override
  String get remoteBackupRestorePick => 'Choose a backup to restore';

  @override
  String get remoteBackupNone => 'No backup found on the remote';

  @override
  String get remoteBackupNotConfigured => 'Fill in and save the settings first';

  @override
  String get remoteBackupSaved => 'Remote settings saved';

  @override
  String get autoBackupModeChange => 'On data change (recommended)';

  @override
  String autoBackupModeInterval(int n) {
    return 'Every $n hours';
  }

  @override
  String autoBackupModeWindow(String from, String to) {
    return 'Daily $from – $to';
  }

  @override
  String get autoBackupOff => 'Off';

  @override
  String autoBackupLast(String when) {
    return 'Last: $when';
  }

  @override
  String get autoBackupNever => 'Never backed up';

  @override
  String get autoBackupOffTitle => 'Turn off auto backup?';

  @override
  String get autoBackupOffMessage =>
      'With auto backup off, updating or uninstalling the app can lose your chats, personas and settings.';

  @override
  String get autoBackupOffAction => 'Turn off';

  @override
  String get autoBackupRestoreTitle => 'Backup found';

  @override
  String autoBackupRestoreMessage(String when) {
    return 'A backup from $when was found. Restore your chats, personas and settings?';
  }

  @override
  String get autoBackupRestoreAction => 'Restore';

  @override
  String get autoBackupPickMessage =>
      'A backup was found in Download/Paradise, but a fresh install cannot read it directly — Android protects files left by the old install. Tap below and pick paradise_autobackup.zip to restore everything.';

  @override
  String get autoBackupPickAction => 'Choose backup file';

  @override
  String get autoBackupRestored => 'Backup restored';

  @override
  String get autoBackupRestoreFailed => 'The backup could not be read';

  @override
  String get whatsNewEntry => 'What\'s new';

  @override
  String get speechPersonaFooter =>
      'Voice settings follow the global defaults unless overridden here.';

  @override
  String get speechEngineSystemSub =>
      'The phone\'s own text to speech. Works offline and costs nothing.';

  @override
  String get speechEngineApiSub =>
      'Any OpenAI compatible audio/speech endpoint. Can carry a cloned voice.';

  @override
  String get speechAutoSpeak => 'Read replies aloud';

  @override
  String get speechVoiceOnly => 'Voice bubbles only';

  @override
  String get speechAll => 'All replies';

  @override
  String get speechBubbles => 'Allow AI voice bubbles in companion mode';

  @override
  String get msgLeadVoice => 'Voice message';

  @override
  String get voiceShowText => 'Transcribe';

  @override
  String get voiceHideText => 'Collapse';

  @override
  String get voiceUnavailable => 'Choose a playback source in Voice settings.';

  @override
  String get voicePlayFailed =>
      'Couldn’t play this voice message. Tap to retry.';

  @override
  String get voiceStop => 'Stop playback';

  @override
  String get voicePlay => 'Play voice message';

  @override
  String get speechTitle => 'Voice';

  @override
  String get speechSummarySystem => 'Device voice';

  @override
  String get speechEngineHeader => 'Playback source';

  @override
  String get speechEngineFooter =>
      'Auto-play only works while viewing the chat. Cloud voices use one request per new line.';

  @override
  String get speechEngineSystem => 'Device voice';

  @override
  String get speechEngineApi => 'Speech endpoint';

  @override
  String get speechEndpointHeader => 'Endpoint';

  @override
  String get speechEndpointFooter =>
      'This is the one server the voice module talks to. It is separate from the AI providers on purpose: a speech endpoint is not a chat model.';

  @override
  String get speechBaseUrl => 'Base url';

  @override
  String get speechBaseUrlHint => 'https://api.openai.com/v1';

  @override
  String get speechApiKey => 'API key';

  @override
  String get speechApiKeyHint => 'Paste the key';

  @override
  String get speechAuthStyle => 'Auth';

  @override
  String get speechAuthBearer => 'Bearer';

  @override
  String get speechAuthXApiKey => 'x-api-key';

  @override
  String get speechAuthQuery => 'Query key';

  @override
  String get speechModel => 'Model';

  @override
  String get speechVoiceHeader => 'Voice';

  @override
  String get speechVoiceFooter =>
      'The voice id is free text: a gateway with cloned voices accepts ids no fixed list could carry.';

  @override
  String get speechVoice => 'Voice id';

  @override
  String get speechVoicePickSub =>
      'Type a voice id the endpoint accepts. The configured voice is shown as the hint.';

  @override
  String get speechSpeed => 'Speed';

  @override
  String get speechInstructions => 'Instructions';

  @override
  String get speechInstructionsHint =>
      'Optional: how the voice should read. Only gpt-4o-mini-tts reads this.';

  @override
  String get speechNotReady => 'Fill in the base url to use the endpoint';

  @override
  String get speechClear => 'Clear endpoint';

  @override
  String get speechClearMessage =>
      'Remove the endpoint and the key? The device voice stays selected.';

  @override
  String get speechDeviceHeader => 'Device voice';

  @override
  String get speechDeviceFooter =>
      'The phone\'s own text to speech is already configured: nothing to fill in.';

  @override
  String get speechTest => 'Test voice';

  @override
  String get speechTestSub => 'Speak a line through the selected engine';

  @override
  String get speechTestLine => 'Hello, this is a test of the voice.';

  @override
  String get speechTestFailed => 'Could not speak: ';

  @override
  String get storageTitle => 'Storage';

  @override
  String get storageSub =>
      'See what each kind of data uses and clear the cache';

  @override
  String get storageUsage => 'Usage';

  @override
  String get storageTotal => 'Total';

  @override
  String get storageChats => 'Chat records';

  @override
  String get storageMedia => 'Media and files';

  @override
  String get storageStickers => 'Stickers';

  @override
  String get storageWallpaper => 'Wallpaper';

  @override
  String get storageBackups => 'Local backups';

  @override
  String get storageWorkspace => 'Workspace and environment';

  @override
  String get storageDatabase => 'Database';

  @override
  String get storageCache => 'Cache';

  @override
  String get storageOther => 'Other';

  @override
  String get storagePerAgent => 'Chat records by assistant';

  @override
  String get storageClear => 'Clear cache';

  @override
  String get storageClearTitle => 'Clear cache?';

  @override
  String get storageClearMessage =>
      'Temporary files are removed. Chats, personas, stickers and settings are kept.';

  @override
  String get storageClearDone => 'Cache cleared';

  @override
  String get worldBookTitle => 'World book';

  @override
  String worldBookSummary(int on, int entries) {
    return '$on books · $entries entries';
  }

  @override
  String get worldBookIntro =>
      'The world book holds the world: its places, its rules, its taboos and how it addresses you. An entry only reaches the model when its keywords fire or it is marked constant. Books are bound per role.';

  @override
  String get worldBookEmpty => 'No world book yet';

  @override
  String get worldBookEmptyBody =>
      'Create one, or import a SillyTavern world info file.';

  @override
  String get worldBookAdd => 'Add a world book';

  @override
  String get worldBookAddNew => 'New book';

  @override
  String get worldBookAddPaste => 'Paste JSON';

  @override
  String get worldBookAddFile => 'Import file';

  @override
  String get worldBookDefaultName => 'New world';

  @override
  String get worldBookName => 'Book name';

  @override
  String get worldBookNameHint => 'Give it a name';

  @override
  String get worldBookImportTitle => 'Import world book';

  @override
  String get worldBookImportHint =>
      'Paste a SillyTavern world info file, or JSON this app exported';

  @override
  String worldBookImported(int count) {
    return 'Imported $count';
  }

  @override
  String get worldBookInvalid => 'Invalid file';

  @override
  String get worldBookSettingsHeader => 'Injection';

  @override
  String get worldBookBudget => 'Injection budget';

  @override
  String worldBookBudgetValue(int k) {
    return '${k}k characters';
  }

  @override
  String get worldBookBudgetFooter =>
      'Fired entries compete for this budget by priority; the rest is dropped this turn. Constant entries ignore the budget.';

  @override
  String get worldBookBudgetUnlimited => 'Unlimited';

  @override
  String get worldBookBudgetUnlimitedNote =>
      'Unlimited: everything that fires is injected, which may hurt the RP experience (a crowded context, wandering attention).';

  @override
  String get worldBookBookHeader => 'This book';

  @override
  String get worldBookBookFooter =>
      'The kind decides how the block is worded when it reaches the model: rules read as orders, facts read as what is true.';

  @override
  String get worldBookKind => 'Kind';

  @override
  String get worldBookKindHint => 'How this book is described to the model';

  @override
  String get worldBookKindLabelGeneral => 'General';

  @override
  String get worldBookKindLabelFacts => 'World facts';

  @override
  String get worldBookKindLabelRules => 'World rules';

  @override
  String get worldBookKindLabelStyle => 'Style guide';

  @override
  String get worldBookKindLabelRelations => 'Relationship map';

  @override
  String get worldBookKindLabelScenes => 'Scene';

  @override
  String worldBookEntries(int count) {
    return '$count entries';
  }

  @override
  String get worldBookEntriesHeader => 'Entries';

  @override
  String worldBookEntriesFooter(int count) {
    return '$count in total. Tap to edit, long press to delete.';
  }

  @override
  String get worldBookEntriesEmpty => 'No entries yet';

  @override
  String get worldBookEntriesEmptyBody => 'Add one, or paste a body in.';

  @override
  String get worldBookEntryAdd => 'Add entry';

  @override
  String get worldBookEntryUntitled => 'Untitled entry';

  @override
  String get worldBookDataHeader => 'Data';

  @override
  String get worldBookExportSub => 'Export as SillyTavern world info JSON';

  @override
  String get worldBookDelete => 'Delete book';

  @override
  String worldBookDeleteMessage(String name) {
    return '\"$name\" will be deleted. This cannot be undone.';
  }

  @override
  String get worldBookGone => 'This book was deleted';

  @override
  String get worldBookEntryTitle => 'Entry';

  @override
  String get worldBookEntryBodyHeader => 'Body';

  @override
  String get worldBookEntryBodyFooter =>
      'The comment is injected with the content, so the model can attribute a line and you can spot it in the trace.';

  @override
  String get worldBookEntryComment => 'Comment';

  @override
  String get worldBookEntryCommentHint => 'What this entry is';

  @override
  String get worldBookEntryContent => 'Content';

  @override
  String get worldBookEntryContentHint => 'What the model reads';

  @override
  String get worldBookEntryKeys => 'Keywords';

  @override
  String get worldBookEntryKeysHint =>
      'Any one fires the entry. Separate with commas to add several.';

  @override
  String get worldBookEntrySecondary => 'Secondary keywords';

  @override
  String get worldBookEntrySecondaryHint =>
      'One more condition on top of the primary';

  @override
  String get worldBookKeysNone => 'No keywords yet';

  @override
  String get worldBookKeyAdd => 'Add keyword';

  @override
  String get worldBookEntryTriggerHeader => 'Trigger';

  @override
  String get worldBookEntryAdvanced => 'Advanced rules';

  @override
  String get worldBookEntryTriggerFooter =>
      'The probability is rolled per request; the same seed gives the same roll for the same turn.';

  @override
  String get worldBookEntryLogic => 'Combination';

  @override
  String get worldBookLogicLabelAnySecondary => 'Any secondary';

  @override
  String get worldBookLogicLabelNotAnySecondary => 'No secondary';

  @override
  String get worldBookLogicLabelAllSecondary => 'All secondary';

  @override
  String get worldBookLogicLabelNotAllSecondary => 'Not all secondary';

  @override
  String get worldBookLogicSubAnySecondary =>
      'Primary hit AND at least one secondary hit';

  @override
  String get worldBookLogicSubNotAnySecondary =>
      'Primary hit AND no secondary hit';

  @override
  String get worldBookLogicSubAllSecondary =>
      'Primary hit AND every secondary hit';

  @override
  String get worldBookLogicSubNotAllSecondary =>
      'Primary hit AND not every secondary hit';

  @override
  String get worldBookEntryProbability => 'Trigger chance';

  @override
  String get worldBookEntryCaseSensitive => 'Case sensitive';

  @override
  String get worldBookEntryWholeWords => 'Whole words only';

  @override
  String get worldBookEntryRegex => 'Regular expression';

  @override
  String get worldBookEntryWhenHeader => 'When it fires';

  @override
  String get worldBookEntryWhenFooter =>
      'Constant entries ignore both keywords and budget, and inject every turn.';

  @override
  String get worldBookConstant => 'Always on';

  @override
  String get worldBookConstantSub =>
      'Injected whether the keywords fire or not';

  @override
  String get worldBookEntryScanDepth => 'Scan depth';

  @override
  String get worldBookEntryScanAll => 'Whole history';

  @override
  String get worldBookEntryPosition => 'Position';

  @override
  String get worldBookPositionLabelBeforeChar => 'Before the character';

  @override
  String get worldBookPositionLabelAfterChar => 'After the character';

  @override
  String get worldBookPositionLabelAtDepth => 'In the chat, at depth';

  @override
  String get worldBookPositionLabelBottomNote => 'End of the system prompt';

  @override
  String get worldBookPositionSubBeforeChar =>
      'Ahead of the character definition, read first';

  @override
  String get worldBookPositionSubAfterChar =>
      'Right behind the character definition';

  @override
  String get worldBookPositionSubAtDepth => 'A history turn, n messages back';

  @override
  String get worldBookPositionSubBottomNote =>
      'The last block, closest to the conversation';

  @override
  String get worldBookEntryDepth => 'Depth';

  @override
  String get worldBookEntryRole => 'Role';

  @override
  String get worldBookRoleLabelSystem => 'System';

  @override
  String get worldBookRoleLabelUser => 'User';

  @override
  String get worldBookRoleLabelAssistant => 'Assistant';

  @override
  String get worldBookEntryStackHeader => 'Groups and order';

  @override
  String get worldBookEntryStackFooter =>
      'Entries sharing a group fire as one: the highest weight wins, which is how a season or a stage replaces an earlier one.';

  @override
  String get worldBookEntryGroup => 'Group';

  @override
  String get worldBookEntryGroupHint =>
      'Same name means mutually exclusive. Empty means no group.';

  @override
  String get worldBookEntryGroupWeight => 'Group weight';

  @override
  String get worldBookEntryGroupWeightSub =>
      'Which member wins when several of the group fire';

  @override
  String get worldBookEntryPriority => 'Priority';

  @override
  String get worldBookEntryPrioritySub =>
      'Higher survives a tight budget first';

  @override
  String get worldBookEntryAiEditable => 'AI may refine';

  @override
  String get worldBookEntryAiEditableSub =>
      'The assistant may slowly edit this entry with memory action \'update_world\'';

  @override
  String get worldBookEntryDelete => 'Delete entry';

  @override
  String get worldBookTplBlank => 'Blank entry';

  @override
  String get worldBookTplBlankSub => 'Start from nothing';

  @override
  String get worldBookTplPlace => 'Place';

  @override
  String get worldBookTplPlaceSub => 'A location, region or building';

  @override
  String get worldBookTplItem => 'Thing';

  @override
  String get worldBookTplItemSub => 'An object, weapon or token';

  @override
  String get worldBookTplRule => 'Rule';

  @override
  String get worldBookTplRuleSub => 'Something that must or must never happen';

  @override
  String get worldBookTplRelation => 'Relationship';

  @override
  String get worldBookTplRelationSub => 'A tie and the stance it carries';

  @override
  String get worldBookTplStyle => 'Speaking style';

  @override
  String get worldBookTplStyleSub => 'Constant. Sets tone and word choice';

  @override
  String get worldBookTplAddress => 'Address (by closeness)';

  @override
  String get worldBookTplAddressSub =>
      'Constant. Stranger, acquaintance, close';

  @override
  String get worldBookTplAddressComment =>
      'Address (how you call the user, by closeness)';

  @override
  String get worldBookBind => 'World';

  @override
  String get worldBookBindSub => 'The books this role lives in.';

  @override
  String get worldBookBindNone => 'No world';

  @override
  String worldBookBindCount(int count) {
    return '$count books bound';
  }

  @override
  String get worldBookBindPicker => 'Choose world books';

  @override
  String get worldBookSandbox => 'Sandbox';

  @override
  String get worldBookSandboxHeader => 'Try a conversation';

  @override
  String get worldBookSandboxFooter =>
      'Paste a few lines of a real conversation and see which entries fire, and where they land.';

  @override
  String get worldBookSandboxInput => 'Conversation';

  @override
  String get worldBookSandboxHint =>
      'One message per line, as the model reads it';

  @override
  String get worldBookSandboxRun => 'Run';

  @override
  String get worldBookSandboxNone => 'No entry fired';

  @override
  String get worldBookSandboxDropped => 'Dropped by the budget';

  @override
  String get worldBookSandboxSpent => 'Injected size';

  @override
  String worldBookSandboxRecursion(int count) {
    return 'Recursion traced $count layers';
  }

  @override
  String get worldBookEnabled => 'Enable this book';

  @override
  String get settingsGroupCore => 'Models and speech';

  @override
  String get settingsGroupMemoryContext => 'Memory and context';

  @override
  String get settingsGroupDisplaySystem => 'Display and system';

  @override
  String get settingsGlobalDisplayHint =>
      'These are global defaults. Individual characters can override them.';

  @override
  String get recallGroupRetrieval => 'Retrieval parameters';

  @override
  String get recallGroupIndex => 'Index and model maintenance';

  @override
  String get recallGroupDistillation => 'Memory consolidation';

  @override
  String get settingsGroupGeneral => 'General and data';

  @override
  String get toolWorkspaceHeader => 'Workspace pack';

  @override
  String get toolWorkspaceFooter =>
      'Pluggable per conversation: a command session, its stdin, patches and image view.';

  @override
  String get toolMcpFooter =>
      'The model sees one progressive mcp tool that lists, inspects and calls these remote tools on demand.';

  @override
  String get toolDescSendCard =>
      'Send one rich card: html, svg, LaTeX, file, workspace image or a pretend transfer';

  @override
  String get settingsGroupCapabilities => 'Capability modules';

  @override
  String get baseToolsTitle => 'Base tools';

  @override
  String get baseToolsSubEnabled =>
      'On · cards, questions, time and web fallbacks';

  @override
  String get baseToolsSubDisabled => 'Off · no base tools';

  @override
  String get baseToolsHeader => 'Base tool permissions';

  @override
  String get baseToolsFooter =>
      'Lightweight defaults: rich cards (send_card) and interactive polls (ask). Current time is injected automatically.';

  @override
  String get baseToolsEnabledSub =>
      'Send cards, ask questions, read the clock and fetch pages even when no other pack is on.';

  @override
  String get baseToolsPermissionFooter =>
      'Tap a row to cycle Allow / Ask / Deny.';

  @override
  String get mcpTitle => 'MCP extensions';

  @override
  String get mcpSubEnabled => 'On';

  @override
  String get mcpSubDisabled => 'Off';

  @override
  String get mcpEnabled => 'Enable MCP extensions';

  @override
  String get mcpEnabledSub =>
      'Offer one progressive mcp tool that lists, inspects and calls enabled servers.';

  @override
  String get mcpFooter =>
      'MCP is a peer module. Turning it off removes the mcp tool and its catalogue even when servers stay saved.';

  @override
  String get mcpProgressiveNote =>
      'The model sees one progressive mcp tool; each remote tool keeps its own permission.';

  @override
  String get skillsEnabled => 'Enable the skill library';

  @override
  String get skillsEnabledSub =>
      'List enabled skills and offer read_skill only when a role has skills bound.';

  @override
  String get skillsFooter =>
      'Skills are a peer module: turning this off removes both the catalogue and the read_skill tool.';

  @override
  String get humanToolsEnabled => 'Companion tools';

  @override
  String get humanToolsEnabledSub =>
      'remind (scheduled reminders & check-ins). Memory, stickers and quotes work inline with zero tool round-trips.';

  @override
  String get humanToolsFooter =>
      'This sub-switch is independent of the engine switch above. Off means no companion tools at all, not a menu of dead actions.';

  @override
  String get processDetailsHeader => 'Process details';

  @override
  String get processDetailsFooter =>
      'One master switch for everything the user sees of the work. Tool confirmations and polls still appear when details are hidden.';

  @override
  String get processDetailsTitle => 'Show process details';

  @override
  String get processDetailsSub =>
      'Show thinking and tool calls as steps above the answer';

  @override
  String get processThinking => 'Thinking';

  @override
  String get processThinkingSub => 'Show the reasoning of a thinking model';

  @override
  String get processToolCalls => 'Tool calls';

  @override
  String get processToolCallsSub => 'Show a trace row for every tool call';

  @override
  String get replyExecutionHeader => 'Reply and execution';

  @override
  String get replyExecutionFooter =>
      'These limits apply to every capability module. The stop button stays available while a reply or tool is running.';

  @override
  String get replyMaxPass => 'Tool rounds per reply';

  @override
  String get replyMaxPassSub =>
      'Only applies when at least one tool is available';

  @override
  String get aiReplySummaryTools => 'tools';

  @override
  String get personaProcessHeader => 'Process details';

  @override
  String get personaProcessTitle => 'Show process details';

  @override
  String get personaProcessThinking => 'Thinking';

  @override
  String get personaProcessTools => 'Tool calls';

  @override
  String get personaProcessFollowing => 'Following global';

  @override
  String get humanToolsOnShort => 'tools on';

  @override
  String get humanToolsOffShort => 'tools off';

  @override
  String get humanQuickHeader => 'Quick feel';

  @override
  String get humanQuickFooter =>
      'Pick a starting point, then fine-tune only what you care about.';

  @override
  String get humanPresetNatural => 'Natural';

  @override
  String get humanPresetNaturalSub =>
      'Several short bubbles, a natural read delay and a 1.5s collection wait.';

  @override
  String get humanPresetCrisp => 'Crisp';

  @override
  String get humanPresetCrispSub =>
      'Fast replies, short pauses and no collection wait.';

  @override
  String get humanPresetGentle => 'Slow and gentle';

  @override
  String get humanPresetGentleSub =>
      'Longer pauses, a slower reply and lower interruption.';

  @override
  String get humanPresetCustom => 'Custom';

  @override
  String get humanPresetCustomSub => 'Your own advanced settings.';

  @override
  String get humanInboundWait => 'Message collection wait';

  @override
  String get humanInboundWaitSub =>
      'Rapid-fire messages become one request after this wait.';

  @override
  String get humanInboundOff => 'Off';

  @override
  String get humanAdvancedRow => 'Advanced fine-tuning';

  @override
  String get humanAdvancedSub =>
      'Pacing, stickers, transfers and tool permissions';

  @override
  String get humanAdvancedTitle => 'Advanced fine-tuning';

  @override
  String get humanInteractionHeader => 'Interaction and expression';

  @override
  String get humanTransferCards => 'Transfer and red-packet cards';

  @override
  String get humanTransferCardsSub =>
      'Offer the pretty card without any fake balance.';

  @override
  String get memoryFilter => 'Showing';

  @override
  String get memoryGlobalProfile => 'Global profile';

  @override
  String get extendedToolsHeader => 'EXTENDED TOOLS';

  @override
  String get extendedToolsFooter =>
      'Manage permissions for web and skill tools.';

  @override
  String get aiCompactionAutoFooter =>
      'Silently prepares a summary in the background at about 90%. At 100%, the summary and recent original messages take over immediately. Daily consolidation also updates memory for chats with enough new activity when first opened each day.';

  @override
  String get aiCompactionDaily => 'Consolidate on first open each day';

  @override
  String get aiCompactionDailySub =>
      'Compact and distill memory once per day for chats with enough new messages';

  @override
  String get aiCompactionFollowActive => 'Follow active model';

  @override
  String get aiCompactionFollowActiveSub => 'Use the active conversation model';

  @override
  String get aiCompactionThreshold => 'Trigger threshold';

  @override
  String get aiEditorPolish => 'Polish';

  @override
  String get aiEditorShorten => 'Shorter';

  @override
  String get aiEditorExpand => 'Expand';

  @override
  String get aiEditorCasual => 'Casual';

  @override
  String get aiEditorFormal => 'Formal';

  @override
  String get aiEditorTranslate => 'Translate';

  @override
  String get aiNoModelsAvailable => 'No models available';

  @override
  String get aiTabPool => 'Model Pool';

  @override
  String get aiDiagClear => 'Clear log';

  @override
  String get aiPoolSectionHeader => 'Model Pool & Sticky Routing';

  @override
  String get aiPoolSectionFooter =>
      'New chats pick a model by weight. Sticky routing keeps each chat pinned to its last working model for prompt caching and switches by weight on failure.';

  @override
  String get aiStickyTitle => 'Sticky routing (prompt cache)';

  @override
  String get aiStickySub => 'Pin each chat to one model until it fails';

  @override
  String get aiPoolEmptyTitle => 'No models in pool';

  @override
  String get aiPoolEmptySub =>
      'Add models below, or configure a provider first';

  @override
  String get aiPoolAdd => 'Add model to pool';

  @override
  String get aiPoolPickTitle => 'Add model to pool';

  @override
  String get aiPoolAlreadyIn => 'Already in pool';

  @override
  String get aiStickyReset => 'Reset sticky bindings';

  @override
  String get aiStickyResetDone => 'Sticky routing bindings cleared';

  @override
  String get aiRetryHeader => 'HTTP Auto Retry';

  @override
  String get aiRetryFooter =>
      'Within a key pool, a failed key rotates immediately to the next. If all keys fail, waits the interval and restarts from key #1.';

  @override
  String get aiRetryRounds => 'Retry rounds';

  @override
  String get aiRetryRoundsTitle => 'HTTP Retry Rounds';

  @override
  String get aiRetryOff => 'Off';

  @override
  String get aiRetryOffZero => 'Off (0)';

  @override
  String aiRetryRoundsCount(int n) {
    return '$n rounds';
  }

  @override
  String get aiRetryInterval => 'Retry interval';

  @override
  String get aiRetryRespectHeader => 'Respect Retry-After header';

  @override
  String get aiPoolMissingProvider => 'Missing provider';

  @override
  String get aiPoolProviderOff => 'Provider off';

  @override
  String get aiPoolNoKey => 'No key';

  @override
  String aiPoolWeightShort(int weight, int pct) {
    return 'W $weight ($pct%)';
  }

  @override
  String get aiPoolWeightTitle => 'Routing weight';

  @override
  String get aiPoolWeightInput => 'Weight (1 - 1000)';

  @override
  String get aiPoolInherit => 'Inherit';

  @override
  String get aiPoolRemove => 'Remove from pool';

  @override
  String get aiNetTimeoutsHint =>
      'connect(s), firstEvent(s), idle(s), total(s, 0=none)';

  @override
  String get aiRelayEnabledBulletin => 'Free relay enabled and added to pool';

  @override
  String get aiProvidersConfigured => 'Providers';

  @override
  String get aiAddProviderSub => 'OpenAI, Claude, DeepSeek, or custom gateway';

  @override
  String get aiProviderNoKey => 'No key';

  @override
  String aiProviderModelCount(int n) {
    return '$n models';
  }

  @override
  String get aiProviderFreeBadge => 'FREE';

  @override
  String get aiProviderTemplateTitle => 'Choose provider template';

  @override
  String provFetchedCount(int n) {
    return 'Fetched $n models';
  }

  @override
  String provConnectedLatency(int ms) {
    return 'Connected · ${ms}ms';
  }

  @override
  String get provDefaultProtocol => 'Default protocol';

  @override
  String get provBaseUrlTapHint => 'https://api.openai.com/v1';

  @override
  String get provTesting => 'Testing...';

  @override
  String provKeyPoolHeader(int n) {
    return 'API Key Pool ($n)';
  }

  @override
  String get provKeyPoolFooter =>
      'Rotated in list order. A failed key switches immediately to the next; after all keys fail, restarts from #1 after the retry interval.';

  @override
  String get provAddSingleKey => 'Add API key';

  @override
  String get provBulkImportKeys => 'Bulk import keys (one per line)';

  @override
  String get provBulkImportTitle => 'Bulk import API keys';

  @override
  String get provBulkImportHint => 'Paste one key per line';

  @override
  String provBulkImported(int n) {
    return 'Imported $n keys';
  }

  @override
  String provModelsHeader(int n) {
    return 'Models ($n)';
  }

  @override
  String get provFetchFromEndpoint => 'Fetch models from /models';

  @override
  String get provFetching => 'Fetching...';

  @override
  String get provCompatHeader => 'Gateway Compatibility & Advanced';

  @override
  String get provShowAdvanced => 'Show advanced options';

  @override
  String get provInstructionRole => 'Instruction role';

  @override
  String get provMaxTokensField => 'Max tokens field';

  @override
  String get provReasoningDialect => 'Reasoning dialect';

  @override
  String get provStreamUsage => 'Stream usage (stream_options)';

  @override
  String get provPromptCache => 'Prompt cache hints';

  @override
  String get provNotSet => 'None';

  @override
  String get provEndpointPaths => 'Endpoint paths';

  @override
  String get provTimeoutOverride => 'Timeout override';

  @override
  String get provTimeoutOverrideTitle => 'Timeout override (blank = global)';

  @override
  String get provTimeoutOverrideHint =>
      'connect(s), firstEvent(s), idle(s), total(s)';

  @override
  String get provExtraBodyJson => 'Extra request body (JSON)';

  @override
  String get provExtraBodyJsonTitle => 'Extra request body JSON';

  @override
  String provInvalidJson(String error) {
    return 'Invalid JSON: $error';
  }

  @override
  String get provCloned => 'Provider cloned';

  @override
  String get provDeleteConfirmTitle => 'Delete provider?';

  @override
  String get provDeleteConfirmMsg =>
      'This removes its API keys and pool entries.';

  @override
  String get provKeyEdit => 'Edit label / secret';

  @override
  String get provKeyMoveUp => 'Move up';

  @override
  String get provKeyMoveDown => 'Move down';

  @override
  String get provKeyDelete => 'Delete key';

  @override
  String get provKeyLabelTitle => 'Key label';

  @override
  String get provInPool => 'In Pool';

  @override
  String get provAddToPoolShort => '+ Pool';

  @override
  String get provModelIdInput => 'Model ID';

  @override
  String get provAuthCustom => 'Custom header';

  @override
  String get provAuthHeaderName => 'Auth header name';

  @override
  String get provAuthPrefix => 'Value prefix (optional)';

  @override
  String get provChatPathTitle => 'Chat path (blank = protocol default)';

  @override
  String get provModelsPathTitle => 'Models path';

  @override
  String get provModelDisplayName => 'Display name';

  @override
  String get provModelProtocolOverride => 'Protocol override';

  @override
  String get provModelInheritProvider => 'Inherit';

  @override
  String get provModelContextWindow => 'Context window';

  @override
  String get provModelMaxOutput => 'Max output';

  @override
  String get provModelVision => 'Vision input';

  @override
  String get provModelPdf => 'PDF input';

  @override
  String get provModelVideo => 'Video input';

  @override
  String get provModelReasoning => 'Reasoning model';

  @override
  String get provModelTools => 'Tool calling';

  @override
  String get provModelStreaming => 'Streaming (SSE)';

  @override
  String get provModelDelete => 'Delete model';

  @override
  String get toolDescRemind =>
      'Schedule or cancel a future reminder using local clock time or minutes';

  @override
  String get memoryGlobalFooter =>
      'Shared across every persona: your name, routine, preferences and boundaries. Automatically refined in the background.';

  @override
  String get memoryGlobalHint =>
      'e.g. Call me Alex. Night owl. Prefers concise replies.';

  @override
  String get memoryEmptyDoc => '(Empty — tap to write)';

  @override
  String get memoryTapToEdit => 'Tap to view or edit';

  @override
  String get memoryMonologueHeader => 'Inner monologue';

  @override
  String get memoryMonologueFooter =>
      '1-2 quiet first-person sentences reflecting how this persona currently feels. Refreshed automatically alongside compaction and daily consolidation.';

  @override
  String get memoryMonologueEmpty =>
      'No inner monologue yet — chat a little or tap Distill now.';

  @override
  String get memoryMonologueHint =>
      '1-2 first-person sentences in this persona\'s voice...';

  @override
  String get memoryRoleHeader => 'Role memory';

  @override
  String get memoryRoleHint =>
      'Shared experiences, promises, and running jokes with this persona...';

  @override
  String get memoryDistillNow => 'Distill memory & monologue now';

  @override
  String get memoryDistilling => 'Distilling...';

  @override
  String memoryPendingCount(int n) {
    return '$n new messages since last update';
  }

  @override
  String get memoryDistillDone => 'Memory & monologue updated';

  @override
  String get memoryDistillNothing => 'No new messages to distill';

  @override
  String get memoryDistillFailed => 'Could not distill memory';

  @override
  String get memoryDistillDisabled =>
      'Memory writing is disabled for this chat';

  @override
  String get memoryDistillNoModel =>
      'No usable summary model is available for this chat';

  @override
  String get memoryDistillBusy =>
      'Memory distillation is already running for this chat';

  @override
  String get memoryDistillCancelled =>
      'Memory distillation was cancelled because chat settings changed';

  @override
  String get memoryDistillConflict =>
      'The chat or memory changed during distillation. Try again';

  @override
  String memoryDistillProcessed(int count) {
    return 'Checked $count messages. No memory changes were needed';
  }

  @override
  String get memoryDistillSharedModelHint =>
      'Used by history compaction and memory distillation';

  @override
  String get memoryClearChat => 'Clear this role\'s memory & monologue';

  @override
  String get proactiveNotifTap => 'You have a reminder';

  @override
  String get proactiveLimitsFooter =>
      'Urgent reminders still pass through quiet hours. Consecutive cap resets as soon as you reply.';

  @override
  String proactiveRemindersHeader(int count) {
    return 'Pending reminders ($count)';
  }

  @override
  String get proactiveRemindersFooter =>
      'Reminders scheduled by your assistants via remind. Tap send to trigger now or trash to cancel.';

  @override
  String get proactiveRemindersEmpty => 'No pending reminders';

  @override
  String get personaProactiveFreqTitle => 'Check-in frequency';

  @override
  String get personaProactiveOff => 'Off';

  @override
  String get personaProactiveOffSub =>
      'Never initiates unprompted (reminders still work)';

  @override
  String get personaProactiveOccasional => 'Occasional';

  @override
  String get personaProactiveOccasionalSub =>
      'Naturally reaches out after 8–20 hours of silence';

  @override
  String get personaProactiveFrequent => 'Frequent';

  @override
  String get personaProactiveFrequentSub =>
      'Checks in gently after 40–90 minutes of silence';

  @override
  String get webSearchTitle => 'Web search';

  @override
  String get webSearchKeylessTag => 'Keyless';

  @override
  String get webSearchEnabled => 'Enable web search & fetch';

  @override
  String get webSearchEnabledSub =>
      'Mount standalone web_search and web_fetch tools';

  @override
  String get webSearchFooter =>
      'Completely free with no API key required. Works across both plain and humanized chats.';

  @override
  String get webSearchEngineHeader => 'Search engine';

  @override
  String get webSearchExaDesc =>
      'Exa (keyless): high-precision semantic search with clean highlights. Best for news, docs, and technical queries.';

  @override
  String get webSearchJsFallback => 'JS page fallback via Exa';

  @override
  String get webSearchJsFallbackSub =>
      'When direct fetch hits an empty SPA or 403, automatically read via Exa';

  @override
  String get webSearchToolsHeader => 'Tool permissions';

  @override
  String get webSearchTestBtn => 'Test search';

  @override
  String get webSearchTesting => 'Searching…';

  @override
  String get webSearchTestResultHeader => 'Test result';

  @override
  String get toolDescWebSearch =>
      'Search the live web for facts, news, and links';

  @override
  String get toolDescWebFetch =>
      'Fetch and extract clean Markdown from a web page URL';

  @override
  String get dataBackupExportKeysMessage =>
      'Include your AI API keys in this backup file? Keys are useful when moving to a new device, but should not be shared or uploaded to untrusted storage.';

  @override
  String get dataBackupExportWithoutKeys => 'Export without API keys';

  @override
  String get dataBackupExportWithKeys => 'Export with API keys';

  @override
  String get memoryLock => 'Lock';

  @override
  String get memoryUnlock => 'Unlock';

  @override
  String get memoryPin => 'Keep in prompt';

  @override
  String get memoryUnpin => 'Remove from prompt';

  @override
  String get memoryTriggersTitle => 'Trigger keywords';

  @override
  String get memoryTriggersHint =>
      'Optional keywords, one per line or comma-separated (e.g. coffee, allergy)';

  @override
  String get personaMemoryAccess => 'Memory access';

  @override
  String get personaMemoryFull => 'Full access';

  @override
  String get personaMemoryReadGlobal => 'Read shared memory';

  @override
  String get personaMemoryIsolated => 'Role only';

  @override
  String get personaMemoryOff => 'Off';

  @override
  String get recallTitle => 'Memory & Recall';

  @override
  String get recallEnabled => 'Enable memory';

  @override
  String get recallEnabledHint => 'Use and update memories in chats';

  @override
  String get recallManage => 'Manage cards';

  @override
  String get recallDefaultAccess => 'New role access';

  @override
  String get recallEngineGroup => 'Retrieval & budget';

  @override
  String get recallHybridMode => 'Hybrid vector retrieval';

  @override
  String get recallHybridOn => 'BM25 + vectors · RRF';

  @override
  String get recallHybridOff => 'BM25 · CJK bi-grams only';

  @override
  String get recallBackendLexical => 'BM25 · CJK bi-grams';

  @override
  String get recallBackendHybrid => 'BM25 + on-device vectors · RRF';

  @override
  String get recallMinCosine => 'Minimum vector similarity';

  @override
  String get recallVectorWeight => 'Vector fusion weight';

  @override
  String get recallBackend => 'Backend';

  @override
  String get recallVectorModel => 'BGE-small-zh-v1.5 · Q8_0 · CLS · 512';

  @override
  String get recallVectorRun => 'Install and benchmark on this device';

  @override
  String get recallVectorRebuild => 'Rebuild vector index';

  @override
  String recallVectorCoverage(int indexed, int eligible) {
    return 'Indexed $indexed / $eligible cards';
  }

  @override
  String get recallVectorUnload => 'Unload and remove model';

  @override
  String get recallVectorIdle =>
      'Bundled model · lazy load · single native worker';

  @override
  String get recallTopK => 'Top-K';

  @override
  String get recallTopKHint => 'Maximum results per turn';

  @override
  String get recallBudget => 'Recall Budget';

  @override
  String get recallBudgetHint => 'Characters per turn, including lore';

  @override
  String get recallMinScore => 'Min Score';

  @override
  String get recallMinScoreHint => 'Skip matches below this score';

  @override
  String get recallBoost => 'Trigger Boost';

  @override
  String get recallBoostHint => 'Weight of explicit trigger matches';

  @override
  String get recallQuery => 'Min Query Chars';

  @override
  String get recallQueryHint => 'Skip shorter queries · 0 disables';

  @override
  String get recallPolicy => 'World books & distillation';

  @override
  String get recallLore => 'Keep triggered lore across turns';

  @override
  String get recallLoreHint => 'Ungrouped hits outside @D share the budget';

  @override
  String get recallAuto => 'Distill after compaction';

  @override
  String get recallAutoHint => 'Update cards in the background';

  @override
  String get recallBatch => 'Distill Batch';

  @override
  String get recallBatchHint => 'Messages per batch';

  @override
  String get recallRoleCap => 'Role Atom Cap';

  @override
  String get recallGlobalCap => 'Shared Atom Cap';

  @override
  String get recallCapacityReached => 'Capacity reached';

  @override
  String get toolContextEnabled => 'Injected into context and available';

  @override
  String get toolContextDisabled => 'Off and omitted from context';

  @override
  String get toolContextModuleOff => 'The parent capability is off';

  @override
  String get toolAskBeforeUse => 'Ask before use';

  @override
  String get humanPromptEnabled => 'Humanized prompts';

  @override
  String get humanPromptEnabledSub =>
      'Add conversational style and tone guidance';

  @override
  String get humanSplitEnabled => 'Structured replies and pacing engine';

  @override
  String get humanSplitEnabledSub =>
      'Parse reply tags and control splitting and pacing';

  @override
  String get humanToolsIndependent => 'Companion tools';

  @override
  String get humanToolsIndependentSub =>
      'Reminders and transfer cards work independently';
}
