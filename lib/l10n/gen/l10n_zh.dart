// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'l10n.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get tavernImport => '导入酒馆角色卡';

  @override
  String get tavernImportFailed => '无法导入角色卡，请检查文件格式。';

  @override
  String tavernImportPreviewEntries(int count) {
    return '$count 条世界书条目';
  }

  @override
  String get personaAdvancedHeader => '高级设置与能力';

  @override
  String get cardAdvancedInjection => '高级注入选项';

  @override
  String get tavernExport => '导出酒馆角色卡';

  @override
  String get tavernExportPng => 'PNG 角色卡';

  @override
  String get tavernExportJson => 'JSON 角色卡';

  @override
  String get personaExamplesHeader => '对话示例';

  @override
  String get personaExamplesHint => '每行一位说话者，例如 用户：你好';

  @override
  String get appTitle => '彼岸双生';

  @override
  String get actionOk => '确定';

  @override
  String get actionCancel => '取消';

  @override
  String get actionClear => '清空';

  @override
  String get actionDelete => '删除';

  @override
  String get actionDone => '完成';

  @override
  String get actionSave => '保存';

  @override
  String get actionRetry => '重试';

  @override
  String get actionCopy => '复制';

  @override
  String get actionAdd => '添加';

  @override
  String get actionRemove => '移除';

  @override
  String get actionDiscard => '放弃';

  @override
  String get accountTitle => '编辑资料';

  @override
  String get accountNameHeader => '你的名字';

  @override
  String get accountNameFooter => '填写你的名字，可选添加头像。下方的人设会保留各自的名称。';

  @override
  String get accountNameHint => '名字';

  @override
  String get accountBioHeader => '个人简介';

  @override
  String get accountBioFooter => '可以写几句关于自己的话。角色可能会读它，以便更好地了解你。';

  @override
  String get accountBioHint => '简介';

  @override
  String get accountPhotoFooter => '长按上方头像即可快速移除照片。';

  @override
  String get accountSetNewPhoto => '设置新照片';

  @override
  String get accountSetPhoto => '设置头像';

  @override
  String get accountRemovePhoto => '移除照片';

  @override
  String get accountRemovePhotoTitle => '移除照片';

  @override
  String get accountRemovePhotoMessage => '确定要移除你的头像吗？';

  @override
  String get accountPhotoRemoved => '照片已移除';

  @override
  String get accountPhotoActionSet => '设置照片';

  @override
  String get accountPhotoActionChange => '更换照片';

  @override
  String get accountOnlineFallback => '在线';

  @override
  String get accountNameEmptyPreview => '你的名字';

  @override
  String get accountNameRequired => '名字不能为空';

  @override
  String get accountDiscardTitle => '放弃更改？';

  @override
  String get accountDiscardMessage => '你的资料还有未保存的更改。';

  @override
  String get galleryUnavailable => '相册不可用';

  @override
  String get actionEdit => '编辑';

  @override
  String get aiTabProviders => '渠道';

  @override
  String get aiTitle => 'AI 配置';

  @override
  String get aiAddProvider => '添加渠道';

  @override
  String get aiNodeReasoning => '推理强度';

  @override
  String get aiNetTimeouts => '超时（毫秒）';

  @override
  String get aiDiagTitle => '请求日志';

  @override
  String get aiDiagRecord => '记录请求日志';

  @override
  String get aiDiagEmpty => '暂无请求日志';

  @override
  String get aiDiagCopyAll => '复制全部';

  @override
  String get aiDiagCopied => '请求日志已复制';

  @override
  String get aiCompactionHeader => '上下文压缩';

  @override
  String get aiCompactionAdvanced => '高级压缩参数';

  @override
  String get aiCompactionAdvancedSub => '触发水位、摘要长度与推理强度';

  @override
  String get aiNetworkAdvanced => '网络与诊断（高级）';

  @override
  String get aiNetworkAdvancedSub => '重试、超时、请求头与诊断日志';

  @override
  String get aiCompactionToggle => '压缩过长的对话';

  @override
  String get aiSummaryModel => '摘要模型';

  @override
  String get aiSummaryLength => '摘要长度';

  @override
  String get aiCompactTestTitle => '测试压缩';

  @override
  String get aiCompactTestChats => '选一个会话';

  @override
  String get aiCompactTestFooter =>
      '现在就把这个会话摘要掉，走的是回复时同一条路径，并写入下一轮回复会用的压缩点。会消耗一次摘要模型的请求。';

  @override
  String get aiCompactTestNoChats => '还没有会话';

  @override
  String get aiCompactTestCompacted => '已压缩';

  @override
  String get aiCompactTestReport => '本次结果';

  @override
  String get aiCompactTestReportFooter =>
      '这段摘要就是模型被告知的「之前聊过什么」。超预算时按句子边界裁掉，不会拦腰截断。';

  @override
  String get aiCompactTestBefore => '压缩前';

  @override
  String get aiCompactTestAfter => '压缩后';

  @override
  String get aiCompactTestSummary => '摘要';

  @override
  String aiCompactTestTarget(String chars) {
    return '预算 $chars';
  }

  @override
  String get aiCompactTestFolded => '消息';

  @override
  String get aiCompactTestKeptNote => '左边被摘要，右边原样保留';

  @override
  String get aiCompactTestModel => '摘要模型';

  @override
  String aiCompactTestWindow(String window) {
    return '上下文窗口 $window';
  }

  @override
  String get aiCompactTestDuration => '耗时';

  @override
  String get aiCompactTestTrigger => '超过 75% 阈值';

  @override
  String get aiCompactTestFired => '本该自动触发';

  @override
  String get aiCompactTestIdle => '未到阈值';

  @override
  String aiCompactTestFailed(String reason) {
    return '失败：$reason';
  }

  @override
  String get aiCompactTestClear => '清掉这个压缩点';

  @override
  String get aiCompactTestClearFooter => '丢掉摘要，下次测试就从完整记录重新开始。';

  @override
  String get aiSummaryModelPickerTitle => '用于生成摘要的模型';

  @override
  String get aiSamplingHeader => '采样';

  @override
  String get aiSamplingFooter => '聊天里不会显示任何模型细节。';

  @override
  String get aiTemperature => '温度';

  @override
  String get aiTempDeterministic => '稳定';

  @override
  String get aiTempFocused => '专注';

  @override
  String get aiTempBalanced => '均衡';

  @override
  String get aiTempLoose => '奔放';

  @override
  String get aiMaxOutput => '最大输出';

  @override
  String get aiModelDefault => '默认模型';

  @override
  String get aiUseCatalogDefault => '使用目录默认值';

  @override
  String get aiSummaryNoNodes => '模型池里还没有模型';

  @override
  String get aiSummaryNoKey => '未配置 API 密钥';

  @override
  String get aiTokensUnknown => '未知';

  @override
  String get tabChats => '聊天';

  @override
  String get tabSettings => '设置';

  @override
  String get tabProfile => '我的';

  @override
  String get chatsTitle => '聊天';

  @override
  String get chatsSearchHint => '搜索';

  @override
  String get chatsEmptyTitle => '还没有聊天';

  @override
  String get chatsEmptySub => '创建一个人设，开始聊天。';

  @override
  String get chatsNewPersona => '新建人设';

  @override
  String get chatsMenuReadAll => '全部已读';

  @override
  String get chatsRowTyping => '正在输入';

  @override
  String get chatsRowDraft => '草稿：';

  @override
  String get chatsRowEmpty => '还没有消息';

  @override
  String get chatsRowYou => '你：';

  @override
  String get menuPin => '置顶';

  @override
  String get menuUnpin => '取消置顶';

  @override
  String get menuMute => '免打扰';

  @override
  String get menuUnmute => '取消免打扰';

  @override
  String get menuMarkAsRead => '标为已读';

  @override
  String get menuClearHistory => '清空记录';

  @override
  String get menuDeleteChat => '删除聊天';

  @override
  String get dialogClearHistoryTitle => '清空聊天记录';

  @override
  String dialogClearHistoryMessage(String personaName) {
    return '删除 $personaName 中的所有消息？';
  }

  @override
  String get dialogDeleteChatTitle => '删除聊天';

  @override
  String dialogDeleteChatMessage(String personaName) {
    return '这会移除 $personaName 及其聊天记录。';
  }

  @override
  String get chatEmptyPill => '这里还没有消息...';

  @override
  String get chatSearchHint => '搜索消息';

  @override
  String get chatSearchNoResults => '无结果';

  @override
  String chatSearchCount(int index, int total) {
    return '第 $index 条，共 $total 条';
  }

  @override
  String get chatSearchModeChat => '对话';

  @override
  String get chatSearchModeList => '列表';

  @override
  String get chatStatusTyping => '正在输入';

  @override
  String get chatStatusBot => '机器人';

  @override
  String get chatMenuReply => '回复';

  @override
  String get chatMenuCopy => '复制';

  @override
  String get chatMenuRegenerate => '重新生成';

  @override
  String get chatMenuDelete => '删除';

  @override
  String get toastMessageCopied => '消息已复制';

  @override
  String get headerMenuSearch => '搜索';

  @override
  String get headerMenuViewProfile => '查看资料';

  @override
  String get headerMenuEditPersona => '编辑人设';

  @override
  String get headerMenuMutedSub => '通知已关闭';

  @override
  String get headerMenuLockPersona => '锁定我的人设';

  @override
  String get headerMenuClearHistory => '清除记录';

  @override
  String get headerMenuDeleteChat => '删除对话';

  @override
  String get dialogClearHistoryHereTitle => '清空聊天记录';

  @override
  String get dialogClearHistoryHereMessage => '删除此聊天中的所有消息？';

  @override
  String get dialogDeleteChatHereTitle => '删除聊天';

  @override
  String get lockSheetTitle => '锁定我的人设';

  @override
  String get lockSheetSub => '此聊天始终以你选择的卡片身份回复。';

  @override
  String get lockSheetUnnamed => '未命名';

  @override
  String get lockSheetNone => '不锁定';

  @override
  String get lockSheetNoneSub => '使用「我的账号」里选中的卡片';

  @override
  String get lockSheetEmpty => '还没有人设卡片。到「我的账号」里创建一张。';

  @override
  String get settingsTitle => '设置';

  @override
  String get settingsAccount => '我的账号';

  @override
  String get settingsAccountSub => '名称和简介';

  @override
  String get settingsAi => 'AI';

  @override
  String get settingsAiSubNone => '模型池里没有模型';

  @override
  String get settingsAppearance => '聊天外观';

  @override
  String get settingsAppearanceSub => '夜间模式、字号、圆角';

  @override
  String get settingsNotifications => '通知';

  @override
  String get settingsVibrationOn => '振动已开启';

  @override
  String get settingsVibrationOff => '振动已关闭';

  @override
  String get settingsData => '数据与存储';

  @override
  String settingsDataSub(int chats, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      chats,
      locale: localeName,
      other: '$chats 个聊天',
      one: '1 个聊天',
    );
    return '$_temp0 · 媒体 $size';
  }

  @override
  String get settingsAbout => '关于';

  @override
  String get aboutLinkFailed => '无法打开链接';

  @override
  String settingsAboutSub(String version) {
    return '版本 $version';
  }

  @override
  String get aboutSourceCode => '源代码';

  @override
  String get aboutCommunity => '交流群';

  @override
  String get aboutQqGroup => 'QQ 群';

  @override
  String get aboutAcknowledgements => '鸣谢';

  @override
  String get aboutThanksKelivo => 'ToolCall 参考';

  @override
  String get aboutThanksSillyTavern => '人设卡参考';

  @override
  String get aboutLicenses => '开源许可证';

  @override
  String get aboutLicensesSub => '以下是本应用随包发布的库，各自遵循其许可证，全文见各自的仓库。';

  @override
  String get aboutDepArchive => '压缩工作区和备份文件';

  @override
  String get aboutDepAsync => '合并工作区事件流';

  @override
  String get aboutDepCharacters => '字形簇，用于正确计算文本宽度';

  @override
  String get aboutDepCrypto => '校验下载和备份附件，并为 S3 请求签名';

  @override
  String get aboutDepFfi => '为端侧向量推理分配原生内存';

  @override
  String get aboutDepFilePicker => '文件与音频选择';

  @override
  String get aboutDepFlutterLocalNotifications => '本地通知';

  @override
  String get aboutDepFlutterMathFork => '气泡内渲染 LaTeX';

  @override
  String get aboutDepFlutterSvg => '服务商图标与矢量图标';

  @override
  String get aboutDepFlutterTts => '使用系统语音朗读聊天消息';

  @override
  String get aboutDepHighlight => '代码预览的语法数据';

  @override
  String get aboutDepHttp => 'OpenAI 兼容接口请求';

  @override
  String get aboutDepImage => '缩放和转码图片附件';

  @override
  String get aboutDepXml => '从办公文档和 EPUB 电子书中提取文字';

  @override
  String get aboutDepImagePicker => '拍照和选择媒体附件';

  @override
  String get aboutDepImagePickerAndroid => '使用 Android 系统照片选择器添加附件';

  @override
  String get aboutDepIntl => '日期与数字格式化';

  @override
  String get aboutDepJustAudio => '播放远程语音服务生成的音频';

  @override
  String get aboutDepPath => '工作区沙箱中的路径运算';

  @override
  String get aboutDepPathProvider => '应用目录，用于表情与导出文件';

  @override
  String get aboutDepSharedPreferences => '设置与聊天记录存储';

  @override
  String get aboutDepSqflite => '消息历史与会话分页';

  @override
  String get aboutDepTerminalView => '工作区终端的 VT100 解析与渲染，内置分支';

  @override
  String get aboutDepTimezone => '日程消息的时区数据';

  @override
  String get aboutDepUrlLauncher => '打开本页的链接';

  @override
  String get aboutDepVideoPlayer => '聊天气泡中的视频播放';

  @override
  String get aboutDepWebview => '离线渲染聊天 HTML 卡片和文件预览';

  @override
  String get aboutDepWebviewAndroid => '禁止 Android WebView 预览访问网络';

  @override
  String get aboutDepWorkmanager => '应用被杀后的后台送达';

  @override
  String get aboutContributors => '贡献者';

  @override
  String aboutContributions(int n) {
    return '$n 次贡献';
  }

  @override
  String get aboutContributorsFailed => '加载失败，点击重试。';

  @override
  String get settingsContributorsThanks => '感谢所有贡献者';

  @override
  String get previewSampleIncoming => '早上好！今天有什么可以帮你的？';

  @override
  String get previewSampleOutgoing => '讲讲 transformers 是怎么工作的';

  @override
  String get settingsLanguage => '语言';

  @override
  String get settingsLanguageSystem => '跟随系统';

  @override
  String get languageEnglish => 'English';

  @override
  String get languageChineseSimplified => '简体中文';

  @override
  String get languageChineseTraditional => '繁體中文';

  @override
  String get appearanceTheme => '主题';

  @override
  String get wallpaperHeader => '聊天壁纸';

  @override
  String get wallpaperRow => '壁纸';

  @override
  String get wallpaperDefault => '默认';

  @override
  String get wallpaperChoose => '选择图片';

  @override
  String get wallpaperNone => '纯色渐变';

  @override
  String get wallpaperFollowGlobal => '跟随全局';

  @override
  String get wallpaperBlur => '模糊壁纸';

  @override
  String get wallpaperBlurSub => '让气泡在照片上依然清晰';

  @override
  String get wallpaperColorHeader => '壁纸取色';

  @override
  String get wallpaperColorFooter => '选一个颜色，用于强调色和你发出的气泡。';

  @override
  String get wallpaperNoColors => '这张图没有可取的颜色';

  @override
  String get wallpaperBubbleGrad => '气泡渐变';

  @override
  String get wallpaperBubbleGradSubtle => '轻微';

  @override
  String get wallpaperBubbleGradMedium => '适中';

  @override
  String get wallpaperBubbleGradStrong => '明显';

  @override
  String get wallpaperBubbleGradSub => '控制你发出的气泡从上到下的深浅跨度。';

  @override
  String get wallpaperChatTitle => '本会话壁纸';

  @override
  String get appearanceNightMode => '夜间模式';

  @override
  String get appearancePreview => '消息预览';

  @override
  String get appearanceTextSize => '消息字号';

  @override
  String get appearanceSize => '字号';

  @override
  String get appearanceCorners => '消息圆角';

  @override
  String get appearanceRadius => '圆角';

  @override
  String get appearanceReset => '恢复默认';

  @override
  String get notifAlerts => '提醒';

  @override
  String get notifVibrate => '回复时振动';

  @override
  String get notifVibrateSub => '收到回答时轻震一下';

  @override
  String get notifCountMuted => '统计勿扰对话';

  @override
  String get notifCountMutedSub => '把它们计入标签页角标';

  @override
  String get notifFooter => '每个对话也可以从它的菜单或资料页里设为勿扰。';

  @override
  String get dataUsage => '用量';

  @override
  String get dataChats => '对话';

  @override
  String get dataMessages => '消息';

  @override
  String get dataMedia => '媒体与文件';

  @override
  String get dataClear => '清除';

  @override
  String get dataClearSearch => '清除搜索记录';

  @override
  String get dataClearMedia => '清除媒体与文件';

  @override
  String get dataClearMediaTitle => '清除媒体';

  @override
  String get dataClearMediaMessage => '所有对话中的照片、文件和音乐都会被删除。';

  @override
  String get dataClearAll => '清除所有对话';

  @override
  String get dataClearAllTitle => '清除所有对话';

  @override
  String get dataClearAllMessage => '这会删除所有聊天里的每一条消息，人设会保留。';

  @override
  String get dataBackup => '备份';

  @override
  String get dataBackupExportSub => '对话、人设、世界书、技能、表情包、记忆与设置';

  @override
  String get dataBackupImportSub => '从之前导出的文件恢复';

  @override
  String dataBackupRestored(int chats, int messages) {
    return '$chats 个会话，$messages 条消息';
  }

  @override
  String get dataBackupNothing => '这个文件里没有可恢复的内容';

  @override
  String get dataBackupSaved => '备份已保存';

  @override
  String get dataBackupSaveFailed => '无法保存文件';

  @override
  String get dayToday => '今天';

  @override
  String get dayYesterday => '昨天';

  @override
  String get emojiNothingFound => '没有找到';

  @override
  String get personaDiscardExisting => '你对这个人设的修改将会丢失。';

  @override
  String get personaDiscardNew => '这个人设还没有创建。';

  @override
  String get personaNameHeader => '名称';

  @override
  String get personaNameHint => '人设名称';

  @override
  String get personaAboutHeader => '关于';

  @override
  String get personaAboutFooter => '显示在资料页上的一句话，不会发送给模型。';

  @override
  String get personaInstructionsHeader => '指令';

  @override
  String get personaInstructionsFooter => '这段内容会成为本聊天中每一次请求的系统提示词。';

  @override
  String get personaInstructionsHint => '你希望 AI 如何表现？';

  @override
  String get personaGreetingHeader => '问候';

  @override
  String get personaGreetingFooter => '可选。打开聊天时会作为第一条消息发送。';

  @override
  String get personaGreetingHint => '人设的第一条消息';

  @override
  String get personaSave => '保存修改';

  @override
  String get personaCreate => '创建人设';

  @override
  String get personaTemplatesHeader => '从模板开始';

  @override
  String get personaAppearanceHeader => '外观';

  @override
  String get personaAppearanceFooterPhoto => '设置照片后，所有显示头像的地方都会用照片代替表情符号。';

  @override
  String get personaAppearanceFooterColor => '这个颜色用于头像和资料页封面。';

  @override
  String get personaPhotoTitle => '照片';

  @override
  String get personaPhotoTitleEmpty => '资料照片';

  @override
  String get personaPhotoSubFull => '点击更换，长按移除';

  @override
  String get personaPhotoSubEmpty => '添加一张照片，或者沿用下面的颜色';

  @override
  String get personaChoose => '选择';

  @override
  String get personaModelForThis => '该人设使用的模型';

  @override
  String get personaModelGlobal => '全局';

  @override
  String get personaModelGlobalSub => '跟随全局模型池设置';

  @override
  String get personaModelFooterOverride => '关闭后，这个模型失败会直接结束回复，不再回退到全局模型池。';

  @override
  String get personaModelFooterGlobal =>
      '全局模式下使用「设置 > AI」里的模型池。选一个模型就能让人设单独使用它。';

  @override
  String get personaModelGlobalChain => '全局模型池';

  @override
  String get personaModelOnlyThis => '仅此人设';

  @override
  String get personaModelFollowsSettings => '跟随「设置 > AI」';

  @override
  String get personaModelChange => '更改';

  @override
  String get personaModelFallback => '失败时回退到全局模型池';

  @override
  String get personaModelUseGlobal => '使用全局模型池';

  @override
  String get presetAssistantBio => '沉稳冷静的万能帮手';

  @override
  String get presetCoderBio => '以读堆栈信息为乐';

  @override
  String get presetTranslatorBio => '中英双向翻译';

  @override
  String get presetWriterBio => '把每句话都精炼一遍';

  @override
  String get presetTutorBio => '像朋友一样讲给你听';

  @override
  String get codeGeneric => '代码';

  @override
  String get toastCodeCopied => '代码已复制';

  @override
  String get searchFilterAll => '全部';

  @override
  String get searchRecent => '最近';

  @override
  String get searchPeople => '人';

  @override
  String get searchNoResultsTitle => '没有结果';

  @override
  String get searchEmptyBody => '还没有分享过这类内容。';

  @override
  String searchNoResultsBody(String query) {
    return '没有找到与“$query”相关的结果，换个词再试试。';
  }

  @override
  String get profileButtonEdit => '编辑';

  @override
  String get profileButtonShare => '分享';

  @override
  String get profileButtonMessage => '发消息';

  @override
  String get profileButtonSearch => '搜索';

  @override
  String get profileCopied => '资料已复制';

  @override
  String get profileLabelName => '名称';

  @override
  String get profileLabelBio => '简介';

  @override
  String get profileLabelPersonaCard => '人设卡片';

  @override
  String get profileLabelActivity => '动态';

  @override
  String get profileLabelAbout => '关于';

  @override
  String get profileLabelInstructions => '指令';

  @override
  String get profileLabelModel => '模型';

  @override
  String get profileLabelNotifications => '通知';

  @override
  String get profileBioEmpty => '写几句关于自己的话';

  @override
  String get profileCardEmpty => '告诉 AI 你是谁';

  @override
  String profileActivity(int chats, int sent) {
    String _temp0 = intl.Intl.pluralLogic(
      chats,
      locale: localeName,
      other: '$chats 个对话',
      one: '1 个对话',
    );
    String _temp1 = intl.Intl.pluralLogic(
      sent,
      locale: localeName,
      other: '已发送 $sent 条',
      one: '已发送 1 条',
    );
    return '$_temp0 · $_temp1';
  }

  @override
  String get profileOn => '开';

  @override
  String get profileOff => '关';

  @override
  String get profileHeaderTyping => '正在输入...';

  @override
  String toastCopiedLabel(String label) {
    return '已复制$label';
  }

  @override
  String get profileTabMedia => '媒体';

  @override
  String get profileTabFiles => '文件';

  @override
  String get profileTabMusic => '音乐';

  @override
  String get profileTabLinks => '链接';

  @override
  String get profileSharedEmptyMedia => '还没有媒体';

  @override
  String get profileSharedEmptyFiles => '还没有文件';

  @override
  String get profileSharedEmptyMusic => '还没有音乐';

  @override
  String get profileSharedEmptyLinks => '还没有链接';

  @override
  String get msgLeadPhoto => '照片';

  @override
  String get msgLeadMusic => '音乐';

  @override
  String get msgLeadVideo => '视频';

  @override
  String get msgLeadContact => '联系人';

  @override
  String get msgLeadPoll => '投票';

  @override
  String get msgLeadSticker => '表情';

  @override
  String get attachAudioFallback => '音频';

  @override
  String get attachFileFallback => '文件';

  @override
  String get attachLocationTitle => '位置';

  @override
  String get attachLocationCopied => '坐标已复制';

  @override
  String get attachNoPhone => '没有电话号码';

  @override
  String get pollKindQuiz => '问答';

  @override
  String get pollKindPublic => '公开投票';

  @override
  String get pollKindAnonymous => '匿名投票';

  @override
  String pollKindMultiple(String kind) {
    return '$kind · 多选';
  }

  @override
  String get askKind => '提问 · 点击作答';

  @override
  String get askKindMulti => '提问 · 可多选，选完提交';

  @override
  String get askDone => '已回答';

  @override
  String get askSkipped => '已跳过';

  @override
  String get askOtherHint => '或者自己写…';

  @override
  String get askSubmit => '提交';

  @override
  String get askSkip => '跳过';

  @override
  String photoCounter(int index, int total) {
    return '第 $index 张，共 $total 张';
  }

  @override
  String get profileFileFallback => '文件';

  @override
  String get errorAuth => 'API 密钥无效或没有访问权限';

  @override
  String get errorQuota => '服务商额度已用尽';

  @override
  String get errorRate => '被服务商限流';

  @override
  String get errorContextOverflow => '上下文比模型的窗口更长';

  @override
  String get errorServer => '服务商返回了一个错误';

  @override
  String get errorNetwork => '网络连接失败';

  @override
  String get errorAborted => '生成已停止';

  @override
  String get errorEmpty => '模型没有返回内容';

  @override
  String get aiErrBadRequest => '提供商拒绝了该请求';

  @override
  String get aiErrNotFound => '找不到模型或端点';

  @override
  String get aiErrTimeout => '请求超时';

  @override
  String get aiErrProbeInFlight => '正在尝试恢复连接';

  @override
  String aiErrHtml(int status) {
    return '网关返回了 HTML 页面（状态码 $status）';
  }

  @override
  String aiErrRouteProviderMissing(String target) {
    return '$target：服务商已不存在';
  }

  @override
  String aiErrRouteProviderDisabled(String target) {
    return '$target：服务商已停用';
  }

  @override
  String aiErrRouteNoKey(String target) {
    return '$target：缺少可用的 API Key';
  }

  @override
  String get errorUnknown => '请求失败';

  @override
  String errorStoppedEarly(String reason) {
    return '提前停止：$reason';
  }

  @override
  String get loopOutputTruncated => '回复已达到本次输出上限，可能没有写完。';

  @override
  String get loopSteeringApplied => '已收到新指令，正在调整当前回复。';

  @override
  String pluralVotes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 票',
      one: '1 票',
      zero: '还没有投票',
    );
    return '$_temp0';
  }

  @override
  String pluralChars(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个字符',
    );
    return '$_temp0';
  }

  @override
  String pluralTokens(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个 token',
    );
    return '$_temp0';
  }

  @override
  String pluralMessages(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 条消息',
    );
    return '$_temp0';
  }

  @override
  String get cardCreate => '创建卡片';

  @override
  String get cardDeleteThisCard => '此卡片';

  @override
  String get cardDeleteTitle => '删除卡片';

  @override
  String get cardDeleted => '卡片已删除';

  @override
  String get cardDescHint => '你是谁、你怎么说话、你喜欢什么';

  @override
  String get cardDuplicate => '复制';

  @override
  String get cardDuplicated => '卡片已复制';

  @override
  String get cardEditing => '编辑卡片';

  @override
  String get cardEmptyBody => '创建一张人设卡片，让 AI 知道你是谁。';

  @override
  String get cardEmptyTitle => '还没有人设卡片';

  @override
  String get cardFieldDescription => '描述';

  @override
  String get cardFieldName => '名称';

  @override
  String get cardFieldNameHint => 'AI 对你的称呼';

  @override
  String get cardFieldTitle => '标题';

  @override
  String get cardFieldTitleHint => '仅在列表中显示';

  @override
  String get cardInfoFooter => '每次请求都会把这段描述一并发送给模型。';

  @override
  String get cardNew => '新建卡片';

  @override
  String get cardPlaceholdersHint => '使用 user 和 char 占位符。';

  @override
  String get cardPositionTitle => '在提示词中的位置';

  @override
  String get cardRoleTitle => '注入消息的角色';

  @override
  String get posAtDepth => '按深度插入';

  @override
  String get posAtDepthSub => '从最新一条往回数，插入到几条消息之前';

  @override
  String get posBottomNote => '底部备注';

  @override
  String get posBottomNoteSub => '对话开始前读到的最后一段内容';

  @override
  String get posInPrompt => '并入提示词';

  @override
  String get posInPromptSub => '合并进系统提示词';

  @override
  String get posNone => '关闭';

  @override
  String get posNoneSub => '不会发送这张卡片';

  @override
  String get posTopNote => '顶部备注';

  @override
  String get posTopNoteSub => '在其他所有内容之前';

  @override
  String get roleAssistant => '助手';

  @override
  String get roleSystem => '系统';

  @override
  String get roleUser => '用户';

  @override
  String cardDeleteMessage(String name) {
    return '删除 $name？此操作无法撤销。';
  }

  @override
  String msgRecalled(String name) {
    return '$name 撤回了一条消息';
  }

  @override
  String get msgEdited => '已编辑';

  @override
  String get msgPinned => '已置顶的消息';

  @override
  String get traceThinking => '思考';

  @override
  String get traceThinkingNow => '思考中…';

  @override
  String traceThoughtFor(String seconds) {
    return '思考了 $seconds';
  }

  @override
  String get traceFailed => '失败';

  @override
  String get traceArguments => '参数';

  @override
  String get traceResult => '结果';

  @override
  String traceSeconds(String value) {
    return '${value}s';
  }

  @override
  String get statusOnline => '在线';

  @override
  String get searchGeneric => '搜索';

  @override
  String get inputMessageHint => '消息';

  @override
  String get aiReplyTitle => 'AI 回复';

  @override
  String get aiReplyMarkdown => 'Markdown';

  @override
  String get aiReplyMarkdownSub => '气泡里渲染加粗、代码块、公式与链接；关闭后按纯文本显示';

  @override
  String get aiReplyAgentPassUnlimited => '无限制';

  @override
  String get aiReplyAgentPassUnlimitedSub => '一直执行工具轮次，直到模型自己停下';

  @override
  String aiReplyAgentPassRounds(int count) {
    return '$count 轮';
  }

  @override
  String get aiReplyPersonaFooter =>
      '人设卡片可以为单个聊天单独覆盖「详细流程 / 思考 / 工具」显示开关；选择跟随全局则沿用上方设置。';

  @override
  String get aiReplySummaryThinking => '思考';

  @override
  String get aiReplySummaryNone => '仅结果';

  @override
  String get personaReplyUseGlobal => '使用「设置」里的全局开关';

  @override
  String get personaReplyAlwaysOn => '该人设始终开启';

  @override
  String get personaReplyAlwaysOff => '该人设始终关闭';

  @override
  String get personaReplyFollowingGlobal => '跟随全局开关';

  @override
  String get personaReplyFollowGlobal => '跟随全局';

  @override
  String get personaReplyFooter =>
      '仅为该人设覆盖「设置 > 对话与回复」里的流程显示开关，只改变你在这个聊天中看到的内容，不影响人设说话方式。';

  @override
  String get chatEditMessageTitle => '编辑消息';

  @override
  String get chatEditHistoryTitle => '编辑记录';

  @override
  String get chatEditCurrentMark => '当前';

  @override
  String chatWalletOpened(String amount) {
    return '已拆开 ¥$amount';
  }

  @override
  String chatWalletReceived(String amount) {
    return '已收到 ¥$amount';
  }

  @override
  String get walletRedPacket => '红包';

  @override
  String get walletTransfer => '转账';

  @override
  String get walletReceived => '已收';

  @override
  String get walletReturned => '已退回';

  @override
  String get walletWaitingOpen => '等待拆开';

  @override
  String get walletTapOpen => '点击拆开';

  @override
  String get walletBestWishes => '恭喜发财';

  @override
  String get walletNoNote => '暂无留言';

  @override
  String get stickerSettingsTitle => '表情';

  @override
  String get stickerMyStickers => '我的表情';

  @override
  String get stickerFavorites => '收藏';

  @override
  String get stickerEmptyPanel => '暂时还是空的，你发的 GIF 和梗图都会存在这里';

  @override
  String get stickerSearchHint => '搜索名称、情绪、标签';

  @override
  String get stickerRecent => '最近';

  @override
  String get stickerSelectAll => '全选';

  @override
  String get stickerEmptyLibrary => '这里还没有内容。点 + 添加一个，或者让助手自动保存你发的梗图。';

  @override
  String get stickerLibraryFooter =>
      '点一下表情可编辑、加标签或删除，长按可选中多个并一次处理。助手会按情绪和语境从中挑选。';

  @override
  String stickerCountSelected(int count) {
    return '已选 $count 个';
  }

  @override
  String get stickerBatchActions => '批量操作';

  @override
  String get stickerBatchMove => '移动到分类';

  @override
  String stickerBatchDeleteTitle(int count) {
    return '删除 $count 个表情？';
  }

  @override
  String get stickerBatchUndo => '此操作无法撤销。';

  @override
  String stickerBatchNow(String category) {
    return '当前：$category';
  }

  @override
  String get stickerAddTitle => '添加表情';

  @override
  String get stickerAddGallery => '相册';

  @override
  String get stickerAddUrl => '链接';

  @override
  String get stickerEmotionOptional => '情绪词（可选）';

  @override
  String get stickerEmotionExample => '例如 lol、无语';

  @override
  String get stickerFieldName => '名称';

  @override
  String get stickerFieldEmotion => '情绪';

  @override
  String get stickerFieldTags => '标签，用逗号分隔';

  @override
  String get stickerFieldCategory => '分类';

  @override
  String get stickerLink => '链接';

  @override
  String get stickerUnfavorite => '取消收藏';

  @override
  String get stickerFavorite => '收藏';

  @override
  String get stickerAiBadge => 'AI';

  @override
  String get humanTitle => '拟人化';

  @override
  String get humanSubtitle => '正在输入、主动发信、表情、记忆';

  @override
  String get humanFooter =>
      '自然拆气泡、拟真打字节奏、零往返内联表情与引用、外部记忆、内心独白与主动发信。关闭后回到朴素流式助手。';

  @override
  String get humanEnabled => '拟人化模式';

  @override
  String get humanProactive => '主动发信';

  @override
  String get humanStickersRow => '表情';

  @override
  String get humanMemoryRow => '长期记忆';

  @override
  String get humanToolsHeader => '工具';

  @override
  String get humanDataHeader => '数据与进阶';

  @override
  String get humanBrHeader => '多气泡拆分';

  @override
  String get humanBrFooter => '开启后，普通换行即可分隔气泡。停顿与打字时长全部由应用计算，模型不写任何标签。';

  @override
  String get humanBrToggle => '按换行自动拆分';

  @override
  String get humanBrPause => '基础停顿';

  @override
  String get humanPauseMode => '停顿计算方式';

  @override
  String get humanPauseByLength => '按字数自动估算';

  @override
  String get humanPauseFixed => '固定间隔';

  @override
  String get humanReplyDelay => '首条消息前的读消息时间';

  @override
  String get humanPaceScale => '消息间停顿倍率';

  @override
  String get humanRandomHeader => '随机性';

  @override
  String get humanRandomFooter => '调整气泡停顿倍率、打字节奏抖动与标点松弛度，让回复更接近真人打字手感。';

  @override
  String get humanTypingSpread => '正在输入速度的浮动范围';

  @override
  String get humanPunctStyle => '标点风格';

  @override
  String get humanPunctNormal => '标准';

  @override
  String get humanPunctLoose => '随意';

  @override
  String get humanPunctMinimal => '极简';

  @override
  String get humanStickerFreq => '发送表情的频率';

  @override
  String get humanStickerOnly => '允许只发表情的回复';

  @override
  String get humanStickerHeader => '表情';

  @override
  String get proactiveFooter => '控制 AI 定时提醒与各角色的主动关心。关闭后将彻底静默。';

  @override
  String get proactiveToggle => '允许主动发信';

  @override
  String get proactiveLimits => '限制';

  @override
  String get proactiveMaxConsecutive => '最多连续几条未回复';

  @override
  String get proactiveQuiet => '免打扰时段';

  @override
  String get proactiveQuietFrom => '免打扰开始';

  @override
  String get proactiveQuietUntil => '免打扰结束';

  @override
  String get schedDue => '到期';

  @override
  String get schedUrgent => '紧急';

  @override
  String schedRemaining(int minutes, int seconds) {
    return '$minutes 分 $seconds 秒';
  }

  @override
  String get humanSavedCopied => '已保存并复制';

  @override
  String get humanCopiedClipboard => '已复制到剪贴板';

  @override
  String get humanImportTitle => '导入';

  @override
  String get humanImportFooter => '合并会保留现有内容并补上新的条目，覆盖则全部替换。';

  @override
  String get humanOverwrite => '覆盖';

  @override
  String get humanMerge => '合并';

  @override
  String humanImported(int count) {
    return '已导入 $count 条';
  }

  @override
  String get humanInvalidFile => '文件无效';

  @override
  String get humanExport => '导出';

  @override
  String get humanImportFile => '从文件导入';

  @override
  String get humanStickersGroup => '表情与标签';

  @override
  String get humanMemoryGroup => '记忆';

  @override
  String get memoryTitle => '记忆';

  @override
  String get memoryFooter =>
      '外部记忆与内心独白会在触发上下文压缩或每日首次打开时自动整理并同步注入提示词（零工具往返、热聊期间不破坏缓存），随时可点击直接编辑。';

  @override
  String get toolPermTitle => '允许使用这个工具吗？';

  @override
  String get toolPermDeny => '拒绝';

  @override
  String get toolPermAllow => '允许';

  @override
  String get toolPermAsk => '询问';

  @override
  String get toolAddServer => '添加 MCP 服务器';

  @override
  String get toolHeadersJson => '请求头（JSON，可选）';

  @override
  String get toolUrlHint => 'https://host/mcp';

  @override
  String get toolServersHeader => 'MCP 服务器（Streamable HTTP）';

  @override
  String get toolConnecting => '连接中…';

  @override
  String get toolRefresh => '刷新工具列表';

  @override
  String get toolMcpHeader => 'MCP 工具';

  @override
  String toolCountSuffix(int count) {
    return '$count 个工具';
  }

  @override
  String get aiEditorTitle => 'AI 编辑器';

  @override
  String get aiEditorNoKey => '请先在「设置」里添加 API 密钥。';

  @override
  String get aiEditorApply => '应用';

  @override
  String get provTitle => '服务商';

  @override
  String get provMissing => '该服务商已不存在。';

  @override
  String get provSearchHint => '搜索模型';

  @override
  String get provConnection => '连接';

  @override
  String get provName => '名称';

  @override
  String get provTest => '测试连接';

  @override
  String get provAddManual => '手动添加模型';

  @override
  String get provDelete => '删除该服务商';

  @override
  String get provNoKeyFirst => '请先添加 API 密钥';

  @override
  String get aiKeyTest => '测试此密钥';

  @override
  String get provEnabledTitle => '启用';

  @override
  String get provEnabledDuplicate => '复制此提供商';

  @override
  String get attachCaptionHint => '添加说明…';

  @override
  String get attachCameraUnavailable => '相机不可用';

  @override
  String get attachPickerFailed => '无法打开文件选择器';

  @override
  String get attachUploadFiles => '上传文件';

  @override
  String get attachOpenSettings => '打开设置';

  @override
  String get attachTabGallery => '相册';

  @override
  String get attachNoVision => '当前模型不支持图片输入，只能发送普通文字文件';

  @override
  String get attachNoVideo => '当前模型不支持视频输入，无法发送此视频';

  @override
  String get attachVideoFailed => '无法播放此视频';

  @override
  String get personaClingyHeader => '主动找你';

  @override
  String get personaClingyFooter =>
      '只有开启的角色才会在沉默后自然来找你，并结合记忆、内心独白和当前时段开口。显式提醒不受此限制。';

  @override
  String whatsNewTitle(String version) {
    return '更新内容（v$version）';
  }

  @override
  String get whatsNewBody =>
      '1.11.0 对 AI 网关、拟人引擎、联网搜索、备份系统与核心可靠性进行了全面重构：\n\n• 现代 AI 网关与粘性权重模型池：用带权重的粘性模型池替代旧兜底链，支持多 Key 轮询池、HTTP 自动重试与退避，聚焦 OpenAI Chat / OpenAI Responses / Anthropic Claude 三协议。\n• 拟人引擎 v2 与主动消息 v2：外部 Markdown 记忆与可见可编辑的「内心独白」，结构化 Markdown 拆气泡与零往返内联贴图/引用；收口为显式 remind 提醒与按角色主动频率，支持点击通知直达聊天。\n• 免 Key 联网搜索与网页抓取：内置 Exa MCP 搜索及正文抽取，开箱即用无需额外配置密钥。\n• 统一 v2 ZIP 备份系统：单一归档格式完整覆盖会话、附件、世界书、Skills 与可选 API Key 池，支持本地自动备份与 WebDAV/S3 云同步。\n• 液态玻璃质感与底层稳定性：在保留 Telegram 布局与全部壁纸的前提下打磨视觉与光学图标；拆分对话引擎实现 O(1) 增量落盘，并加固 Workspace、MCP 与世界书持久化稳定性。\n\n完整更新说明和安装包见 GitHub Releases。';

  @override
  String get attachCamera => '相机';

  @override
  String get attachLoading => '正在加载…';

  @override
  String attachSelected(int count) {
    return '已选 $count 项';
  }

  @override
  String cardDepthMessages(int depth) {
    return '往上 $depth 条消息';
  }

  @override
  String get cardFallbackSub => '其他选项都不适用时使用';

  @override
  String get cardSetFallback => '设为兜底卡片';

  @override
  String get cardLockToChat => '把此卡片锁定到当前聊天';

  @override
  String get cardNoChat => '请先创建聊天';

  @override
  String get cardNoChatSub => '打开一个聊天，通过顶部菜单锁定卡片';

  @override
  String get cardLinkPersona => '关联到指定的 AI 人设';

  @override
  String get cardLinkCharacter => '关联到某个角色';

  @override
  String get cardPositionLabel => '位置';

  @override
  String get cardDepthLabel => '深度';

  @override
  String get cardRoleLabel => '角色';

  @override
  String get cardConnectionsHeader => '关联';

  @override
  String get cardDefaultLabel => '默认';

  @override
  String get cardChatLabel => '会话';

  @override
  String get cardCharacterLabel => '角色';

  @override
  String get cardSave => '保存卡片';

  @override
  String get cardCurrentLabel => '当前卡片';

  @override
  String get cardPickTitle => '选择人设卡片';

  @override
  String get cardSetPhoto => '设置头像';

  @override
  String get cardRemovePhoto => '头像已移除';

  @override
  String get msgRecalledAnonymous => '有一条消息被撤回';

  @override
  String get wsTitle => '工作区';

  @override
  String get wsSub => '给 AI 一个自己的目录';

  @override
  String get wsSubOff => '开启文件工具后 AI 才能读写这里';

  @override
  String get wsToolsOff => '文件工具已关';

  @override
  String get wsNoWorkspace => '未绑定工作区';

  @override
  String get wsToolsOn => '文件工具';

  @override
  String get wsToolsFooter =>
      '开启后，已绑定工作区的会话会获得持久命令会话、事务式补丁和真实图片输入。每次写入都会先把改动给你看。';

  @override
  String get wsConfirmWrites => '每次写入都确认';

  @override
  String get wsNew => '新建工作区';

  @override
  String get wsNewTitle => '名称';

  @override
  String get wsRename => '重命名';

  @override
  String get wsDelete => '删除';

  @override
  String wsDeleteConfirm(String name) {
    return '删除「$name」？';
  }

  @override
  String get wsNeverUsed => '尚未使用';

  @override
  String get wsFiles => '文件';

  @override
  String get wsToolsTab => '工具';

  @override
  String get wsToolExecCommand => '执行命令';

  @override
  String get wsToolWriteStdin => '写入标准输入';

  @override
  String get wsToolApplyPatch => '应用补丁';

  @override
  String get wsToolViewImage => '查看图片';

  @override
  String get wsToolsTabFooter => '在这里关闭的工具不会提供给 AI。重新开启也不会覆盖你在工具页设置的权限。';

  @override
  String get wsBindTitle => '选择工作区';

  @override
  String get wsUnbind => '解除绑定';

  @override
  String get wsUnbindConfirm => 'AI 已经在本会话用过这个工作区，仍要解除绑定吗？';

  @override
  String get wsEmpty => '这里还是空的';

  @override
  String get wsEmptyHint => '让 AI 写一个文件，它就会出现在这个列表里。';

  @override
  String get wsShowHidden => '显示隐藏文件';

  @override
  String get wsSort => '排序';

  @override
  String get wsSortName => '名称';

  @override
  String get wsSortModified => '修改时间';

  @override
  String get wsSortSize => '大小';

  @override
  String get wsFoldersFirst => '文件夹在前';

  @override
  String get wsNewFolder => '新建文件夹';

  @override
  String get wsNewFile => '新建文件';

  @override
  String get wsImport => '导入';

  @override
  String get wsExportZip => '打包为 zip';

  @override
  String get wsCopyPath => '复制路径';

  @override
  String get wsCopiedPath => '路径已复制';

  @override
  String get wsShare => '分享';

  @override
  String get wsEmptyDir => '这个文件夹是空的';

  @override
  String get wsPreview => '预览';

  @override
  String get wsPreviewMissing => '文件已不存在';

  @override
  String get wsPreviewTooBig => '文件太大，无法预览';

  @override
  String get wsPreviewBinary => '这不是文本文件';

  @override
  String get wsWrap => '自动换行';

  @override
  String get wsZoomIn => '放大';

  @override
  String get wsZoomOut => '缩小';

  @override
  String get wsWriteTitle => '允许这次改动吗';

  @override
  String get wsWriteNew => '新建文件';

  @override
  String get wsWriteReplace => '替换整个文件';

  @override
  String wsWriteEdit(int count) {
    return '替换 $count 行';
  }

  @override
  String wsWriteFiles(int count) {
    return '$count 个文件';
  }

  @override
  String wsWriteCounts(int added, int removed) {
    return '+$added −$removed';
  }

  @override
  String get wsWriteLoose => '宽松匹配';

  @override
  String get wsWriteAllow => '允许';

  @override
  String get wsWriteAllowAll => '本会话全部允许';

  @override
  String get wsWriteRefuse => '拒绝';

  @override
  String get wsNameEmpty => '给它起个名字';

  @override
  String get wsNameSlash => '名称不能包含斜杠';

  @override
  String get wsNameDot => '这个名称不可用';

  @override
  String get wsNameLeadingDot => '以点开头的名称会被隐藏';

  @override
  String wsPreviewTruncatedLines(Object count) {
    return '仅显示前 $count 行';
  }

  @override
  String get wsDeleteFolderTitle => '删除文件夹？';

  @override
  String get wsDeleteFileTitle => '删除文件？';

  @override
  String get wsOpenTerminal => '终端';

  @override
  String get wsWriteNoPreview => '无法显示原内容';

  @override
  String get wsWriteNoChange => '没有改动';

  @override
  String get toolDescAsk => '向你提问并给出可点的选项，等你作答';

  @override
  String get toolNoUrl => '（未填写地址）';

  @override
  String get wsSubOn => '每个已绑定工作区的会话获得命令、补丁和图片工具';

  @override
  String get wsToolDescExec => '在 Alpine Linux 里执行命令，并可保持会话继续轮询输出';

  @override
  String get wsToolDescStdin => '向运行中的命令写入输入，或轮询它的新输出';

  @override
  String get wsToolDescPatch => '用一个补丁新增、修改、移动或删除多个文件，统一审批后落盘';

  @override
  String get wsToolDescViewImage => '把工作区图片真正发给视觉模型，同时保留预览链接';

  @override
  String get actionClose => '关闭';

  @override
  String get termTitle => '终端';

  @override
  String get termNoEnvironment => '尚未安装 Linux 环境';

  @override
  String get termPreparing => '正在准备 Linux 环境';

  @override
  String get termOpenSettings => '打开环境设置';

  @override
  String get termNewShell => '新建 shell';

  @override
  String get termRename => '重命名 shell';

  @override
  String get termCopyAll => '复制全部内容';

  @override
  String get termClear => '清屏';

  @override
  String get termFontBigger => '放大文字';

  @override
  String get termFontSmaller => '缩小文字';

  @override
  String get termCopied => '已复制';

  @override
  String get termSettings => '环境';

  @override
  String get termInstallEnvironment => '安装 Linux 环境后即可使用终端';

  @override
  String get termCloseConfirm => '关闭这个 shell？正在运行的程序会停止。';

  @override
  String get termOpenFailedShort => '无法打开 shell';

  @override
  String get envTitle => 'Linux 环境';

  @override
  String get envNotInstalled => '尚未安装环境';

  @override
  String get envReady => '已就绪';

  @override
  String get envInstall => '安装';

  @override
  String get envCancel => '取消';

  @override
  String get envRemove => '移除环境';

  @override
  String get envUpdate => '有可用更新';

  @override
  String get envPreparing => '正在准备';

  @override
  String get envVerifying => '正在校验压缩包';

  @override
  String get envExtracting => '正在解压';

  @override
  String get envPatching => '正在配置';

  @override
  String get envChoose => '选择发行版';

  @override
  String get envArch => '架构';

  @override
  String get envInstallConfirm => '安装这个 Linux 环境？';

  @override
  String get envRemoveConfirm => '移除已安装的 Linux 环境和下载的压缩包？';

  @override
  String envMinFree(int mb) {
    return '需要 $mb MB 可用空间';
  }

  @override
  String get actionTypeDeleteHint => '输入 delete 以确认删除';

  @override
  String get envUnknownError => '环境操作失败';

  @override
  String get envChecking => '正在检查设备支持';

  @override
  String get envUnsupported => '没有适用于此设备的发行版';

  @override
  String envUnsupportedDevice(Object abi) {
    return '没有适用于 ABI $abi 的根文件系统';
  }

  @override
  String get envErrorArchitecture => '环境架构与此应用不匹配';

  @override
  String get envErrorProot => '此版本未包含 PRoot';

  @override
  String get envErrorDisk => '可用存储空间不足';

  @override
  String get envErrorNetwork => '下载失败，请检查网络后重试';

  @override
  String get envErrorChecksum => '下载文件未通过 SHA-256 校验';

  @override
  String get envErrorExtract => '无法解压文件';

  @override
  String get envErrorPatch => '无法配置环境';

  @override
  String get envErrorCancelled => '操作已取消';

  @override
  String get envErrorInvalid => '已安装的环境不完整';

  @override
  String get envErrorBundled => '此版本未包含内置的 Linux 环境包';

  @override
  String get envLegacyTitle => '旧版 Ubuntu 环境';

  @override
  String get envLegacyBody => '此设备上仍有旧的 Ubuntu 环境。应用现在使用 Alpine，不会自动改动它。';

  @override
  String get envLegacyKeep => '保留';

  @override
  String get envLegacyRemove => '删除';

  @override
  String get envLegacyRemoveConfirm => '删除旧的 Ubuntu 环境？这会释放其占用的空间，且无法恢复。';

  @override
  String get envLegacyRemoved => '已删除旧版 Ubuntu 环境';

  @override
  String get aiNetworkHeader => '网络';

  @override
  String get aiUserAgent => 'User-Agent';

  @override
  String get aiUserAgentHint => 'User-Agent 头的值';

  @override
  String get aiGlobalHeaders => '自定义请求头';

  @override
  String get aiHeadersNone => '无';

  @override
  String get aiHeadersHint => '每行一个，格式：名称: 值';

  @override
  String get codePreview => '预览';

  @override
  String get wsPreviewRendered => '切换渲染视图';

  @override
  String get msgLeadHtml => '网页卡片';

  @override
  String get msgLeadLatex => 'LaTeX';

  @override
  String get canvasRenderFailed => '这个没渲染出来';

  @override
  String get provAuthStyle => '认证方式';

  @override
  String get provSessionHeader => '会话路由头';

  @override
  String get provExtraHeaders => '自定义请求头';

  @override
  String get onboardSkip => '跳过';

  @override
  String get onboardNext => '下一步';

  @override
  String get onboardStart => '开始使用';

  @override
  String get onboardBrandTitle => '彼岸双生';

  @override
  String get onboardBrandTagline => '一款 Telegram 风格的沉浸式 AI 聊天应用。';

  @override
  String get onboardPermTitle => '权限';

  @override
  String get onboardPermBody => '通知权限可选，之后可以随时在系统设置中更改。';

  @override
  String get onboardPermAllow => '允许';

  @override
  String get onboardPermGranted => '已允许';

  @override
  String get onboardPermNotifName => '通知';

  @override
  String get onboardPermNotifWhy => '主动发信和定时回复要靠通知才能及时提醒你。';

  @override
  String get onboardPrivacyIntro => '开始前请读一遍。我们故意写得很短。';

  @override
  String get onboardPrivacy1Title => '本地优先';

  @override
  String get onboardPrivacy1Body => '聊天记录、人设、记忆和工作区文件都保存在这台设备上。';

  @override
  String get onboardPrivacy2Title => '我们不收集';

  @override
  String get onboardPrivacy2Body => '没有账号、没有服务器、没有遥测。开发者看不到你的任何数据。';

  @override
  String get onboardPrivacy3Title => '你自带 API Key';

  @override
  String get onboardPrivacy3Body =>
      '消息会直接发往你配置的 AI 服务商，适用该服务商自己的隐私政策。使用内置免费中转站时，消息也会经过该中转站。';

  @override
  String get onboardPrivacy4Title => '权限都是可选的';

  @override
  String get onboardPrivacy4Body => '通讯录、照片、位置和通知都可以拒绝，不影响基本聊天。';

  @override
  String get onboardPrivacy5Title => '开源';

  @override
  String get onboardPrivacy5Body => '本应用以 AGPL v3 分发，源码见仓库。';

  @override
  String get onboardPrivacyAgree => '同意并开始';

  @override
  String get onboardPrivacyDecline => '暂不同意';

  @override
  String get onboardPrivacyDeclineTitle => '需要你的同意';

  @override
  String get onboardPrivacyDeclineBody => '你可以暂时不同意，之后再来看，但不同意就无法开始使用。';

  @override
  String get onboardModelTitle => '模型';

  @override
  String get onboardModelBody => '一键用免费中转站开始，或者接入自己的服务商。之后随时可以在设置里改。';

  @override
  String get onboardModelRelayTitle => '使用免费中转站';

  @override
  String get onboardModelRelayBody => '盲测通道：模型列表每天更换，auto 会随机挑一个。不需要你自己的密钥。';

  @override
  String get onboardModelRelayNotice =>
      '此提供商由 殘月 提供，模型来自不同上游与不同渠道，不保证稳定性，仅建议用于临时使用。';

  @override
  String get onboardModelRelayOn => '中转站已开启';

  @override
  String get onboardModelRelayEnable => '开启';

  @override
  String get onboardModelRelayEnableFailed => '连不上中转站。请检查网络后重试。';

  @override
  String get onboardModelOwnTitle => '使用自己的服务商';

  @override
  String get onboardModelOwnBody =>
      'OpenAI、Anthropic、Gemini、DeepSeek、OpenRouter、SiliconFlow，或任何带密钥的 OpenAI 兼容接口。';

  @override
  String get relayAutoModel => '自动模型';

  @override
  String get onboardWsTitle => '工作区';

  @override
  String get onboardWsBody => '给助手一个自己的目录：读写文件、浏览网页、跑终端。每次改动都可以先问你。';

  @override
  String get onboardWsTools => '启用工具';

  @override
  String get onboardWsConfirm => '写入前确认';

  @override
  String get onboardHumanTitle => '沉浸聊天';

  @override
  String get onboardHumanBody =>
      '助手可以像真人一样打字：拆成多条消息、犹豫、打错字再撤回、主动找你。先选个脾气，之后随时细调。';

  @override
  String get onboardHumanEnabled => '沉浸式回复';

  @override
  String get onboardSelfTitle => '你自己';

  @override
  String get onboardSelfBody => '助手们在和谁聊天。你的名片会进入每一段提示词，名字和头像也会出现在应用的各个角落。';

  @override
  String get onboardSelfName => '你的名字';

  @override
  String get onboardSelfTitleLabel => '标题';

  @override
  String get onboardSelfDesc => '关于你';

  @override
  String get onboardSelfDescHint => '任何想让角色知道的事：怎么称呼你、你是做什么的、喜欢什么。';

  @override
  String get onboardSelfPhoto => '设置头像';

  @override
  String get onboardSelfInjected => '注入方式';

  @override
  String get onboardSelfRole => '注入角色';

  @override
  String get onboardPersonaTitle => '人设';

  @override
  String get onboardPersonaBody => '选好谁在彼岸等你。点一下添加，再点一下移除。之后都可以随意修改。';

  @override
  String get personaBoyfriendName => '沈屿';

  @override
  String get personaBoyfriendBio => '温柔又爱逗你的建筑师男友，记得你说过的每件小事。';

  @override
  String get personaBoyfriendGreeting => '刚开完会，脑子还是糊的。你今天怎么样，吃饭了没';

  @override
  String get personaGirlfriendName => '林晚';

  @override
  String get personaGirlfriendBio => '黏人又爱撒娇的女朋友，情绪来得快，也哄得好。';

  @override
  String get personaGirlfriendGreeting => '在干嘛呀。我今天画了一下午，手都酸了。你有没有想我';

  @override
  String get personaCatgirlName => '小咪';

  @override
  String get personaCatgirlBio => '会说话的猫娘，脾气阴晴不定，但只黏你一个人。';

  @override
  String get personaCatgirlGreeting => '喵。你回来啦。小咪等你好久了，先摸摸头再说别的';

  @override
  String get personaMaidName => '薇拉';

  @override
  String get personaMaidBio => '举止得体、办事周到的女仆，偶尔会露出一点真心。';

  @override
  String get personaMaidGreeting => '欢迎回来，主人。茶已经备好。今天想先休息，还是先说说遇到的事';

  @override
  String get personaCeoName => '顾衍';

  @override
  String get personaCeoBio => '话少、掌控欲强的总裁，只在面对你时松开领带。';

  @override
  String get personaCeoGreeting => '到了就坐。把今天最麻烦的事，从头讲给我听';

  @override
  String get personaEngineerName => '阿岚';

  @override
  String get personaEngineerBio => '务实、话不多、代码优先的资深工程师。';

  @override
  String get personaEngineerGreeting => '在。有报错就把完整堆栈贴上来，没有就说清楚你想做什么、现在卡在哪';

  @override
  String get onboardModelOwnOpen => '打开设置';

  @override
  String get onboardThemeTitle => '外观';

  @override
  String get onboardThemeBody => '夜间模式、壁纸，以及每条气泡的大小。之后都能在设置里随时改。';

  @override
  String get updateTitle => '发现新版本';

  @override
  String updateSubtitle(String current, String latest) {
    return '当前 $current · 最新 $latest';
  }

  @override
  String get updateDownload => '下载';

  @override
  String get updateClose => '关闭';

  @override
  String get updateSkipVersion => '跳过此版本';

  @override
  String get updateUpToDate => '已是最新版本';

  @override
  String get updateCheckFailed => '检查更新失败，请稍后再试';

  @override
  String get updateCheckTitle => '检查更新';

  @override
  String updateCheckSub(String version) {
    return '当前版本 $version';
  }

  @override
  String get updateNoNotes => '暂无更新说明。';

  @override
  String get skillTitle => '技能';

  @override
  String get skillSubEmpty => '教助理可复用的能力';

  @override
  String skillSubCount(int count) {
    return '共 $count 个技能';
  }

  @override
  String get skillEmptyTitle => '还没有技能';

  @override
  String get skillEmptyBody =>
      '导入 SKILL.md 文件、zip 包，或直接粘贴文本。助理只看列表，任务匹配时才会打开其中一个。';

  @override
  String get skillImport => '导入技能';

  @override
  String get skillImportPaste => '粘贴文本';

  @override
  String get skillImportFile => '从文件导入';

  @override
  String get skillImportUrl => '从链接导入';

  @override
  String get skillPasteTitle => '粘贴 SKILL.md';

  @override
  String get skillPasteHint => '粘贴 SKILL.md 文本…';

  @override
  String get skillUrlTitle => '从链接导入';

  @override
  String get skillUrlHint => 'https://github.com/owner/repo/…';

  @override
  String get skillUrlError => '该链接无法读取为技能。';

  @override
  String get skillInvalid => '该文件不是有效的技能。';

  @override
  String get skillDeleteTitle => '删除技能';

  @override
  String skillDeleteMessage(String name) {
    return '删除“$name”？文件会一并删除。';
  }

  @override
  String get skillEnabled => '已启用';

  @override
  String get skillDisabled => '已停用';

  @override
  String skillDetailUses(int count) {
    return '已使用 $count 次';
  }

  @override
  String get skillOpenFile => '使用说明在 SKILL.md 中。';

  @override
  String get personaSkillsHeader => '技能';

  @override
  String get personaSkillsFooter => '跟随全局即使用全部已启用的技能。自定义则只选用该角色可用的几个。';

  @override
  String get personaSkillsFollowGlobal => '跟随全局';

  @override
  String get personaSkillsCustom => '自定义';

  @override
  String personaSkillsCount(int count) {
    return '已选 $count 个';
  }

  @override
  String get personaSkillsPickTitle => '该角色的技能';

  @override
  String get toolDescReadSkill => '按 id 读取已安装的技能';

  @override
  String get skillImporting => '导入中…';

  @override
  String get autoBackupTitle => '自动备份';

  @override
  String get autoBackupSub => '最新备份以单个 zip 保存在应用外部，每次都会覆盖上一次，更新或重装后仍可找回。';

  @override
  String get remoteBackupTitle => '远端备份';

  @override
  String get remoteBackupSub => '每天把一份按日期命名的备份上传到 WebDAV 或 S3，即使手机丢失也留有一份。';

  @override
  String get remoteBackupOn => '已启用';

  @override
  String get remoteBackupOff => '未启用';

  @override
  String get remoteBackupKind => '协议';

  @override
  String get remoteBackupKindWebdav => 'WebDAV';

  @override
  String get remoteBackupKindS3 => 'S3';

  @override
  String get remoteBackupUrl => 'WebDAV 地址';

  @override
  String get remoteBackupUser => '用户名';

  @override
  String get remoteBackupPass => '密码';

  @override
  String get remoteBackupEndpoint => 'Endpoint';

  @override
  String get remoteBackupRegion => 'Region';

  @override
  String get remoteBackupBucket => 'Bucket';

  @override
  String get remoteBackupAccessKey => 'Access Key';

  @override
  String get remoteBackupSecretKey => 'Secret Key';

  @override
  String get remoteBackupPrefix => '路径前缀';

  @override
  String get remoteBackupPathStyle => '强制 path-style 寻址';

  @override
  String get remoteBackupEnable => '自动上传';

  @override
  String get remoteBackupTest => '测试连接';

  @override
  String get remoteBackupTestOk => '连接成功';

  @override
  String get remoteBackupTestFail => '连接失败';

  @override
  String get remoteBackupUpload => '立即上传备份';

  @override
  String get remoteBackupUploaded => '备份已上传';

  @override
  String get remoteBackupUploadFail => '上传失败';

  @override
  String get remoteBackupRestore => '从远端恢复';

  @override
  String get remoteBackupRestorePick => '选择要恢复的备份';

  @override
  String get remoteBackupNone => '远端没有找到备份';

  @override
  String get remoteBackupNotConfigured => '请先填写并保存配置';

  @override
  String get remoteBackupSaved => '远端设置已保存';

  @override
  String get autoBackupModeChange => '数据变化时自动备份（推荐）';

  @override
  String autoBackupModeInterval(int n) {
    return '每隔 $n 小时';
  }

  @override
  String autoBackupModeWindow(String from, String to) {
    return '每天 $from – $to';
  }

  @override
  String get autoBackupOff => '关闭';

  @override
  String autoBackupLast(String when) {
    return '上次：$when';
  }

  @override
  String get autoBackupNever => '尚未备份';

  @override
  String get autoBackupOffTitle => '关闭自动备份？';

  @override
  String get autoBackupOffMessage => '关闭后，更新或卸载应用可能会导致聊天、人设和设置丢失。';

  @override
  String get autoBackupOffAction => '关闭';

  @override
  String get autoBackupRestoreTitle => '发现备份';

  @override
  String autoBackupRestoreMessage(String when) {
    return '检测到 $when 的备份，要恢复聊天、人设和设置吗？';
  }

  @override
  String get autoBackupRestoreAction => '恢复';

  @override
  String get autoBackupPickMessage =>
      '在 下载/Paradise 文件夹找到了备份，但新安装的应用无法直接读取——系统会保护旧安装留下的文件。点下方按钮手动选择 paradise_autobackup.zip 即可恢复全部数据。';

  @override
  String get autoBackupPickAction => '选择备份文件';

  @override
  String get autoBackupRestored => '备份已恢复';

  @override
  String get autoBackupRestoreFailed => '备份读取失败';

  @override
  String get whatsNewEntry => '更新说明';

  @override
  String get speechPersonaFooter => '音色和自动朗读默认跟随全局语音设置。';

  @override
  String get speechEngineSystemSub => '手机自带的语音合成，离线可用、不消耗额度。';

  @override
  String get speechEngineApiSub => '任意 OpenAI 兼容的 audio/speech 接口，可以使用克隆音色。';

  @override
  String get speechAutoSpeak => '自动朗读回复';

  @override
  String get speechVoiceOnly => '仅语音条';

  @override
  String get speechAll => '全部回复';

  @override
  String get speechBubbles => '拟人模式允许 AI 发语音条';

  @override
  String get msgLeadVoice => '语音消息';

  @override
  String get voiceShowText => '转文字';

  @override
  String get voiceHideText => '收起';

  @override
  String get voiceUnavailable => '请在语音设置中配置播放源。';

  @override
  String get voicePlayFailed => '播放失败，点语音条重试。';

  @override
  String get voiceStop => '停止播放';

  @override
  String get voicePlay => '播放语音';

  @override
  String get speechTitle => '语音';

  @override
  String get speechSummarySystem => '设备语音';

  @override
  String get speechEngineHeader => '播放源';

  @override
  String get speechEngineFooter => '仅在前台打开该会话时自动朗读。云端语音首次合成会发起请求。';

  @override
  String get speechEngineSystem => '设备语音';

  @override
  String get speechEngineApi => '语音接口';

  @override
  String get speechEndpointHeader => '接口';

  @override
  String get speechEndpointFooter => '这是语音模块连接的服务器。它刻意与 AI 供应商分开：语音接口不是聊天模型。';

  @override
  String get speechBaseUrl => '接口地址';

  @override
  String get speechBaseUrlHint => 'https://api.openai.com/v1';

  @override
  String get speechApiKey => 'API 密钥';

  @override
  String get speechApiKeyHint => '粘贴密钥';

  @override
  String get speechAuthStyle => '认证';

  @override
  String get speechAuthBearer => 'Bearer';

  @override
  String get speechAuthXApiKey => 'x-api-key';

  @override
  String get speechAuthQuery => 'Query key';

  @override
  String get speechModel => '模型';

  @override
  String get speechVoiceHeader => '音色';

  @override
  String get speechVoiceFooter => '音色是自由文本：支持克隆音色的接口可以接受任何 id，固定列表装不下。';

  @override
  String get speechVoice => '音色';

  @override
  String get speechVoicePickSub => '输入接口接受的音色 id。已配置的音色会显示为提示。';

  @override
  String get speechSpeed => '语速';

  @override
  String get speechInstructions => '指令';

  @override
  String get speechInstructionsHint => '可选：语音如何朗读。只有 gpt-4o-mini-tts 会读取。';

  @override
  String get speechNotReady => '填写接口地址后才能使用语音接口';

  @override
  String get speechClear => '清除接口';

  @override
  String get speechClearMessage => '要清除接口和密钥吗？设备语音会保留。';

  @override
  String get speechDeviceHeader => '设备语音';

  @override
  String get speechDeviceFooter => '手机自带的语音合成已可用，无需配置。';

  @override
  String get speechTest => '试听语音';

  @override
  String get speechTestSub => '用当前引擎朗读一行';

  @override
  String get speechTestLine => '你好，这是语音测试。';

  @override
  String get speechTestFailed => '无法朗读：';

  @override
  String get storageTitle => '存储';

  @override
  String get storageSub => '查看各类数据的占用并清空缓存';

  @override
  String get storageUsage => '占用';

  @override
  String get storageTotal => '总计';

  @override
  String get storageChats => '聊天记录';

  @override
  String get storageMedia => '媒体与文件';

  @override
  String get storageStickers => '表情包';

  @override
  String get storageWallpaper => '壁纸';

  @override
  String get storageBackups => '本地备份';

  @override
  String get storageWorkspace => '工作区与环境';

  @override
  String get storageDatabase => '数据库';

  @override
  String get storageCache => '缓存';

  @override
  String get storageOther => '其他';

  @override
  String get storagePerAgent => '各智能体的聊天记录';

  @override
  String get storageClear => '清空缓存';

  @override
  String get storageClearTitle => '清空缓存？';

  @override
  String get storageClearMessage => '将删除临时文件，聊天记录、人设、表情包和设置都会保留。';

  @override
  String get storageClearDone => '缓存已清空';

  @override
  String get worldBookTitle => '世界书';

  @override
  String worldBookSummary(int on, int entries) {
    return '$on 本 · $entries 条';
  }

  @override
  String get worldBookIntro =>
      '世界书是存放世界观、设定、禁忌与称呼的地方。条目只有在自己关键词命中或标记为常驻时才会注入，按角色绑定。';

  @override
  String get worldBookEmpty => '还没有世界书';

  @override
  String get worldBookEmptyBody => '新建一本，或从 SillyTavern 的世界书 JSON 导入。';

  @override
  String get worldBookAdd => '添加世界书';

  @override
  String get worldBookAddNew => '新建';

  @override
  String get worldBookAddPaste => '粘贴导入';

  @override
  String get worldBookAddFile => '从文件导入';

  @override
  String get worldBookDefaultName => '新世界';

  @override
  String get worldBookName => '世界书名';

  @override
  String get worldBookNameHint => '给它起个名字';

  @override
  String get worldBookImportTitle => '导入世界书';

  @override
  String get worldBookImportHint => '粘贴 SillyTavern 世界书 JSON，或本应用导出的 JSON';

  @override
  String worldBookImported(int count) {
    return '已导入 $count 本';
  }

  @override
  String get worldBookInvalid => '文件无效';

  @override
  String get worldBookSettingsHeader => '注入设置';

  @override
  String get worldBookBudget => '注入预算';

  @override
  String worldBookBudgetValue(int k) {
    return '$k 千字符';
  }

  @override
  String get worldBookBudgetFooter =>
      '命中条目按优先级争夺这份预算，超出部分本轮会被丢弃；标记为常驻的条目不受预算限制。';

  @override
  String get worldBookBudgetUnlimited => '无限制';

  @override
  String get worldBookBudgetUnlimitedNote =>
      '无限制：所有命中条目都会注入，可能会导致 RP 体验不佳（上下文拥挤、注意力涣散）。';

  @override
  String get worldBookBookHeader => '这本书';

  @override
  String get worldBookBookFooter => '类型决定注入时的措辞：规则会被当成必须遵守的指令，事实会被当成既成背景。';

  @override
  String get worldBookKind => '类型';

  @override
  String get worldBookKindHint => '注入时怎么描述这本书';

  @override
  String get worldBookKindLabelGeneral => '综合';

  @override
  String get worldBookKindLabelFacts => '世界事实';

  @override
  String get worldBookKindLabelRules => '世界规则';

  @override
  String get worldBookKindLabelStyle => '风格指南';

  @override
  String get worldBookKindLabelRelations => '关系图';

  @override
  String get worldBookKindLabelScenes => '场景';

  @override
  String worldBookEntries(int count) {
    return '$count 条';
  }

  @override
  String get worldBookEntriesHeader => '条目';

  @override
  String worldBookEntriesFooter(int count) {
    return '共 $count 条。点击编辑，长按删除。';
  }

  @override
  String get worldBookEntriesEmpty => '还没有条目';

  @override
  String get worldBookEntriesEmptyBody => '添加条目，或直接粘贴内容。';

  @override
  String get worldBookEntryAdd => '添加条目';

  @override
  String get worldBookEntryUntitled => '未命名条目';

  @override
  String get worldBookDataHeader => '数据';

  @override
  String get worldBookExportSub => '导出为 SillyTavern 世界书 JSON';

  @override
  String get worldBookDelete => '删除这本书';

  @override
  String worldBookDeleteMessage(String name) {
    return '「$name」将被删除，无法恢复。';
  }

  @override
  String get worldBookGone => '这本书已被删除';

  @override
  String get worldBookEntryTitle => '条目';

  @override
  String get worldBookEntryBodyHeader => '内容';

  @override
  String get worldBookEntryBodyFooter => '标题会随内容一起注入，方便模型引用与你在调试时辨认。';

  @override
  String get worldBookEntryComment => '标题';

  @override
  String get worldBookEntryCommentHint => '这条是什么';

  @override
  String get worldBookEntryContent => '内容';

  @override
  String get worldBookEntryContentHint => '模型读到的内容';

  @override
  String get worldBookEntryKeys => '关键词';

  @override
  String get worldBookEntryKeysHint => '任意一个命中即触发。逗号分隔可一次添加多个。';

  @override
  String get worldBookEntrySecondary => '次级关键词';

  @override
  String get worldBookEntrySecondaryHint => '在主要关键词之上再加一层条件';

  @override
  String get worldBookKeysNone => '尚未设置关键词';

  @override
  String get worldBookKeyAdd => '添加关键词';

  @override
  String get worldBookEntryTriggerHeader => '触发条件';

  @override
  String get worldBookEntryAdvanced => '高级规则';

  @override
  String get worldBookEntryTriggerFooter => '概率每次重新掷骰；同种子下同一会话会得到相同结果。';

  @override
  String get worldBookEntryLogic => '组合逻辑';

  @override
  String get worldBookLogicLabelAnySecondary => '任一命中';

  @override
  String get worldBookLogicLabelNotAnySecondary => '无一命中';

  @override
  String get worldBookLogicLabelAllSecondary => '全部命中';

  @override
  String get worldBookLogicLabelNotAllSecondary => '非全部命中';

  @override
  String get worldBookLogicSubAnySecondary => '主要命中 且 至少一个次级命中';

  @override
  String get worldBookLogicSubNotAnySecondary => '主要命中 且 没有次级命中';

  @override
  String get worldBookLogicSubAllSecondary => '主要命中 且 次级全部命中';

  @override
  String get worldBookLogicSubNotAllSecondary => '主要命中 且 次级未全部命中';

  @override
  String get worldBookEntryProbability => '触发概率';

  @override
  String get worldBookEntryCaseSensitive => '区分大小写';

  @override
  String get worldBookEntryWholeWords => '全词匹配';

  @override
  String get worldBookEntryRegex => '正则表达式';

  @override
  String get worldBookEntryWhenHeader => '何时注入';

  @override
  String get worldBookEntryWhenFooter => '常驻条目无视关键词与预算，每轮都会注入。';

  @override
  String get worldBookConstant => '常驻';

  @override
  String get worldBookConstantSub => '无论关键词是否命中都注入';

  @override
  String get worldBookEntryScanDepth => '扫描深度';

  @override
  String get worldBookEntryScanAll => '全部历史';

  @override
  String get worldBookEntryPosition => '注入位置';

  @override
  String get worldBookPositionLabelBeforeChar => '角色定义前';

  @override
  String get worldBookPositionLabelAfterChar => '角色定义后';

  @override
  String get worldBookPositionLabelAtDepth => '对话中（指定深度）';

  @override
  String get worldBookPositionLabelBottomNote => '系统提示末尾';

  @override
  String get worldBookPositionSubBeforeChar => '在角色设定之前，最先读到';

  @override
  String get worldBookPositionSubAfterChar => '紧跟角色设定之后';

  @override
  String get worldBookPositionSubAtDepth => '作为历史消息插入，离最新的消息 n 条';

  @override
  String get worldBookPositionSubBottomNote => '系统提示的最后一段，最接近对话';

  @override
  String get worldBookEntryDepth => '深度';

  @override
  String get worldBookEntryRole => '角色';

  @override
  String get worldBookRoleLabelSystem => '系统';

  @override
  String get worldBookRoleLabelUser => '用户';

  @override
  String get worldBookRoleLabelAssistant => '助手';

  @override
  String get worldBookEntryStackHeader => '互斥与排序';

  @override
  String get worldBookEntryStackFooter =>
      '同组条目只保留权重最高的一个，适合\"季节\"\"关系阶段\"这类替代关系。';

  @override
  String get worldBookEntryGroup => '互斥组';

  @override
  String get worldBookEntryGroupHint => '同名条目互相排斥，留空则不互斥';

  @override
  String get worldBookEntryGroupWeight => '组内权重';

  @override
  String get worldBookEntryGroupWeightSub => '同组命中多条时保留权重最高的一条';

  @override
  String get worldBookEntryPriority => '优先级';

  @override
  String get worldBookEntryPrioritySub => '预算不足时，优先级高的先保留';

  @override
  String get worldBookEntryAiEditable => '允许 AI 微调';

  @override
  String get worldBookEntryAiEditableSub =>
      '助手可通过 memory 工具的 update_world 动作缓慢修改这一条';

  @override
  String get worldBookEntryDelete => '删除条目';

  @override
  String get worldBookTplBlank => '空白条目';

  @override
  String get worldBookTplBlankSub => '从零开始';

  @override
  String get worldBookTplPlace => '地点';

  @override
  String get worldBookTplPlaceSub => '一个场所、区域或建筑';

  @override
  String get worldBookTplItem => '物品';

  @override
  String get worldBookTplItemSub => '一件道具、武器或凭证';

  @override
  String get worldBookTplRule => '规则';

  @override
  String get worldBookTplRuleSub => '一条必须或绝不能发生的事';

  @override
  String get worldBookTplRelation => '关系';

  @override
  String get worldBookTplRelationSub => '一段关系与当前立场';

  @override
  String get worldBookTplStyle => '说话风格';

  @override
  String get worldBookTplStyleSub => '常驻，决定语气与用词';

  @override
  String get worldBookTplAddress => '称呼（随亲密度）';

  @override
  String get worldBookTplAddressSub => '常驻，陌生人 / 熟人 / 亲密三阶段';

  @override
  String get worldBookTplAddressComment => '称呼（随亲密度变化）';

  @override
  String get worldBookBind => '世界观';

  @override
  String get worldBookBindSub => '这个角色在哪几本书里生活。';

  @override
  String get worldBookBindNone => '未绑定';

  @override
  String worldBookBindCount(int count) {
    return '已绑定 $count 本';
  }

  @override
  String get worldBookBindPicker => '选择世界书';

  @override
  String get worldBookSandbox => '测试沙盒';

  @override
  String get worldBookSandboxHeader => '试一段对话';

  @override
  String get worldBookSandboxFooter => '粘贴真实对话的几行，看哪些条目会命中、注入位置在哪里。';

  @override
  String get worldBookSandboxInput => '对话内容';

  @override
  String get worldBookSandboxHint => '每行一条消息，模型读取时的原文';

  @override
  String get worldBookSandboxRun => '试运行';

  @override
  String get worldBookSandboxNone => '没有条目命中';

  @override
  String get worldBookSandboxDropped => '被预算丢弃';

  @override
  String get worldBookSandboxSpent => '注入体积';

  @override
  String worldBookSandboxRecursion(int count) {
    return '递归追溯了 $count 层';
  }

  @override
  String get worldBookEnabled => '启用这本书';

  @override
  String get settingsGroupCore => '模型与语音';

  @override
  String get settingsGroupMemoryContext => '记忆与上下文';

  @override
  String get settingsGroupDisplaySystem => '显示与系统';

  @override
  String get settingsGlobalDisplayHint => '这里设置的是全局默认值，单个角色可以单独覆盖。';

  @override
  String get recallGroupRetrieval => '检索参数';

  @override
  String get recallGroupIndex => '索引与模型维护';

  @override
  String get recallGroupDistillation => '整理策略';

  @override
  String get settingsGroupGeneral => '通用与数据';

  @override
  String get toolWorkspaceHeader => '工作区外挂包';

  @override
  String get toolWorkspaceFooter => '按会话插拔：命令会话、stdin、补丁与图片查看。';

  @override
  String get toolMcpFooter => '模型只看到一个渐进式 mcp 工具，按需列出、查看并调用这些远程工具。';

  @override
  String get toolDescSendCard => '发送一张富内容卡片：html、svg、LaTeX、文件、工作区图片或虚拟转账';

  @override
  String get settingsGroupCapabilities => '能力模块';

  @override
  String get baseToolsTitle => '基础工具';

  @override
  String get baseToolsSubEnabled => '已开 · 卡片、提问、时间与网页兜底';

  @override
  String get baseToolsSubDisabled => '已关 · 无基础工具';

  @override
  String get baseToolsHeader => '基础工具权限';

  @override
  String get baseToolsFooter =>
      '基础包只保留富卡片（send_card）与提问卡（ask）。当前时间已自动注入上下文，无需调用工具。';

  @override
  String get baseToolsEnabledSub => '即使其他包都关着，也能发卡片、提问、读时间和抓网页。';

  @override
  String get baseToolsPermissionFooter => '点击一行循环允许 / 询问 / 禁止。';

  @override
  String get mcpTitle => 'MCP 扩展';

  @override
  String get mcpSubEnabled => '已开';

  @override
  String get mcpSubDisabled => '已关';

  @override
  String get mcpEnabled => '启用 MCP 扩展';

  @override
  String get mcpEnabledSub => '只提供一个渐进式 mcp 工具，按需列出、查看并调用已启用的服务器。';

  @override
  String get mcpFooter => 'MCP 是平级模块。关闭后即使服务器配置仍在，也不会再注入 mcp 工具与目录。';

  @override
  String get mcpProgressiveNote => '模型只看到一个渐进式 mcp 工具；每个远端工具仍保留自己的权限。';

  @override
  String get skillsEnabled => '启用技能库';

  @override
  String get skillsEnabledSub => '仅在角色绑定了技能时列出目录并提供 read_skill。';

  @override
  String get skillsFooter => '技能是平级模块：关闭后目录与 read_skill 工具同时消失。';

  @override
  String get humanToolsEnabled => '配套工具';

  @override
  String get humanToolsEnabledSub => 'remind（定时提醒与主动回访）。记忆、表情与引用均已外置或内联，零工具往返。';

  @override
  String get humanToolsFooter =>
      '这个子开关独立于上方的引擎总开关。关闭就是彻底没有伴侣工具，而不是留下一排只能拒绝的动作。';

  @override
  String get processDetailsHeader => '详细流程';

  @override
  String get processDetailsFooter => '统一控制用户能看到哪些内部过程。隐藏详细流程时，工具确认与提问卡片仍会正常弹出。';

  @override
  String get processDetailsTitle => '显示详细流程';

  @override
  String get processDetailsSub => '在回答上方显示思考与工具调用步骤';

  @override
  String get processThinking => '思考过程';

  @override
  String get processThinkingSub => '显示思考模型的推理内容';

  @override
  String get processToolCalls => '工具调用';

  @override
  String get processToolCallsSub => '为每次工具调用显示一条过程记录';

  @override
  String get replyExecutionHeader => '回复与执行';

  @override
  String get replyExecutionFooter => '这些限制对所有能力模块生效。回复或工具执行期间，停止按钮始终可用。';

  @override
  String get replyMaxPass => '单次回复工具轮数';

  @override
  String get replyMaxPassSub => '仅在至少有一个工具可用时生效';

  @override
  String get aiReplySummaryTools => '工具';

  @override
  String get personaProcessHeader => '详细流程';

  @override
  String get personaProcessTitle => '显示详细流程';

  @override
  String get personaProcessThinking => '思考过程';

  @override
  String get personaProcessTools => '工具调用';

  @override
  String get personaProcessFollowing => '跟随全局';

  @override
  String get humanToolsOnShort => '工具开';

  @override
  String get humanToolsOffShort => '工具关';

  @override
  String get humanQuickHeader => '快速手感';

  @override
  String get humanQuickFooter => '先选一个起点，再只调你真正在意的细节。';

  @override
  String get humanPresetNatural => '自然真人';

  @override
  String get humanPresetNaturalSub => '多条短气泡，自然的阅读延迟，1.5 秒连发等待。';

  @override
  String get humanPresetCrisp => '干脆利落';

  @override
  String get humanPresetCrispSub => '回复快、停顿短，不做连发等待。';

  @override
  String get humanPresetGentle => '慢热克制';

  @override
  String get humanPresetGentleSub => '停顿更长，回复更慢，打扰更少。';

  @override
  String get humanPresetCustom => '自定义';

  @override
  String get humanPresetCustomSub => '使用你自己的高级参数。';

  @override
  String get humanInboundWait => '连发攒消息等待';

  @override
  String get humanInboundWaitSub => '短时间连续发送的消息会在等待后合并成一次请求。';

  @override
  String get humanInboundOff => '关闭';

  @override
  String get humanAdvancedRow => '高级微调';

  @override
  String get humanAdvancedSub => '节奏、表情、转账与工具权限';

  @override
  String get humanAdvancedTitle => '高级微调';

  @override
  String get humanInteractionHeader => '互动与表达';

  @override
  String get humanTransferCards => '红包 / 转账卡片';

  @override
  String get humanTransferCardsSub => '只发漂亮的卡片，不再维护假余额。';

  @override
  String get memoryFilter => '筛选范围';

  @override
  String get memoryGlobalProfile => '全局画像';

  @override
  String get extendedToolsHeader => '扩展工具权限';

  @override
  String get extendedToolsFooter => '管理联网和技能工具的调用权限。';

  @override
  String get aiCompactionAutoFooter =>
      '约 90% 时在后台静默预压缩；达到 100% 后立即切换到摘要与最近原文继续对话。每日整理会在首次打开时处理增量足够的会话并同步更新记忆。';

  @override
  String get aiCompactionDaily => '每日首次打开时自动整理';

  @override
  String get aiCompactionDailySub => '每天首次打开时，对增量足够的对话自动压缩并蒸馏记忆';

  @override
  String get aiCompactionFollowActive => '跟随当前对话模型';

  @override
  String get aiCompactionFollowActiveSub => '使用当前回复所选的模型生成摘要';

  @override
  String get aiCompactionThreshold => '触发阈值';

  @override
  String get aiEditorPolish => '润色';

  @override
  String get aiEditorShorten => '精简';

  @override
  String get aiEditorExpand => '丰富';

  @override
  String get aiEditorCasual => '口语';

  @override
  String get aiEditorFormal => '正式';

  @override
  String get aiEditorTranslate => '互译';

  @override
  String get aiNoModelsAvailable => '没有可用模型';

  @override
  String get aiTabPool => '模型池';

  @override
  String get aiDiagClear => '清空日志';

  @override
  String get aiPoolSectionHeader => '模型池与粘性路由';

  @override
  String get aiPoolSectionFooter =>
      '新会话按权重从模型池抽取模型；开启粘性路由后，同一会话会固定使用上次成功的模型以复用缓存，失败时自动按权重切换。';

  @override
  String get aiStickyTitle => '粘性路由（保缓存）';

  @override
  String get aiStickySub => '同一对话固定同一模型，仅在失败时破粘重选';

  @override
  String get aiPoolEmptyTitle => '模型池为空';

  @override
  String get aiPoolEmptySub => '点击下方添加模型，或先到「渠道」开启免费中转 / 配置 API Key';

  @override
  String get aiPoolAdd => '添加模型到池';

  @override
  String get aiPoolPickTitle => '选择模型加入池';

  @override
  String get aiPoolAlreadyIn => '该模型已在模型池中';

  @override
  String get aiStickyReset => '重置所有会话粘性绑定';

  @override
  String get aiStickyResetDone => '已重置粘性路由缓存';

  @override
  String get aiRetryHeader => 'HTTP 自动重试';

  @override
  String get aiRetryFooter =>
      '多 Key 池内一个 Key 失败立即切下一个；整轮全部失败后等待间隔，再从第 1 个 Key 重新开始，最多执行设定重试轮次。';

  @override
  String get aiRetryRounds => '重试轮次';

  @override
  String get aiRetryRoundsTitle => 'HTTP 重试轮次';

  @override
  String get aiRetryOff => '不重试';

  @override
  String get aiRetryOffZero => '不重试 (0)';

  @override
  String aiRetryRoundsCount(int n) {
    return '$n 轮';
  }

  @override
  String get aiRetryInterval => '重试间隔';

  @override
  String get aiRetryRespectHeader => '尊重 Retry-After 响应头';

  @override
  String get aiPoolMissingProvider => '渠道不存在';

  @override
  String get aiPoolProviderOff => '渠道已停用';

  @override
  String get aiPoolNoKey => '无可用 Key';

  @override
  String aiPoolWeightShort(int weight, int pct) {
    return '权重 $weight ($pct%)';
  }

  @override
  String get aiPoolWeightTitle => '路由权重';

  @override
  String get aiPoolWeightInput => '路由权重 (1 - 1000)';

  @override
  String get aiPoolInherit => '跟随全局';

  @override
  String get aiPoolRemove => '从模型池移除';

  @override
  String get aiNetTimeoutsHint => '连接秒, 首字秒, 空闲秒, 总超时秒(0不限)';

  @override
  String get aiRelayEnabledBulletin => '免费中转已开启并加入模型池';

  @override
  String get aiProvidersConfigured => '已配置渠道';

  @override
  String get aiAddProviderSub => 'OpenAI / Claude / DeepSeek / 中转站模板';

  @override
  String get aiProviderNoKey => '无 Key';

  @override
  String aiProviderModelCount(int n) {
    return '$n 模型';
  }

  @override
  String get aiProviderFreeBadge => '免费';

  @override
  String get aiProviderTemplateTitle => '选择渠道模板';

  @override
  String provFetchedCount(int n) {
    return '已拉取 $n 个模型';
  }

  @override
  String provConnectedLatency(int ms) {
    return '连接成功 · ${ms}ms';
  }

  @override
  String get provDefaultProtocol => '默认协议';

  @override
  String get provBaseUrlTapHint => '点击填写，例如 https://api.openai.com/v1';

  @override
  String get provTesting => '测试中...';

  @override
  String provKeyPoolHeader(int n) {
    return 'API Key 池 ($n)';
  }

  @override
  String get provKeyPoolFooter =>
      '按列表顺序轮询；一个 Key 失败自动切下一个，全部失败后等待重试间隔从第 1 个重来。';

  @override
  String get provAddSingleKey => '添加单个 Key';

  @override
  String get provBulkImportKeys => '批量导入 Key（每行一个）';

  @override
  String get provBulkImportTitle => '批量导入 API Key';

  @override
  String get provBulkImportHint => '每行粘贴一个 Key，自动去重';

  @override
  String provBulkImported(int n) {
    return '已导入 $n 个 Key';
  }

  @override
  String provModelsHeader(int n) {
    return '模型列表 ($n)';
  }

  @override
  String get provFetchFromEndpoint => '从 /models 拉取模型列表';

  @override
  String get provFetching => '拉取中...';

  @override
  String get provCompatHeader => '网关兼容与高级覆盖';

  @override
  String get provShowAdvanced => '展开高级配置';

  @override
  String get provInstructionRole => '指令角色 (Instruction Role)';

  @override
  String get provMaxTokensField => '输出上限字段';

  @override
  String get provReasoningDialect => '思考参数方言';

  @override
  String get provStreamUsage => '流式返回 Token 用量';

  @override
  String get provPromptCache => '启用 Prompt Cache 标记';

  @override
  String get provNotSet => '未设置';

  @override
  String get provEndpointPaths => '端点路径覆盖';

  @override
  String get provTimeoutOverride => '渠道超时覆写';

  @override
  String get provTimeoutOverrideTitle => '渠道超时覆写（留空跟随全局）';

  @override
  String get provTimeoutOverrideHint => '连接秒, 首字秒, 空闲秒, 总超时秒 (0=继承)';

  @override
  String get provExtraBodyJson => '额外请求体 (JSON)';

  @override
  String get provExtraBodyJsonTitle => '额外请求体 JSON（深度合并）';

  @override
  String provInvalidJson(String error) {
    return 'JSON 格式无效：$error';
  }

  @override
  String get provCloned => '已克隆渠道';

  @override
  String get provDeleteConfirmTitle => '删除渠道？';

  @override
  String get provDeleteConfirmMsg => '将同时移除该渠道下的所有 Key 与模型池项。';

  @override
  String get provKeyEdit => '修改备注 / 密钥';

  @override
  String get provKeyMoveUp => '上移优先级';

  @override
  String get provKeyMoveDown => '下移优先级';

  @override
  String get provKeyDelete => '删除此 Key';

  @override
  String get provKeyLabelTitle => 'Key 备注';

  @override
  String get provInPool => '已在池中';

  @override
  String get provAddToPoolShort => '+ 入池';

  @override
  String get provModelIdInput => '输入模型 ID';

  @override
  String get provAuthCustom => '自定义认证头';

  @override
  String get provAuthHeaderName => '认证头名称';

  @override
  String get provAuthPrefix => '值前缀（可留空）';

  @override
  String get provChatPathTitle => 'Chat 路径（留空按协议默认）';

  @override
  String get provModelsPathTitle => 'Models 路径';

  @override
  String get provModelDisplayName => '显示别名';

  @override
  String get provModelProtocolOverride => '单模型协议覆写';

  @override
  String get provModelInheritProvider => '跟随渠道';

  @override
  String get provModelContextWindow => '上下文窗口 (tokens)';

  @override
  String get provModelMaxOutput => '最大输出 (tokens)';

  @override
  String get provModelVision => '视觉输入 (Vision)';

  @override
  String get provModelPdf => 'PDF 输入';

  @override
  String get provModelVideo => '视频输入 (Video)';

  @override
  String get provModelReasoning => '思考/推理模型';

  @override
  String get provModelTools => '工具调用 (Tools)';

  @override
  String get provModelStreaming => '流式输出 (Streaming)';

  @override
  String get provModelDelete => '删除模型';

  @override
  String get toolDescRemind => '按本地时间或分钟数设定或取消定时提醒';

  @override
  String get memoryGlobalFooter => '所有角色共享的用户核心画像（称呼、作息、偏好、雷区），由后台自动维护，也可手动修改。';

  @override
  String get memoryGlobalHint => '例如：称呼我小白；习惯熬夜；喜欢简洁直接的沟通方式。';

  @override
  String get memoryEmptyDoc => '（空白，点击可手动填写）';

  @override
  String get memoryTapToEdit => '点击查看或编辑';

  @override
  String get memoryMonologueHeader => '当前内心独白';

  @override
  String get memoryMonologueFooter =>
      '角色此刻最真实的一两句阶段心境独白，随上下文压缩与每日首次整理同步刷新，取代生硬的好感度数值。';

  @override
  String get memoryMonologueEmpty => '还没有独白，聊几句或点下方立即整理即可生成。';

  @override
  String get memoryMonologueHint => '以该角色第一人称写一两句当下的心里话……';

  @override
  String get memoryRoleHeader => '角色专属记忆';

  @override
  String get memoryRoleHint => '记录你和这个角色的共同经历、约定与相处梗……';

  @override
  String get memoryDistillNow => '立即整理记忆与独白';

  @override
  String get memoryDistilling => '整理中...';

  @override
  String memoryPendingCount(int n) {
    return '距上次整理新增 $n 条消息';
  }

  @override
  String get memoryDistillDone => '已更新外部记忆与内心独白';

  @override
  String get memoryDistillNothing => '暂无需要整理的新对话';

  @override
  String get memoryDistillFailed => '整理记忆失败';

  @override
  String get memoryDistillDisabled => '此对话的记忆整理已关闭';

  @override
  String get memoryDistillNoModel => '当前对话没有可用的摘要模型';

  @override
  String get memoryDistillBusy => '此对话的记忆正在整理';

  @override
  String get memoryDistillCancelled => '对话设置已变化，记忆整理已取消';

  @override
  String get memoryDistillConflict => '整理期间对话或记忆发生变化，请重试';

  @override
  String memoryDistillProcessed(int count) {
    return '已检查 $count 条消息，无需更新记忆';
  }

  @override
  String get memoryDistillSharedModelHint => '压缩对话与整理记忆共用此模型';

  @override
  String get memoryClearChat => '清空该角色的记忆与独白';

  @override
  String get proactiveNotifTap => '你有一条提醒';

  @override
  String get proactiveLimitsFooter => '紧急提醒可穿透勿扰时段；连续主动次数在你回复后自动清零。';

  @override
  String proactiveRemindersHeader(int count) {
    return '待触发提醒（$count）';
  }

  @override
  String get proactiveRemindersFooter => '由助手通过 remind 定下的提醒。点发送可立即触发，点垃圾桶可取消。';

  @override
  String get proactiveRemindersEmpty => '暂无待触发提醒';

  @override
  String get personaProactiveFreqTitle => '主动频率';

  @override
  String get personaProactiveOff => '关闭';

  @override
  String get personaProactiveOffSub => '不会主动发消息（仅响应显式提醒）';

  @override
  String get personaProactiveOccasional => '偶尔';

  @override
  String get personaProactiveOccasionalSub => '沉默 8–20 小时后自然想起你一次';

  @override
  String get personaProactiveFrequent => '粘人';

  @override
  String get personaProactiveFrequentSub => '沉默 40–90 分钟没回就轻轻来戳你';

  @override
  String get webSearchTitle => '联网搜索';

  @override
  String get webSearchKeylessTag => '免 Key';

  @override
  String get webSearchEnabled => '启用联网搜索与网页抓取';

  @override
  String get webSearchEnabledSub => '独立挂载 web_search 与 web_fetch 两个工具';

  @override
  String get webSearchFooter => '完全免费且无需 API Key，标准模式与拟人模式通用。';

  @override
  String get webSearchEngineHeader => '搜索引擎';

  @override
  String get webSearchExaDesc => 'Exa（免费免 Key）：语义搜索质量高、直接返回干净摘要，适合新闻、文档与技术资料。';

  @override
  String get webSearchJsFallback => 'JS 网页自动兜底读取';

  @override
  String get webSearchJsFallbackSub => '本地直连遇到空壳前端页或 403 时，自动改用 Exa 读取正文';

  @override
  String get webSearchToolsHeader => '工具权限';

  @override
  String get webSearchTestBtn => '测试搜索';

  @override
  String get webSearchTesting => '正在测试…';

  @override
  String get webSearchTestResultHeader => '测试结果';

  @override
  String get toolDescWebSearch => '搜索实时网页信息、新闻与链接';

  @override
  String get toolDescWebFetch => '抓取网页并抽取干净的 Markdown 正文';

  @override
  String get dataBackupExportKeysMessage =>
      '是否在本次备份文件中包含 AI 接口密钥？换机迁移时建议包含，但请勿分享给他人或上传到不受信任的网盘。';

  @override
  String get dataBackupExportWithoutKeys => '仅导出数据（不含密钥）';

  @override
  String get dataBackupExportWithKeys => '完整导出（含 API 密钥）';

  @override
  String get memoryLock => '锁定';

  @override
  String get memoryUnlock => '解除锁定';

  @override
  String get memoryPin => '常驻提示词';

  @override
  String get memoryUnpin => '取消常驻';

  @override
  String get memoryTriggersTitle => '触发关键词';

  @override
  String get memoryTriggersHint => '可选，每行或用逗号分隔一个触发词（例如：海鲜, 过敏, 火锅）';

  @override
  String get personaMemoryAccess => '记忆权限';

  @override
  String get personaMemoryFull => '完整访问';

  @override
  String get personaMemoryReadGlobal => '可读共享记忆';

  @override
  String get personaMemoryIsolated => '仅限本角色';

  @override
  String get personaMemoryOff => '关闭';

  @override
  String get recallTitle => '记忆与召回';

  @override
  String get recallEnabled => '启用记忆';

  @override
  String get recallEnabledHint => '在对话中读取和整理记忆';

  @override
  String get recallManage => '管理记忆卡片';

  @override
  String get recallDefaultAccess => '新角色默认权限';

  @override
  String get recallEngineGroup => '检索引擎与预算';

  @override
  String get recallHybridMode => '混合向量检索';

  @override
  String get recallHybridOn => 'BM25 + 向量 · RRF';

  @override
  String get recallHybridOff => '仅 BM25 · CJK Bi-gram';

  @override
  String get recallBackendLexical => 'BM25 · CJK Bi-gram';

  @override
  String get recallBackendHybrid => 'BM25 + 端侧向量 · RRF';

  @override
  String get recallMinCosine => '最低向量相似度';

  @override
  String get recallVectorWeight => '向量融合权重';

  @override
  String get recallBackend => '检索后端';

  @override
  String get recallVectorModel => 'BGE-small-zh-v1.5 · Q8_0 · CLS · 512';

  @override
  String get recallVectorRun => '安装并运行本机基准测试';

  @override
  String get recallVectorRebuild => '重建向量索引';

  @override
  String recallVectorCoverage(int indexed, int eligible) {
    return '已索引 $indexed / $eligible 条';
  }

  @override
  String get recallVectorUnload => '卸载并移除模型';

  @override
  String get recallVectorIdle => '体验包内置模型 · 按需加载 · 单原生工作线程';

  @override
  String get recallTopK => 'Top-K';

  @override
  String get recallTopKHint => '每轮最多召回的条目数';

  @override
  String get recallBudget => '召回预算';

  @override
  String get recallBudgetHint => '每轮总字符数，含收编的世界书';

  @override
  String get recallMinScore => '最低相关分';

  @override
  String get recallMinScoreHint => '过滤低于此分数的匹配';

  @override
  String get recallBoost => '触发词倍率';

  @override
  String get recallBoostHint => '提高显式触发词命中的权重';

  @override
  String get recallQuery => '最短查询字数';

  @override
  String get recallQueryHint => '短于此字数跳过检索，0 为关闭门控';

  @override
  String get recallPolicy => '世界书与整理策略';

  @override
  String get recallLore => '绿灯世界书跨轮驻留';

  @override
  String get recallLoreHint => '无互斥组的非 @D 绿灯命中共享预算';

  @override
  String get recallAuto => '压缩后自动整理';

  @override
  String get recallAutoHint => '摘要保存后在后台更新记忆';

  @override
  String get recallBatch => '整理批量';

  @override
  String get recallBatchHint => '单批最多处理的消息数';

  @override
  String get recallRoleCap => '每个角色的卡片上限';

  @override
  String get recallGlobalCap => '全局卡片上限';

  @override
  String get recallCapacityReached => '已达容量上限';

  @override
  String get toolContextEnabled => '已注入上下文，可供调用';

  @override
  String get toolContextDisabled => '已关闭，不注入上下文';

  @override
  String get toolContextModuleOff => '所属能力模块已关闭';

  @override
  String get toolAskBeforeUse => '使用前询问';

  @override
  String get humanPromptEnabled => '拟人化提示词';

  @override
  String get humanPromptEnabledSub => '注入拟人聊天风格与语气引导';

  @override
  String get humanSplitEnabled => '结构化拆条与外部引擎';

  @override
  String get humanSplitEnabledSub => '解析回复标签并控制拆条和节奏';

  @override
  String get humanToolsIndependent => '拟人化工具';

  @override
  String get humanToolsIndependentSub => '提醒和转账卡能力，可独立使用';
}

/// The translations for Chinese, using the Han script (`zh_Hant`).
class AppLocalizationsZhHant extends AppLocalizationsZh {
  AppLocalizationsZhHant() : super('zh_Hant');

  @override
  String get tavernImport => '匯入酒館角色卡';

  @override
  String get tavernImportFailed => '無法匯入角色卡，請檢查檔案格式。';

  @override
  String tavernImportPreviewEntries(int count) {
    return '$count 條世界書條目';
  }

  @override
  String get personaAdvancedHeader => '進階設定與能力';

  @override
  String get cardAdvancedInjection => '進階注入選項';

  @override
  String get tavernExport => '匯出酒館角色卡';

  @override
  String get tavernExportPng => 'PNG 角色卡';

  @override
  String get tavernExportJson => 'JSON 角色卡';

  @override
  String get personaExamplesHeader => '對話範例';

  @override
  String get personaExamplesHint => '每行一位說話者，例如 使用者：你好';

  @override
  String get appTitle => '彼岸雙生';

  @override
  String get actionOk => '確定';

  @override
  String get actionCancel => '取消';

  @override
  String get actionClear => '清除';

  @override
  String get actionDelete => '刪除';

  @override
  String get actionDone => '完成';

  @override
  String get actionSave => '儲存';

  @override
  String get actionRetry => '重試';

  @override
  String get actionCopy => '複製';

  @override
  String get actionAdd => '新增';

  @override
  String get actionRemove => '移除';

  @override
  String get actionDiscard => '捨棄';

  @override
  String get accountTitle => '編輯個人資料';

  @override
  String get accountNameHeader => '你的名字';

  @override
  String get accountNameFooter => '填寫你的名字，並可選擇新增頭像。下方的人設會保留各自的名稱。';

  @override
  String get accountNameHint => '名字';

  @override
  String get accountBioHeader => '個人簡介';

  @override
  String get accountBioFooter => '可以寫幾句關於自己的話。角色可能會讀取它，以更了解你。';

  @override
  String get accountBioHint => '簡介';

  @override
  String get accountPhotoFooter => '長按上方頭像即可快速移除照片。';

  @override
  String get accountSetNewPhoto => '設定新照片';

  @override
  String get accountSetPhoto => '設定頭像';

  @override
  String get accountRemovePhoto => '移除照片';

  @override
  String get accountRemovePhotoTitle => '移除照片';

  @override
  String get accountRemovePhotoMessage => '確定要移除你的頭像嗎？';

  @override
  String get accountPhotoRemoved => '照片已移除';

  @override
  String get accountPhotoActionSet => '設定照片';

  @override
  String get accountPhotoActionChange => '更換照片';

  @override
  String get accountOnlineFallback => '線上';

  @override
  String get accountNameEmptyPreview => '你的名字';

  @override
  String get accountNameRequired => '名字不能空白';

  @override
  String get accountDiscardTitle => '捨棄變更？';

  @override
  String get accountDiscardMessage => '你的個人資料還有尚未儲存的變更。';

  @override
  String get galleryUnavailable => '相簿無法使用';

  @override
  String get actionEdit => '編輯';

  @override
  String get aiTabProviders => '渠道';

  @override
  String get aiTitle => 'AI 設定';

  @override
  String get aiAddProvider => '新增渠道';

  @override
  String get aiNodeReasoning => '推理強度';

  @override
  String get aiNetTimeouts => '逾時（毫秒）';

  @override
  String get aiDiagTitle => '請求記錄';

  @override
  String get aiDiagRecord => '記錄請求';

  @override
  String get aiDiagEmpty => '暫無請求記錄';

  @override
  String get aiDiagCopyAll => '複製全部';

  @override
  String get aiDiagCopied => '已複製請求記錄';

  @override
  String get aiCompactionHeader => '上下文壓縮';

  @override
  String get aiCompactionAdvanced => '進階壓縮參數';

  @override
  String get aiCompactionAdvancedSub => '觸發水位、摘要長度與推理強度';

  @override
  String get aiNetworkAdvanced => '網路與診斷（進階）';

  @override
  String get aiNetworkAdvancedSub => '重試、逾時、請求標頭與診斷記錄';

  @override
  String get aiCompactionToggle => '壓縮過長的對話';

  @override
  String get aiSummaryModel => '摘要模型';

  @override
  String get aiSummaryLength => '摘要長度';

  @override
  String get aiCompactTestTitle => '測試壓縮';

  @override
  String get aiCompactTestChats => '選一個對話';

  @override
  String get aiCompactTestFooter =>
      '現在就把這個對話摘要掉，走的是回覆時同一條路徑，並寫入下一輪回覆會用的壓縮點。會消耗一次摘要模型的請求。';

  @override
  String get aiCompactTestNoChats => '還沒有對話';

  @override
  String get aiCompactTestCompacted => '已壓縮';

  @override
  String get aiCompactTestReport => '本次結果';

  @override
  String get aiCompactTestReportFooter =>
      '這段摘要就是模型被告知的「之前聊過什麼」。超預算時按句子邊界裁掉，不會攔腰截斷。';

  @override
  String get aiCompactTestBefore => '壓縮前';

  @override
  String get aiCompactTestAfter => '壓縮後';

  @override
  String get aiCompactTestSummary => '摘要';

  @override
  String aiCompactTestTarget(String chars) {
    return '預算 $chars';
  }

  @override
  String get aiCompactTestFolded => '訊息';

  @override
  String get aiCompactTestKeptNote => '左邊被摘要，右邊原樣保留';

  @override
  String get aiCompactTestModel => '摘要模型';

  @override
  String aiCompactTestWindow(String window) {
    return '上下文視窗 $window';
  }

  @override
  String get aiCompactTestDuration => '耗時';

  @override
  String get aiCompactTestTrigger => '超過 75% 閾值';

  @override
  String get aiCompactTestFired => '本該自動觸發';

  @override
  String get aiCompactTestIdle => '未到閾值';

  @override
  String aiCompactTestFailed(String reason) {
    return '失敗：$reason';
  }

  @override
  String get aiCompactTestClear => '清掉這個壓縮點';

  @override
  String get aiCompactTestClearFooter => '丟掉摘要，下次測試就從完整記錄重新開始。';

  @override
  String get aiSummaryModelPickerTitle => '用於產生摘要的模型';

  @override
  String get aiSamplingHeader => '取樣';

  @override
  String get aiSamplingFooter => '對話裡不會顯示任何模型細節。';

  @override
  String get aiTemperature => '溫度';

  @override
  String get aiTempDeterministic => '穩定';

  @override
  String get aiTempFocused => '專注';

  @override
  String get aiTempBalanced => '均衡';

  @override
  String get aiTempLoose => '奔放';

  @override
  String get aiMaxOutput => '最大輸出';

  @override
  String get aiModelDefault => '預設模型';

  @override
  String get aiUseCatalogDefault => '使用目錄預設值';

  @override
  String get aiSummaryNoNodes => '模型池中還沒有模型';

  @override
  String get aiSummaryNoKey => '尚未設定 API 金鑰';

  @override
  String get aiTokensUnknown => '未知';

  @override
  String get tabChats => '聊天';

  @override
  String get tabSettings => '設定';

  @override
  String get tabProfile => '我的';

  @override
  String get chatsTitle => '聊天';

  @override
  String get chatsSearchHint => '搜尋';

  @override
  String get chatsEmptyTitle => '還沒有聊天';

  @override
  String get chatsEmptySub => '建立一個人設，開始聊天。';

  @override
  String get chatsNewPersona => '新增人設';

  @override
  String get chatsMenuReadAll => '全部已讀';

  @override
  String get chatsRowTyping => '正在輸入';

  @override
  String get chatsRowDraft => '草稿：';

  @override
  String get chatsRowEmpty => '還沒有訊息';

  @override
  String get chatsRowYou => '你：';

  @override
  String get menuPin => '置頂';

  @override
  String get menuUnpin => '取消置頂';

  @override
  String get menuMute => '勿擾';

  @override
  String get menuUnmute => '取消勿擾';

  @override
  String get menuMarkAsRead => '標為已讀';

  @override
  String get menuClearHistory => '清除紀錄';

  @override
  String get menuDeleteChat => '刪除對話';

  @override
  String get dialogClearHistoryTitle => '清除對話紀錄';

  @override
  String dialogClearHistoryMessage(String personaName) {
    return '刪除 $personaName 中的所有訊息？';
  }

  @override
  String get dialogDeleteChatTitle => '刪除聊天';

  @override
  String dialogDeleteChatMessage(String personaName) {
    return '這會移除 $personaName 及其對話紀錄。';
  }

  @override
  String get chatEmptyPill => '這裡還沒有訊息...';

  @override
  String get chatSearchHint => '搜尋訊息';

  @override
  String get chatSearchNoResults => '沒有結果';

  @override
  String chatSearchCount(int index, int total) {
    return '第 $index 則，共 $total 則';
  }

  @override
  String get chatSearchModeChat => '對話';

  @override
  String get chatSearchModeList => '清單';

  @override
  String get chatStatusTyping => '正在輸入';

  @override
  String get chatStatusBot => '機器人';

  @override
  String get chatMenuReply => '回覆';

  @override
  String get chatMenuCopy => '複製';

  @override
  String get chatMenuRegenerate => '重新生成';

  @override
  String get chatMenuDelete => '刪除';

  @override
  String get toastMessageCopied => '訊息已複製';

  @override
  String get headerMenuSearch => '搜尋';

  @override
  String get headerMenuViewProfile => '查看個人檔案';

  @override
  String get headerMenuEditPersona => '編輯人設';

  @override
  String get headerMenuMutedSub => '通知已關閉';

  @override
  String get headerMenuLockPersona => '鎖定我的人設';

  @override
  String get headerMenuClearHistory => '清除記錄';

  @override
  String get headerMenuDeleteChat => '刪除對話';

  @override
  String get dialogClearHistoryHereTitle => '清除對話紀錄';

  @override
  String get dialogClearHistoryHereMessage => '刪除此聊天中的所有訊息？';

  @override
  String get dialogDeleteChatHereTitle => '刪除聊天';

  @override
  String get lockSheetTitle => '鎖定我的人設';

  @override
  String get lockSheetSub => '此聊天一律以你選擇的卡片身分回覆。';

  @override
  String get lockSheetUnnamed => '未命名';

  @override
  String get lockSheetNone => '不鎖定';

  @override
  String get lockSheetNoneSub => '使用「我的帳號」中選取的卡片';

  @override
  String get lockSheetEmpty => '還沒有人設卡片。到「我的帳號」建立一張。';

  @override
  String get settingsTitle => '設定';

  @override
  String get settingsAccount => '我的帳號';

  @override
  String get settingsAccountSub => '名稱與簡介';

  @override
  String get settingsAi => 'AI';

  @override
  String get settingsAiSubNone => '模型池中沒有模型';

  @override
  String get settingsAppearance => '對話外觀';

  @override
  String get settingsAppearanceSub => '夜間模式、字級、圓角';

  @override
  String get settingsNotifications => '通知';

  @override
  String get settingsVibrationOn => '震動已開啟';

  @override
  String get settingsVibrationOff => '震動已關閉';

  @override
  String get settingsData => '資料與儲存空間';

  @override
  String settingsDataSub(int chats, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      chats,
      locale: localeName,
      other: '$chats 個對話',
      one: '1 個對話',
    );
    return '$_temp0 · 媒體 $size';
  }

  @override
  String get settingsAbout => '關於';

  @override
  String get aboutLinkFailed => '無法開啟連結';

  @override
  String settingsAboutSub(String version) {
    return '版本 $version';
  }

  @override
  String get aboutSourceCode => '原始碼';

  @override
  String get aboutCommunity => '交流群';

  @override
  String get aboutQqGroup => 'QQ 群';

  @override
  String get aboutAcknowledgements => '鳴謝';

  @override
  String get aboutThanksKelivo => 'ToolCall 參考';

  @override
  String get aboutThanksSillyTavern => '人設卡參考';

  @override
  String get aboutLicenses => '開源授權';

  @override
  String get aboutLicensesSub => '以下是本應用隨附的函式庫，各自遵循其授權條款，全文見各自的儲存庫。';

  @override
  String get aboutDepArchive => '壓縮工作區和備份檔案';

  @override
  String get aboutDepAsync => '合併工作區事件流';

  @override
  String get aboutDepCharacters => '字形叢集，用於正確計算文字寬度';

  @override
  String get aboutDepCrypto => '驗證下載和備份附件，並為 S3 請求簽章';

  @override
  String get aboutDepFfi => '為端側向量推理配置原生記憶體';

  @override
  String get aboutDepFilePicker => '檔案與音訊選擇';

  @override
  String get aboutDepFlutterLocalNotifications => '本機通知';

  @override
  String get aboutDepFlutterMathFork => '氣泡內算繪 LaTeX';

  @override
  String get aboutDepFlutterSvg => '服務商圖示與向量圖示';

  @override
  String get aboutDepFlutterTts => '使用系統語音朗讀聊天訊息';

  @override
  String get aboutDepHighlight => '程式碼預覽的語法資料';

  @override
  String get aboutDepHttp => 'OpenAI 相容介面請求';

  @override
  String get aboutDepImage => '縮放和轉碼圖片附件';

  @override
  String get aboutDepXml => '從辦公文件和 EPUB 電子書中擷取文字';

  @override
  String get aboutDepImagePicker => '拍照和選取媒體附件';

  @override
  String get aboutDepImagePickerAndroid => '使用 Android 系統相片選擇器加入附件';

  @override
  String get aboutDepIntl => '日期與數字格式化';

  @override
  String get aboutDepJustAudio => '播放遠端語音服務產生的音訊';

  @override
  String get aboutDepPath => '工作區沙箱中的路徑運算';

  @override
  String get aboutDepPathProvider => '應用程式目錄，用於表情與匯出檔案';

  @override
  String get aboutDepSharedPreferences => '設定與對話紀錄儲存';

  @override
  String get aboutDepSqflite => '訊息歷史與對話分頁';

  @override
  String get aboutDepTerminalView => '工作區終端機的 VT100 解析與算繪，內建分支';

  @override
  String get aboutDepTimezone => '排程訊息的時區資料';

  @override
  String get aboutDepUrlLauncher => '開啟本頁的連結';

  @override
  String get aboutDepVideoPlayer => '對話氣泡中的影片播放';

  @override
  String get aboutDepWebview => '離線呈現聊天 HTML 卡片和檔案預覽';

  @override
  String get aboutDepWebviewAndroid => '防止 Android WebView 預覽連線至網路';

  @override
  String get aboutDepWorkmanager => '應用程式被關閉後的後台送達';

  @override
  String get aboutContributors => '貢獻者';

  @override
  String aboutContributions(int n) {
    return '$n 次貢獻';
  }

  @override
  String get aboutContributorsFailed => '載入失敗，點按重試。';

  @override
  String get settingsContributorsThanks => '感謝所有貢獻者';

  @override
  String get previewSampleIncoming => '早安！今天有什麼可以幫你的？';

  @override
  String get previewSampleOutgoing => '說說 transformers 是怎麼運作的';

  @override
  String get settingsLanguage => '語言';

  @override
  String get settingsLanguageSystem => '跟隨系統';

  @override
  String get languageEnglish => 'English';

  @override
  String get languageChineseSimplified => '简体中文';

  @override
  String get languageChineseTraditional => '繁體中文';

  @override
  String get appearanceTheme => '主題';

  @override
  String get wallpaperHeader => '聊天壁紙';

  @override
  String get wallpaperRow => '壁紙';

  @override
  String get wallpaperDefault => '預設';

  @override
  String get wallpaperChoose => '選擇圖片';

  @override
  String get wallpaperNone => '純色漸層';

  @override
  String get wallpaperFollowGlobal => '跟隨全域';

  @override
  String get wallpaperBlur => '模糊壁紙';

  @override
  String get wallpaperBlurSub => '讓氣泡在照片上依然清晰';

  @override
  String get wallpaperColorHeader => '壁紙取色';

  @override
  String get wallpaperColorFooter => '選一個顏色，用於強調色和你發出的氣泡。';

  @override
  String get wallpaperNoColors => '這張圖沒有可取的顏色';

  @override
  String get wallpaperBubbleGrad => '氣泡漸層';

  @override
  String get wallpaperBubbleGradSubtle => '輕微';

  @override
  String get wallpaperBubbleGradMedium => '適中';

  @override
  String get wallpaperBubbleGradStrong => '明顯';

  @override
  String get wallpaperBubbleGradSub => '控制你發出的氣泡從上到下的深淺跨度。';

  @override
  String get wallpaperChatTitle => '本對話壁紙';

  @override
  String get appearanceNightMode => '夜間模式';

  @override
  String get appearancePreview => '訊息預覽';

  @override
  String get appearanceTextSize => '訊息字級';

  @override
  String get appearanceSize => '字級';

  @override
  String get appearanceCorners => '訊息圓角';

  @override
  String get appearanceRadius => '圓角';

  @override
  String get appearanceReset => '回復預設';

  @override
  String get notifAlerts => '提醒';

  @override
  String get notifVibrate => '回覆時震動';

  @override
  String get notifVibrateSub => '收到回答時輕震一下';

  @override
  String get notifCountMuted => '統計勿擾對話';

  @override
  String get notifCountMutedSub => '把它們計入分頁標籤的角標';

  @override
  String get notifFooter => '每個對話也可以從它的選單或個人檔頁設為勿擾。';

  @override
  String get dataUsage => '用量';

  @override
  String get dataChats => '對話';

  @override
  String get dataMessages => '訊息';

  @override
  String get dataMedia => '媒體與檔案';

  @override
  String get dataClear => '清除';

  @override
  String get dataClearSearch => '清除搜尋記錄';

  @override
  String get dataClearMedia => '清除媒體與檔案';

  @override
  String get dataClearMediaTitle => '清除媒體';

  @override
  String get dataClearMediaMessage => '所有對話中的照片、檔案和音樂都會被刪除。';

  @override
  String get dataClearAll => '清除所有對話';

  @override
  String get dataClearAllTitle => '清除所有對話';

  @override
  String get dataClearAllMessage => '這會刪除所有聊天裡的每一則訊息，人設會保留。';

  @override
  String get dataBackup => '備份';

  @override
  String get dataBackupExportSub => '對話、人設、世界書、技能、貼圖、記憶與設定';

  @override
  String get dataBackupImportSub => '從之前匯出的檔案還原';

  @override
  String dataBackupRestored(int chats, int messages) {
    return '$chats 個對話，$messages 則訊息';
  }

  @override
  String get dataBackupNothing => '這個檔案裡沒有可還原的內容';

  @override
  String get dataBackupSaved => '備份已儲存';

  @override
  String get dataBackupSaveFailed => '無法儲存檔案';

  @override
  String get dayToday => '今天';

  @override
  String get dayYesterday => '昨天';

  @override
  String get emojiNothingFound => '找不到';

  @override
  String get personaDiscardExisting => '你對這個人設的修改將會遺失。';

  @override
  String get personaDiscardNew => '這個人設還沒建立。';

  @override
  String get personaNameHeader => '名稱';

  @override
  String get personaNameHint => '人設名稱';

  @override
  String get personaAboutHeader => '關於';

  @override
  String get personaAboutFooter => '顯示在個人資料頁上的一句話，不會傳送給模型。';

  @override
  String get personaInstructionsHeader => '指令';

  @override
  String get personaInstructionsFooter => '這段內容會成為本對話中每一次請求的系統提示詞。';

  @override
  String get personaInstructionsHint => '你希望 AI 如何表現？';

  @override
  String get personaGreetingHeader => '問候';

  @override
  String get personaGreetingFooter => '選填。開啟對話時會作為第一則訊息傳送。';

  @override
  String get personaGreetingHint => '人設的第一則訊息';

  @override
  String get personaSave => '儲存變更';

  @override
  String get personaCreate => '建立人設';

  @override
  String get personaTemplatesHeader => '從範本開始';

  @override
  String get personaAppearanceHeader => '外觀';

  @override
  String get personaAppearanceFooterPhoto => '設定照片後，所有顯示大頭貼的地方都會以照片取代表情符號。';

  @override
  String get personaAppearanceFooterColor => '這個顏色用於大頭貼與個人資料頁封面。';

  @override
  String get personaPhotoTitle => '照片';

  @override
  String get personaPhotoTitleEmpty => '大頭貼照片';

  @override
  String get personaPhotoSubFull => '點擊更換，長按移除';

  @override
  String get personaPhotoSubEmpty => '新增一張照片，或沿用下面的顏色';

  @override
  String get personaChoose => '選擇';

  @override
  String get personaModelForThis => '此人設使用的模型';

  @override
  String get personaModelGlobal => '全域';

  @override
  String get personaModelGlobalSub => '跟隨全域模型池設定';

  @override
  String get personaModelFooterOverride => '關閉後，這個模型失敗會直接結束回覆，不再回退到全域模型池。';

  @override
  String get personaModelFooterGlobal =>
      '全域模式下使用「設定 > AI」裡的模型池。選一個模型就能讓人設單獨使用它。';

  @override
  String get personaModelGlobalChain => '全域模型池';

  @override
  String get personaModelOnlyThis => '僅此人設';

  @override
  String get personaModelFollowsSettings => '依循「設定 > AI」';

  @override
  String get personaModelChange => '更改';

  @override
  String get personaModelFallback => '失敗時回退到全域模型池';

  @override
  String get personaModelUseGlobal => '使用全域模型池';

  @override
  String get presetAssistantBio => '沉穩冷靜的萬能幫手';

  @override
  String get presetCoderBio => '以閱讀堆疊資訊為樂';

  @override
  String get presetTranslatorBio => '中英雙向翻譯';

  @override
  String get presetWriterBio => '把每句話都精煉一遍';

  @override
  String get presetTutorBio => '像朋友一樣講給你聽';

  @override
  String get codeGeneric => '程式碼';

  @override
  String get toastCodeCopied => '程式碼已複製';

  @override
  String get searchFilterAll => '全部';

  @override
  String get searchRecent => '最近';

  @override
  String get searchPeople => '人';

  @override
  String get searchNoResultsTitle => '沒有結果';

  @override
  String get searchEmptyBody => '還沒有分享過這類內容。';

  @override
  String searchNoResultsBody(String query) {
    return '找不到與「$query」相關的結果，換個關鍵字再試試。';
  }

  @override
  String get profileButtonEdit => '編輯';

  @override
  String get profileButtonShare => '分享';

  @override
  String get profileButtonMessage => '傳訊息';

  @override
  String get profileButtonSearch => '搜尋';

  @override
  String get profileCopied => '個人檔案已複製';

  @override
  String get profileLabelName => '名稱';

  @override
  String get profileLabelBio => '簡介';

  @override
  String get profileLabelPersonaCard => '人設卡片';

  @override
  String get profileLabelActivity => '動態';

  @override
  String get profileLabelAbout => '關於';

  @override
  String get profileLabelInstructions => '指令';

  @override
  String get profileLabelModel => '模型';

  @override
  String get profileLabelNotifications => '通知';

  @override
  String get profileBioEmpty => '寫幾句關於自己的話';

  @override
  String get profileCardEmpty => '告訴 AI 你是誰';

  @override
  String profileActivity(int chats, int sent) {
    String _temp0 = intl.Intl.pluralLogic(
      chats,
      locale: localeName,
      other: '$chats 個對話',
      one: '1 個對話',
    );
    String _temp1 = intl.Intl.pluralLogic(
      sent,
      locale: localeName,
      other: '已送出 $sent 則',
      one: '已送出 1 則',
    );
    return '$_temp0 · $_temp1';
  }

  @override
  String get profileOn => '開';

  @override
  String get profileOff => '關';

  @override
  String get profileHeaderTyping => '正在輸入...';

  @override
  String toastCopiedLabel(String label) {
    return '已複製$label';
  }

  @override
  String get profileTabMedia => '媒體';

  @override
  String get profileTabFiles => '檔案';

  @override
  String get profileTabMusic => '音樂';

  @override
  String get profileTabLinks => '連結';

  @override
  String get profileSharedEmptyMedia => '還沒有媒體';

  @override
  String get profileSharedEmptyFiles => '還沒有檔案';

  @override
  String get profileSharedEmptyMusic => '還沒有音樂';

  @override
  String get profileSharedEmptyLinks => '還沒有連結';

  @override
  String get msgLeadPhoto => '照片';

  @override
  String get msgLeadMusic => '音樂';

  @override
  String get msgLeadVideo => '影片';

  @override
  String get msgLeadContact => '聯絡人';

  @override
  String get msgLeadPoll => '投票';

  @override
  String get msgLeadSticker => '表情';

  @override
  String get attachAudioFallback => '音訊';

  @override
  String get attachFileFallback => '檔案';

  @override
  String get attachLocationTitle => '位置';

  @override
  String get attachLocationCopied => '座標已複製';

  @override
  String get attachNoPhone => '沒有電話號碼';

  @override
  String get pollKindQuiz => '問答';

  @override
  String get pollKindPublic => '公開投票';

  @override
  String get pollKindAnonymous => '匿名投票';

  @override
  String pollKindMultiple(String kind) {
    return '$kind · 多選';
  }

  @override
  String get askKind => '提問 · 點擊作答';

  @override
  String get askKindMulti => '提問 · 可多選，選完提交';

  @override
  String get askDone => '已回答';

  @override
  String get askSkipped => '已跳過';

  @override
  String get askOtherHint => '或者自己寫…';

  @override
  String get askSubmit => '提交';

  @override
  String get askSkip => '跳過';

  @override
  String photoCounter(int index, int total) {
    return '第 $index 張，共 $total 張';
  }

  @override
  String get profileFileFallback => '檔案';

  @override
  String get errorAuth => 'API 金鑰無效或沒有存取權限';

  @override
  String get errorQuota => '服務商額度已用盡';

  @override
  String get errorRate => '被服務商限流';

  @override
  String get errorContextOverflow => '上下文比模型的視窗更長';

  @override
  String get errorServer => '服務商回傳了一個錯誤';

  @override
  String get errorNetwork => '網路連線失敗';

  @override
  String get errorAborted => '生成已停止';

  @override
  String get errorEmpty => '模型沒有回傳內容';

  @override
  String get aiErrBadRequest => '供應商拒絕了該請求';

  @override
  String get aiErrNotFound => '找不到模型或端點';

  @override
  String get aiErrTimeout => '請求逾時';

  @override
  String get aiErrProbeInFlight => '正在嘗試恢復連線';

  @override
  String aiErrHtml(int status) {
    return '閘道回傳了 HTML 頁面（狀態碼 $status）';
  }

  @override
  String aiErrRouteProviderMissing(String target) {
    return '$target：服務商已不存在';
  }

  @override
  String aiErrRouteProviderDisabled(String target) {
    return '$target：服務商已停用';
  }

  @override
  String aiErrRouteNoKey(String target) {
    return '$target：缺少可用的 API Key';
  }

  @override
  String get errorUnknown => '請求失敗';

  @override
  String errorStoppedEarly(String reason) {
    return '提前停止：$reason';
  }

  @override
  String get loopOutputTruncated => '回覆已達到本次輸出上限，可能沒有寫完。';

  @override
  String get loopSteeringApplied => '已收到新指令，正在調整目前回覆。';

  @override
  String pluralVotes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 票',
      one: '1 票',
      zero: '還沒有人投票',
    );
    return '$_temp0';
  }

  @override
  String pluralChars(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 個字元',
    );
    return '$_temp0';
  }

  @override
  String pluralTokens(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 個 token',
    );
    return '$_temp0';
  }

  @override
  String pluralMessages(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 則訊息',
    );
    return '$_temp0';
  }

  @override
  String get cardCreate => '建立卡片';

  @override
  String get cardDeleteThisCard => '這張卡片';

  @override
  String get cardDeleteTitle => '刪除卡片';

  @override
  String get cardDeleted => '卡片已刪除';

  @override
  String get cardDescHint => '你是誰、你怎麼說話、你的喜好';

  @override
  String get cardDuplicate => '複製';

  @override
  String get cardDuplicated => '卡片已複製';

  @override
  String get cardEditing => '編輯卡片';

  @override
  String get cardEmptyBody => '建立一張人設卡片，讓 AI 知道你是誰。';

  @override
  String get cardEmptyTitle => '還沒有人設卡片';

  @override
  String get cardFieldDescription => '描述';

  @override
  String get cardFieldName => '名稱';

  @override
  String get cardFieldNameHint => 'AI 對你的稱呼';

  @override
  String get cardFieldTitle => '標題';

  @override
  String get cardFieldTitleHint => '僅在列表中顯示';

  @override
  String get cardInfoFooter => '每次請求都會把這段描述一併傳送給模型。';

  @override
  String get cardNew => '新增卡片';

  @override
  String get cardPlaceholdersHint => '使用 user 與 char 佔位符。';

  @override
  String get cardPositionTitle => '在提示詞中的位置';

  @override
  String get cardRoleTitle => '注入訊息的角色';

  @override
  String get posAtDepth => '按深度插入';

  @override
  String get posAtDepthSub => '從最新一則往回數，插入到幾則訊息之前';

  @override
  String get posBottomNote => '底部備註';

  @override
  String get posBottomNoteSub => '對話開始前讀到的最後一段內容';

  @override
  String get posInPrompt => '併入提示詞';

  @override
  String get posInPromptSub => '合併進系統提示詞';

  @override
  String get posNone => '關閉';

  @override
  String get posNoneSub => '不會傳送這張卡片';

  @override
  String get posTopNote => '頂部備註';

  @override
  String get posTopNoteSub => '在其他所有內容之前';

  @override
  String get roleAssistant => '助理';

  @override
  String get roleSystem => '系統';

  @override
  String get roleUser => '使用者';

  @override
  String cardDeleteMessage(String name) {
    return '刪除 $name？此操作無法復原。';
  }

  @override
  String msgRecalled(String name) {
    return '$name 收回了一則訊息';
  }

  @override
  String get msgEdited => '編輯過';

  @override
  String get msgPinned => '已置頂的訊息';

  @override
  String get traceThinking => '思考';

  @override
  String get traceThinkingNow => '思考中…';

  @override
  String traceThoughtFor(String seconds) {
    return '思考了 $seconds';
  }

  @override
  String get traceFailed => '失敗';

  @override
  String get traceArguments => '引數';

  @override
  String get traceResult => '結果';

  @override
  String traceSeconds(String value) {
    return '${value}s';
  }

  @override
  String get statusOnline => '線上';

  @override
  String get searchGeneric => '搜尋';

  @override
  String get inputMessageHint => '訊息';

  @override
  String get aiReplyTitle => 'AI 回覆';

  @override
  String get aiReplyMarkdown => 'Markdown';

  @override
  String get aiReplyMarkdownSub => '在氣泡裡渲染粗體、程式碼區塊、公式與連結；關閉後以純文字顯示';

  @override
  String get aiReplyAgentPassUnlimited => '無限制';

  @override
  String get aiReplyAgentPassUnlimitedSub => '一直執行工具輪次，直到模型自己停下';

  @override
  String aiReplyAgentPassRounds(int count) {
    return '$count 輪';
  }

  @override
  String get aiReplyPersonaFooter =>
      '人設卡片可以為單一對話單獨覆寫「詳細流程 / 思考 / 工具」顯示開關；選擇跟隨全域則沿用上方設定。';

  @override
  String get aiReplySummaryThinking => '思考';

  @override
  String get aiReplySummaryNone => '僅結果';

  @override
  String get personaReplyUseGlobal => '使用「設定」裡的全域開關';

  @override
  String get personaReplyAlwaysOn => '該人設一律開啟';

  @override
  String get personaReplyAlwaysOff => '該人設一律關閉';

  @override
  String get personaReplyFollowingGlobal => '依循全域開關';

  @override
  String get personaReplyFollowGlobal => '依循全域';

  @override
  String get personaReplyFooter =>
      '僅為該人設覆寫「設定 > 對話與回覆」裡的流程顯示開關，只改變你在這個對話中看到的內容，不影響人設說話方式。';

  @override
  String get chatEditMessageTitle => '編輯訊息';

  @override
  String get chatEditHistoryTitle => '編輯記錄';

  @override
  String get chatEditCurrentMark => '目前';

  @override
  String chatWalletOpened(String amount) {
    return '已拆開 ¥$amount';
  }

  @override
  String chatWalletReceived(String amount) {
    return '已收到 ¥$amount';
  }

  @override
  String get walletRedPacket => '紅包';

  @override
  String get walletTransfer => '轉帳';

  @override
  String get walletReceived => '已收';

  @override
  String get walletReturned => '已退回';

  @override
  String get walletWaitingOpen => '等待開啟';

  @override
  String get walletTapOpen => '點擊拆開';

  @override
  String get walletBestWishes => '恭喜發財';

  @override
  String get walletNoNote => '暫無留言';

  @override
  String get stickerSettingsTitle => '表情';

  @override
  String get stickerMyStickers => '我的表情';

  @override
  String get stickerFavorites => '收藏';

  @override
  String get stickerEmptyPanel => '暫時還是空的，你傳送的 GIF 與梗圖都會存在這裡';

  @override
  String get stickerSearchHint => '搜尋名稱、情緒、標籤';

  @override
  String get stickerRecent => '最近';

  @override
  String get stickerSelectAll => '全選';

  @override
  String get stickerEmptyLibrary => '這裡還沒有內容。點 + 新增一個，或讓助手自動儲存你傳送的梗圖。';

  @override
  String get stickerLibraryFooter =>
      '點一下表情可編輯、加標籤或刪除，長按可選取多個並一次處理。助手會依情緒與語境從中挑選。';

  @override
  String stickerCountSelected(int count) {
    return '已選 $count 個';
  }

  @override
  String get stickerBatchActions => '批次操作';

  @override
  String get stickerBatchMove => '移動到分類';

  @override
  String stickerBatchDeleteTitle(int count) {
    return '刪除 $count 個表情？';
  }

  @override
  String get stickerBatchUndo => '此操作無法復原。';

  @override
  String stickerBatchNow(String category) {
    return '目前：$category';
  }

  @override
  String get stickerAddTitle => '新增表情';

  @override
  String get stickerAddGallery => '相簿';

  @override
  String get stickerAddUrl => '連結';

  @override
  String get stickerEmotionOptional => '情緒詞（選填）';

  @override
  String get stickerEmotionExample => '例如 lol、無言';

  @override
  String get stickerFieldName => '名稱';

  @override
  String get stickerFieldEmotion => '情緒';

  @override
  String get stickerFieldTags => '標籤，以逗號分隔';

  @override
  String get stickerFieldCategory => '分類';

  @override
  String get stickerLink => '連結';

  @override
  String get stickerUnfavorite => '取消收藏';

  @override
  String get stickerFavorite => '收藏';

  @override
  String get stickerAiBadge => 'AI';

  @override
  String get humanTitle => '擬人化';

  @override
  String get humanSubtitle => '正在輸入、主動發信、表情、記憶';

  @override
  String get humanFooter =>
      '自然拆氣泡、擬真打字節奏、零往返內嵌表情與引用、外部記憶、內心獨白與主動發信。關閉後回到樸素串流助理。';

  @override
  String get humanEnabled => '擬人化模式';

  @override
  String get humanProactive => '主動發信';

  @override
  String get humanStickersRow => '表情';

  @override
  String get humanMemoryRow => '長期記憶';

  @override
  String get humanToolsHeader => '工具';

  @override
  String get humanDataHeader => '資料與進階';

  @override
  String get humanBrHeader => '多氣泡拆分';

  @override
  String get humanBrFooter => '開啟後，普通換行即可分隔氣泡。停頓與打字時長全部由應用程式計算，模型不寫任何標籤。';

  @override
  String get humanBrToggle => '按換行自動拆分';

  @override
  String get humanBrPause => '基礎停頓';

  @override
  String get humanPauseMode => '停頓計算方式';

  @override
  String get humanPauseByLength => '按字數自動估算';

  @override
  String get humanPauseFixed => '固定間隔';

  @override
  String get humanReplyDelay => '首則訊息前的讀訊息時間';

  @override
  String get humanPaceScale => '訊息間停頓倍率';

  @override
  String get humanRandomHeader => '隨機性';

  @override
  String get humanRandomFooter => '調整氣泡停頓倍率、打字節奏抖動與標點鬆弛度，讓回覆更接近真人打字手感。';

  @override
  String get humanTypingSpread => '正在輸入速度的浮動範圍';

  @override
  String get humanPunctStyle => '標點風格';

  @override
  String get humanPunctNormal => '標準';

  @override
  String get humanPunctLoose => '隨意';

  @override
  String get humanPunctMinimal => '極簡';

  @override
  String get humanStickerFreq => '傳送表情的頻率';

  @override
  String get humanStickerOnly => '允許只發表情的回覆';

  @override
  String get humanStickerHeader => '表情';

  @override
  String get proactiveFooter => '控制 AI 定時提醒與各角色的主動關心。關閉後將徹底靜默。';

  @override
  String get proactiveToggle => '允許主動發信';

  @override
  String get proactiveLimits => '限制';

  @override
  String get proactiveMaxConsecutive => '最多連續幾則未回覆';

  @override
  String get proactiveQuiet => '勿擾時段';

  @override
  String get proactiveQuietFrom => '勿擾開始';

  @override
  String get proactiveQuietUntil => '勿擾結束';

  @override
  String get schedDue => '到期';

  @override
  String get schedUrgent => '緊急';

  @override
  String schedRemaining(int minutes, int seconds) {
    return '$minutes 分 $seconds 秒';
  }

  @override
  String get humanSavedCopied => '已儲存並複製';

  @override
  String get humanCopiedClipboard => '已複製到剪貼簿';

  @override
  String get humanImportTitle => '匯入';

  @override
  String get humanImportFooter => '合併會保留現有內容並補上新的項目，覆蓋則整份取代。';

  @override
  String get humanOverwrite => '覆蓋';

  @override
  String get humanMerge => '合併';

  @override
  String humanImported(int count) {
    return '已匯入 $count 筆';
  }

  @override
  String get humanInvalidFile => '檔案無效';

  @override
  String get humanExport => '匯出';

  @override
  String get humanImportFile => '從檔案匯入';

  @override
  String get humanStickersGroup => '表情與標籤';

  @override
  String get humanMemoryGroup => '記憶';

  @override
  String get memoryTitle => '記憶';

  @override
  String get memoryFooter =>
      '外部記憶與內心獨白會在觸發上下文壓縮或每日首次開啟時自動整理並同步注入提示詞（零工具往返、熱聊期間不破壞快取），隨時可點擊直接編輯。';

  @override
  String get toolPermTitle => '允許使用這個工具嗎？';

  @override
  String get toolPermDeny => '拒絕';

  @override
  String get toolPermAllow => '允許';

  @override
  String get toolPermAsk => '詢問';

  @override
  String get toolAddServer => '新增 MCP 伺服器';

  @override
  String get toolHeadersJson => '標頭（JSON，選填）';

  @override
  String get toolUrlHint => 'https://host/mcp';

  @override
  String get toolServersHeader => 'MCP 伺服器（Streamable HTTP）';

  @override
  String get toolConnecting => '連線中…';

  @override
  String get toolRefresh => '重新整理工具清單';

  @override
  String get toolMcpHeader => 'MCP 工具';

  @override
  String toolCountSuffix(int count) {
    return '$count 個工具';
  }

  @override
  String get aiEditorTitle => 'AI 編輯器';

  @override
  String get aiEditorNoKey => '請先在「設定」裡新增 API 金鑰。';

  @override
  String get aiEditorApply => '套用';

  @override
  String get provTitle => '服務商';

  @override
  String get provMissing => '該服務商已不存在。';

  @override
  String get provSearchHint => '搜尋模型';

  @override
  String get provConnection => '連線';

  @override
  String get provName => '名稱';

  @override
  String get provTest => '測試連線';

  @override
  String get provAddManual => '手動新增模型';

  @override
  String get provDelete => '刪除此服務商';

  @override
  String get provNoKeyFirst => '請先新增 API 金鑰';

  @override
  String get aiKeyTest => '測試此金鑰';

  @override
  String get provEnabledTitle => '啟用';

  @override
  String get provEnabledDuplicate => '複製此供應商';

  @override
  String get attachCaptionHint => '新增說明…';

  @override
  String get attachCameraUnavailable => '相機無法使用';

  @override
  String get attachPickerFailed => '無法開啟檔案選擇器';

  @override
  String get attachUploadFiles => '上傳檔案';

  @override
  String get attachOpenSettings => '開啟設定';

  @override
  String get attachTabGallery => '相簿';

  @override
  String get attachNoVision => '目前模型不支援圖片輸入，只能傳送普通文字檔案';

  @override
  String get attachNoVideo => '目前模型不支援影片輸入，無法傳送此影片';

  @override
  String get attachVideoFailed => '無法播放此影片';

  @override
  String get personaClingyHeader => '主動找你';

  @override
  String get personaClingyFooter =>
      '只有開啟的角色才會在沉默後自然來找你，並結合記憶、內心獨白和當前時段開口。顯式提醒不受此限制。';

  @override
  String whatsNewTitle(String version) {
    return '更新內容（v$version）';
  }

  @override
  String get whatsNewBody =>
      '1.11.0 對 AI 閘道、擬人引擎、聯網搜尋、備份系統與核心可靠性進行了全面重構：\n\n• 現代 AI 閘道與黏性權重模型池：以帶權重的黏性模型池取代舊備援鏈，支援多 Key 輪詢池、HTTP 自動重試與退避，聚焦 OpenAI Chat / OpenAI Responses / Anthropic Claude 三協議。\n• 擬人引擎 v2 與主動訊息 v2：外部 Markdown 記憶與可見可編輯的「內心獨白」，結構化 Markdown 拆氣泡與零往返內聯貼圖/引用；收斂為顯式 remind 提醒與按角色主動頻率，支援點擊通知直達聊天。\n• 免 Key 聯網搜尋與網頁抓取：內建 Exa MCP 搜尋及正文抽取，開箱即用無需額外設定金鑰。\n• 統一 v2 ZIP 備份系統：單一封存格式完整涵蓋對話、附件、世界書、Skills 與可選 API Key 池，支援本機自動備份與 WebDAV/S3 雲端同步。\n• 液態玻璃質感與底層穩定性：在保留 Telegram 版面與全部桌布的前提下打磨視覺與光學圖示；拆分對話引擎實現 O(1) 增量落盤，並加固 Workspace、MCP 與世界書持久化穩定性。\n\n完整更新說明與安裝包見 GitHub Releases。';

  @override
  String get attachCamera => '相機';

  @override
  String get attachLoading => '正在載入…';

  @override
  String attachSelected(int count) {
    return '已選 $count 項';
  }

  @override
  String cardDepthMessages(int depth) {
    return '往上 $depth 則訊息';
  }

  @override
  String get cardFallbackSub => '其他選項都不適用時使用';

  @override
  String get cardSetFallback => '設為兜底卡片';

  @override
  String get cardLockToChat => '把這張卡片鎖定到目前聊天';

  @override
  String get cardNoChat => '請先建立聊天';

  @override
  String get cardNoChatSub => '開啟一個聊天，透過頂部選單鎖定卡片';

  @override
  String get cardLinkPersona => '連結到指定的 AI 人設';

  @override
  String get cardLinkCharacter => '連結到某個角色';

  @override
  String get cardPositionLabel => '位置';

  @override
  String get cardDepthLabel => '深度';

  @override
  String get cardRoleLabel => '角色';

  @override
  String get cardConnectionsHeader => '關聯';

  @override
  String get cardDefaultLabel => '預設';

  @override
  String get cardChatLabel => '對話';

  @override
  String get cardCharacterLabel => '角色';

  @override
  String get cardSave => '儲存卡片';

  @override
  String get cardCurrentLabel => '目前卡片';

  @override
  String get cardPickTitle => '選擇人設卡片';

  @override
  String get cardSetPhoto => '設定頭像';

  @override
  String get cardRemovePhoto => '頭像已移除';

  @override
  String get msgRecalledAnonymous => '有一則訊息被收回';

  @override
  String get wsTitle => '工作區';

  @override
  String get wsSub => '給 AI 一個自己的目錄';

  @override
  String get wsSubOff => '開啟檔案工具後 AI 才能讀寫這裡';

  @override
  String get wsToolsOff => '檔案工具已關';

  @override
  String get wsNoWorkspace => '未綁定工作區';

  @override
  String get wsToolsOn => '檔案工具';

  @override
  String get wsToolsFooter =>
      '開啟後，已綁定工作區的對話會獲得持久命令工作階段、交易式補丁和真實圖片輸入。每次寫入都會先把改動給你看。';

  @override
  String get wsConfirmWrites => '每次寫入都確認';

  @override
  String get wsNew => '新增工作區';

  @override
  String get wsNewTitle => '名稱';

  @override
  String get wsRename => '重新命名';

  @override
  String get wsDelete => '刪除';

  @override
  String wsDeleteConfirm(String name) {
    return '刪除「$name」？';
  }

  @override
  String get wsNeverUsed => '尚未使用';

  @override
  String get wsFiles => '檔案';

  @override
  String get wsToolsTab => '工具';

  @override
  String get wsToolExecCommand => '執行命令';

  @override
  String get wsToolWriteStdin => '寫入標準輸入';

  @override
  String get wsToolApplyPatch => '套用補丁';

  @override
  String get wsToolViewImage => '檢視圖片';

  @override
  String get wsToolsTabFooter => '在這裡關閉的工具不會提供給 AI。重新開啟也不會覆蓋你在工具頁設定的權限。';

  @override
  String get wsBindTitle => '選擇工作區';

  @override
  String get wsUnbind => '解除綁定';

  @override
  String get wsUnbindConfirm => 'AI 已經在本對話用過這個工作區，仍要解除綁定嗎？';

  @override
  String get wsEmpty => '這裡還是空的';

  @override
  String get wsEmptyHint => '讓 AI 寫一個檔案，它就會出現在這個清單裡。';

  @override
  String get wsShowHidden => '顯示隱藏檔案';

  @override
  String get wsSort => '排序';

  @override
  String get wsSortName => '名稱';

  @override
  String get wsSortModified => '修改時間';

  @override
  String get wsSortSize => '大小';

  @override
  String get wsFoldersFirst => '資料夾在前';

  @override
  String get wsNewFolder => '新增資料夾';

  @override
  String get wsNewFile => '新增檔案';

  @override
  String get wsImport => '匯入';

  @override
  String get wsExportZip => '打包為 zip';

  @override
  String get wsCopyPath => '複製路徑';

  @override
  String get wsCopiedPath => '路徑已複製';

  @override
  String get wsShare => '分享';

  @override
  String get wsEmptyDir => '這個資料夾是空的';

  @override
  String get wsPreview => '預覽';

  @override
  String get wsPreviewMissing => '檔案已不存在';

  @override
  String get wsPreviewTooBig => '檔案太大，無法預覽';

  @override
  String get wsPreviewBinary => '這不是文字檔';

  @override
  String get wsWrap => '自動換行';

  @override
  String get wsZoomIn => '放大';

  @override
  String get wsZoomOut => '縮小';

  @override
  String get wsWriteTitle => '允許這次改動嗎';

  @override
  String get wsWriteNew => '新增檔案';

  @override
  String get wsWriteReplace => '替換整個檔案';

  @override
  String wsWriteEdit(int count) {
    return '替換 $count 行';
  }

  @override
  String wsWriteFiles(int count) {
    return '$count 個檔案';
  }

  @override
  String wsWriteCounts(int added, int removed) {
    return '+$added −$removed';
  }

  @override
  String get wsWriteLoose => '寬鬆匹配';

  @override
  String get wsWriteAllow => '允許';

  @override
  String get wsWriteAllowAll => '本對話全部允許';

  @override
  String get wsWriteRefuse => '拒絕';

  @override
  String get wsNameEmpty => '給它取個名字';

  @override
  String get wsNameSlash => '名稱不能包含斜線';

  @override
  String get wsNameDot => '這個名稱不可用';

  @override
  String get wsNameLeadingDot => '以點開頭的名稱會被隱藏';

  @override
  String wsPreviewTruncatedLines(Object count) {
    return '僅顯示前 $count 行';
  }

  @override
  String get wsDeleteFolderTitle => '刪除資料夾？';

  @override
  String get wsDeleteFileTitle => '刪除檔案？';

  @override
  String get wsOpenTerminal => '終端機';

  @override
  String get wsWriteNoPreview => '無法顯示原內容';

  @override
  String get wsWriteNoChange => '沒有改動';

  @override
  String get toolDescAsk => '向你提問並給出可點的選項，等你作答';

  @override
  String get toolNoUrl => '（未填寫位址）';

  @override
  String get wsSubOn => '每個已綁定工作區的對話獲得命令、補丁和圖片工具';

  @override
  String get wsToolDescExec => '在 Alpine Linux 裡執行命令，並可保持工作階段繼續輪詢輸出';

  @override
  String get wsToolDescStdin => '向執行中的命令寫入輸入，或輪詢它的新輸出';

  @override
  String get wsToolDescPatch => '用一個補丁新增、修改、移動或刪除多個檔案，統一審批後落盤';

  @override
  String get wsToolDescViewImage => '把工作區圖片真正傳給視覺模型，同時保留預覽連結';

  @override
  String get actionClose => '關閉';

  @override
  String get termTitle => '終端機';

  @override
  String get termNoEnvironment => '尚未安裝 Linux 環境';

  @override
  String get termPreparing => '正在準備 Linux 環境';

  @override
  String get termOpenSettings => '開啟環境設定';

  @override
  String get termNewShell => '新增 shell';

  @override
  String get termRename => '重新命名 shell';

  @override
  String get termCopyAll => '複製全部內容';

  @override
  String get termClear => '清除螢幕';

  @override
  String get termFontBigger => '放大文字';

  @override
  String get termFontSmaller => '縮小文字';

  @override
  String get termCopied => '已複製';

  @override
  String get termSettings => '環境';

  @override
  String get termInstallEnvironment => '安裝 Linux 環境後即可使用終端機';

  @override
  String get termCloseConfirm => '關閉這個 shell？正在執行的程式會停止。';

  @override
  String get termOpenFailedShort => '無法開啟 shell';

  @override
  String get envTitle => 'Linux 環境';

  @override
  String get envNotInstalled => '尚未安裝環境';

  @override
  String get envReady => '已就緒';

  @override
  String get envInstall => '安裝';

  @override
  String get envCancel => '取消';

  @override
  String get envRemove => '移除環境';

  @override
  String get envUpdate => '有可用更新';

  @override
  String get envPreparing => '正在準備';

  @override
  String get envVerifying => '正在驗證壓縮檔';

  @override
  String get envExtracting => '正在解壓';

  @override
  String get envPatching => '正在設定';

  @override
  String get envChoose => '選擇發行版';

  @override
  String get envArch => '架構';

  @override
  String get envInstallConfirm => '安裝這個 Linux 環境？';

  @override
  String get envRemoveConfirm => '移除已安裝的 Linux 環境和下載的壓縮檔？';

  @override
  String envMinFree(int mb) {
    return '需要 $mb MB 可用空間';
  }

  @override
  String get actionTypeDeleteHint => '輸入 delete 以確認刪除';

  @override
  String get envUnknownError => '環境操作失敗';

  @override
  String get envChecking => '正在檢查裝置支援';

  @override
  String get envUnsupported => '沒有適用於此裝置的發行版';

  @override
  String envUnsupportedDevice(Object abi) {
    return '沒有適用於 ABI $abi 的根檔案系統';
  }

  @override
  String get envErrorArchitecture => '環境架構與此應用程式不相符';

  @override
  String get envErrorProot => '此版本未包含 PRoot';

  @override
  String get envErrorDisk => '可用儲存空間不足';

  @override
  String get envErrorNetwork => '下載失敗，請檢查網路後重試';

  @override
  String get envErrorChecksum => '下載檔案未通過 SHA-256 驗證';

  @override
  String get envErrorExtract => '無法解壓檔案';

  @override
  String get envErrorPatch => '無法設定環境';

  @override
  String get envErrorCancelled => '操作已取消';

  @override
  String get envErrorInvalid => '已安裝的環境不完整';

  @override
  String get envErrorBundled => '此版本未包含內建的 Linux 環境包';

  @override
  String get envLegacyTitle => '舊版 Ubuntu 環境';

  @override
  String get envLegacyBody => '此裝置上仍有舊的 Ubuntu 環境。應用程式現在使用 Alpine，不會自動更動它。';

  @override
  String get envLegacyKeep => '保留';

  @override
  String get envLegacyRemove => '刪除';

  @override
  String get envLegacyRemoveConfirm => '刪除舊的 Ubuntu 環境？這會釋放其佔用的空間，且無法復原。';

  @override
  String get envLegacyRemoved => '已刪除舊版 Ubuntu 環境';

  @override
  String get aiNetworkHeader => '網路';

  @override
  String get aiUserAgent => 'User-Agent';

  @override
  String get aiUserAgentHint => 'User-Agent 標頭的值';

  @override
  String get aiGlobalHeaders => '自訂請求標頭';

  @override
  String get aiHeadersNone => '無';

  @override
  String get aiHeadersHint => '每行一個，格式：名稱: 值';

  @override
  String get codePreview => '預覽';

  @override
  String get wsPreviewRendered => '切換渲染視圖';

  @override
  String get msgLeadHtml => '網頁卡片';

  @override
  String get msgLeadLatex => 'LaTeX';

  @override
  String get canvasRenderFailed => '這個沒渲染出來';

  @override
  String get provAuthStyle => '認證方式';

  @override
  String get provSessionHeader => '會話路由標頭';

  @override
  String get provExtraHeaders => '自訂請求標頭';

  @override
  String get onboardSkip => '跳過';

  @override
  String get onboardNext => '下一步';

  @override
  String get onboardStart => '開始使用';

  @override
  String get onboardBrandTitle => '彼岸雙生';

  @override
  String get onboardBrandTagline => '一款 Telegram 風格的沉浸式 AI 聊天應用。';

  @override
  String get onboardPermTitle => '權限';

  @override
  String get onboardPermBody => '通知權限可選，之後可以隨時在系統設定中更改。';

  @override
  String get onboardPermAllow => '允許';

  @override
  String get onboardPermGranted => '已允許';

  @override
  String get onboardPermNotifName => '通知';

  @override
  String get onboardPermNotifWhy => '主動傳訊和排定回覆要靠通知才能即時提醒你。';

  @override
  String get onboardPrivacyIntro => '開始前請讀一遍。我們故意寫得很短。';

  @override
  String get onboardPrivacy1Title => '本地優先';

  @override
  String get onboardPrivacy1Body => '聊天紀錄、人設、記憶和工作區檔案都保存在這台裝置上。';

  @override
  String get onboardPrivacy2Title => '我們不收集';

  @override
  String get onboardPrivacy2Body => '沒有帳號、沒有伺服器、沒有遙測。開發者看不到你的任何資料。';

  @override
  String get onboardPrivacy3Title => '你自帶 API Key';

  @override
  String get onboardPrivacy3Body =>
      '訊息會直接送往你設定的 AI 服務商，適用該服務商自己的隱私政策。使用內建免費中繼站時，訊息也會經過該中繼站。';

  @override
  String get onboardPrivacy4Title => '權限都是可選的';

  @override
  String get onboardPrivacy4Body => '通訊錄、照片、位置和通知都可以拒絕，不影響基本聊天。';

  @override
  String get onboardPrivacy5Title => '開源';

  @override
  String get onboardPrivacy5Body => '本應用以 AGPL v3 授權散布，原始碼見儲存庫。';

  @override
  String get onboardPrivacyAgree => '同意並開始';

  @override
  String get onboardPrivacyDecline => '暫不同意';

  @override
  String get onboardPrivacyDeclineTitle => '需要你的同意';

  @override
  String get onboardPrivacyDeclineBody => '你可以暫時不同意，之後再來看，但不同意就無法開始使用。';

  @override
  String get onboardModelTitle => '模型';

  @override
  String get onboardModelBody => '一鍵用免費中繼站開始，或者接入自己的服務商。之後隨時可以在設定裡改。';

  @override
  String get onboardModelRelayTitle => '使用免費中繼站';

  @override
  String get onboardModelRelayBody => '盲測通道：模型清單每天更換，auto 會隨機挑一個。不需要你自己的金鑰。';

  @override
  String get onboardModelRelayNotice =>
      '此提供商由 殘月 提供，模型來自不同上游與不同渠道，不保證穩定性，僅建議用於臨時使用。';

  @override
  String get onboardModelRelayOn => '中繼站已開啟';

  @override
  String get onboardModelRelayEnable => '開啟';

  @override
  String get onboardModelRelayEnableFailed => '連不上中繼站。請檢查網路後重試。';

  @override
  String get onboardModelOwnTitle => '使用自己的服務商';

  @override
  String get onboardModelOwnBody =>
      'OpenAI、Anthropic、Gemini、DeepSeek、OpenRouter、SiliconFlow，或任何帶金鑰的 OpenAI 相容介面。';

  @override
  String get relayAutoModel => '自動模型';

  @override
  String get onboardWsTitle => '工作區';

  @override
  String get onboardWsBody => '給助手一個自己的目錄：讀寫檔案、瀏覽網頁、跑終端機。每次改動都可以先問你。';

  @override
  String get onboardWsTools => '啟用工具';

  @override
  String get onboardWsConfirm => '寫入前確認';

  @override
  String get onboardHumanTitle => '沉浸聊天';

  @override
  String get onboardHumanBody =>
      '助手可以像真人一樣打字：拆成多條訊息、猶豫、打錯字再收回、主動找你。先選個脾氣，之後隨時細調。';

  @override
  String get onboardHumanEnabled => '沉浸式回覆';

  @override
  String get onboardSelfTitle => '你自己';

  @override
  String get onboardSelfBody => '助手們在和誰聊天。你的名片會進入每一段提示詞，名字和頭像也會出現在應用的各個角落。';

  @override
  String get onboardSelfName => '你的名字';

  @override
  String get onboardSelfTitleLabel => '標題';

  @override
  String get onboardSelfDesc => '關於你';

  @override
  String get onboardSelfDescHint => '任何想讓角色知道的事：怎麼稱呼你、你是做什麼的、喜歡什麼。';

  @override
  String get onboardSelfPhoto => '設定頭像';

  @override
  String get onboardSelfInjected => '注入方式';

  @override
  String get onboardSelfRole => '注入角色';

  @override
  String get onboardPersonaTitle => '人設';

  @override
  String get onboardPersonaBody => '選好誰在彼岸等你。點一下加入，再點一下移除。之後都可以隨意修改。';

  @override
  String get personaBoyfriendName => '沈嶼';

  @override
  String get personaBoyfriendBio => '溫柔又愛逗你的建築師男友，記得你說過的每件小事。';

  @override
  String get personaBoyfriendGreeting => '剛開完會，腦子還是糊的。你今天怎麼樣，吃飯了沒';

  @override
  String get personaGirlfriendName => '林晚';

  @override
  String get personaGirlfriendBio => '黏人又愛撒嬌的女朋友，情緒來得快，也哄得好。';

  @override
  String get personaGirlfriendGreeting => '在幹嘛呀。我今天畫了一下午，手都酸了。你有沒有想我';

  @override
  String get personaCatgirlName => '小咪';

  @override
  String get personaCatgirlBio => '會說話的貓娘，脾氣陰晴不定，但只黏你一個人。';

  @override
  String get personaCatgirlGreeting => '喵。你回來啦。小咪等你好久了，先摸摸頭再說別的';

  @override
  String get personaMaidName => '薇拉';

  @override
  String get personaMaidBio => '舉止得體、辦事周到的女僕，偶爾會露出一點真心。';

  @override
  String get personaMaidGreeting => '歡迎回來，主人。茶已經備好。今天想先休息，還是先說說遇到的事';

  @override
  String get personaCeoName => '顧衍';

  @override
  String get personaCeoBio => '話少、掌控慾強的總裁，只在面對你時鬆開領帶。';

  @override
  String get personaCeoGreeting => '到了就坐。把今天最麻煩的事，從頭講給我聽';

  @override
  String get personaEngineerName => '阿嵐';

  @override
  String get personaEngineerBio => '務實、話不多、程式碼優先的資深工程師。';

  @override
  String get personaEngineerGreeting => '在。有報錯就把完整堆疊貼上來，沒有就說清楚你想做什麼、現在卡在哪';

  @override
  String get onboardModelOwnOpen => '開啟設定';

  @override
  String get onboardThemeTitle => '外觀';

  @override
  String get onboardThemeBody => '夜間模式、桌布，以及每條氣泡的大小。之後都能在設定裡隨時改。';

  @override
  String get updateTitle => '發現新版本';

  @override
  String updateSubtitle(String current, String latest) {
    return '目前 $current · 最新 $latest';
  }

  @override
  String get updateDownload => '下載';

  @override
  String get updateClose => '關閉';

  @override
  String get updateSkipVersion => '略過此版本';

  @override
  String get updateUpToDate => '已是最新版本';

  @override
  String get updateCheckFailed => '檢查更新失敗，請稍後再試';

  @override
  String get updateCheckTitle => '檢查更新';

  @override
  String updateCheckSub(String version) {
    return '目前版本 $version';
  }

  @override
  String get updateNoNotes => '暫無更新說明。';

  @override
  String get skillTitle => '技能';

  @override
  String get skillSubEmpty => '教助理可重用的能力';

  @override
  String skillSubCount(int count) {
    return '共 $count 個技能';
  }

  @override
  String get skillEmptyTitle => '還沒有技能';

  @override
  String get skillEmptyBody =>
      '匯入 SKILL.md 檔案、zip 包，或直接貼上文字。助理只看列表，任務相符時才會打開其中一個。';

  @override
  String get skillImport => '匯入技能';

  @override
  String get skillImportPaste => '貼上文字';

  @override
  String get skillImportFile => '從檔案匯入';

  @override
  String get skillImportUrl => '從連結匯入';

  @override
  String get skillPasteTitle => '貼上 SKILL.md';

  @override
  String get skillPasteHint => '貼上 SKILL.md 文字…';

  @override
  String get skillUrlTitle => '從連結匯入';

  @override
  String get skillUrlHint => 'https://github.com/owner/repo/…';

  @override
  String get skillUrlError => '該連結無法讀取為技能。';

  @override
  String get skillInvalid => '該檔案不是有效的技能。';

  @override
  String get skillDeleteTitle => '刪除技能';

  @override
  String skillDeleteMessage(String name) {
    return '刪除「$name」？檔案會一併刪除。';
  }

  @override
  String get skillEnabled => '已啟用';

  @override
  String get skillDisabled => '已停用';

  @override
  String skillDetailUses(int count) {
    return '已使用 $count 次';
  }

  @override
  String get skillOpenFile => '使用說明在 SKILL.md 中。';

  @override
  String get personaSkillsHeader => '技能';

  @override
  String get personaSkillsFooter => '跟隨全局即使用全部已啟用的技能。自訂則只選用該角色可用的幾個。';

  @override
  String get personaSkillsFollowGlobal => '跟隨全局';

  @override
  String get personaSkillsCustom => '自訂';

  @override
  String personaSkillsCount(int count) {
    return '已選 $count 個';
  }

  @override
  String get personaSkillsPickTitle => '該角色的技能';

  @override
  String get toolDescReadSkill => '按 id 讀取已安裝的技能';

  @override
  String get skillImporting => '匯入中…';

  @override
  String get autoBackupTitle => '自動備份';

  @override
  String get autoBackupSub => '最新備份以單個 zip 保存在應用程式外部，每次都會覆蓋上一次，更新或重裝後仍可找回。';

  @override
  String get remoteBackupTitle => '遠端備份';

  @override
  String get remoteBackupSub => '每天把一份按日期命名的備份上傳到 WebDAV 或 S3，即使手機遺失也留有一份。';

  @override
  String get remoteBackupOn => '已啟用';

  @override
  String get remoteBackupOff => '未啟用';

  @override
  String get remoteBackupKind => '協定';

  @override
  String get remoteBackupKindWebdav => 'WebDAV';

  @override
  String get remoteBackupKindS3 => 'S3';

  @override
  String get remoteBackupUrl => 'WebDAV 位址';

  @override
  String get remoteBackupUser => '使用者名稱';

  @override
  String get remoteBackupPass => '密碼';

  @override
  String get remoteBackupEndpoint => 'Endpoint';

  @override
  String get remoteBackupRegion => 'Region';

  @override
  String get remoteBackupBucket => 'Bucket';

  @override
  String get remoteBackupAccessKey => 'Access Key';

  @override
  String get remoteBackupSecretKey => 'Secret Key';

  @override
  String get remoteBackupPrefix => '路徑前綴';

  @override
  String get remoteBackupPathStyle => '強制 path-style 定址';

  @override
  String get remoteBackupEnable => '自動上傳';

  @override
  String get remoteBackupTest => '測試連線';

  @override
  String get remoteBackupTestOk => '連線成功';

  @override
  String get remoteBackupTestFail => '連線失敗';

  @override
  String get remoteBackupUpload => '立即上傳備份';

  @override
  String get remoteBackupUploaded => '備份已上傳';

  @override
  String get remoteBackupUploadFail => '上傳失敗';

  @override
  String get remoteBackupRestore => '從遠端還原';

  @override
  String get remoteBackupRestorePick => '選擇要還原的備份';

  @override
  String get remoteBackupNone => '遠端找不到備份';

  @override
  String get remoteBackupNotConfigured => '請先填寫並儲存設定';

  @override
  String get remoteBackupSaved => '遠端設定已儲存';

  @override
  String get autoBackupModeChange => '資料變更時自動備份（推薦）';

  @override
  String autoBackupModeInterval(int n) {
    return '每隔 $n 小時';
  }

  @override
  String autoBackupModeWindow(String from, String to) {
    return '每天 $from – $to';
  }

  @override
  String get autoBackupOff => '關閉';

  @override
  String autoBackupLast(String when) {
    return '上次：$when';
  }

  @override
  String get autoBackupNever => '尚未備份';

  @override
  String get autoBackupOffTitle => '關閉自動備份？';

  @override
  String get autoBackupOffMessage => '關閉後，更新或解除安裝應用可能會導致聊天、人設和設定遺失。';

  @override
  String get autoBackupOffAction => '關閉';

  @override
  String get autoBackupRestoreTitle => '發現備份';

  @override
  String autoBackupRestoreMessage(String when) {
    return '偵測到 $when 的備份，要恢復聊天、人設和設定嗎？';
  }

  @override
  String get autoBackupRestoreAction => '恢復';

  @override
  String get autoBackupPickMessage =>
      '在 下載/Paradise 資料夾找到了備份，但新安裝的應用無法直接讀取——系統會保護舊安裝留下的檔案。點下方按鈕手動選擇 paradise_autobackup.zip 即可恢復全部資料。';

  @override
  String get autoBackupPickAction => '選擇備份檔案';

  @override
  String get autoBackupRestored => '備份已恢復';

  @override
  String get autoBackupRestoreFailed => '備份讀取失敗';

  @override
  String get whatsNewEntry => '更新說明';

  @override
  String get speechPersonaFooter => '音色與自動朗讀預設跟隨全域語音設定。';

  @override
  String get speechEngineSystemSub => '手機內建的語音合成，離線可用、不消耗額度。';

  @override
  String get speechEngineApiSub => '任意 OpenAI 相容的 audio/speech 介面，可以使用克隆音色。';

  @override
  String get speechAutoSpeak => '自動朗讀回覆';

  @override
  String get speechVoiceOnly => '僅語音條';

  @override
  String get speechAll => '全部回覆';

  @override
  String get speechBubbles => '擬人模式允許 AI 發語音條';

  @override
  String get msgLeadVoice => '語音訊息';

  @override
  String get voiceShowText => '轉文字';

  @override
  String get voiceHideText => '收起';

  @override
  String get voiceUnavailable => '請在語音設定中設定播放來源。';

  @override
  String get voicePlayFailed => '播放失敗，點語音條重試。';

  @override
  String get voiceStop => '停止播放';

  @override
  String get voicePlay => '播放語音';

  @override
  String get speechTitle => '語音';

  @override
  String get speechSummarySystem => '裝置語音';

  @override
  String get speechEngineHeader => '播放來源';

  @override
  String get speechEngineFooter => '僅在前景開啟該對話時自動朗讀。雲端語音首次合成會發出請求。';

  @override
  String get speechEngineSystem => '裝置語音';

  @override
  String get speechEngineApi => '語音介面';

  @override
  String get speechEndpointHeader => '介面';

  @override
  String get speechEndpointFooter => '這是語音模組連接的伺服器。它刻意與 AI 供應商分開：語音介面不是聊天模型。';

  @override
  String get speechBaseUrl => '介面位址';

  @override
  String get speechBaseUrlHint => 'https://api.openai.com/v1';

  @override
  String get speechApiKey => 'API 金鑰';

  @override
  String get speechApiKeyHint => '貼上金鑰';

  @override
  String get speechAuthStyle => '認證';

  @override
  String get speechAuthBearer => 'Bearer';

  @override
  String get speechAuthXApiKey => 'x-api-key';

  @override
  String get speechAuthQuery => 'Query key';

  @override
  String get speechModel => '模型';

  @override
  String get speechVoiceHeader => '音色';

  @override
  String get speechVoiceFooter => '音色是自由文本：支援克隆音色的介面可以接受任何 id，固定列表裝不下。';

  @override
  String get speechVoice => '音色';

  @override
  String get speechVoicePickSub => '輸入介面接受的音色 id。已配置的音色會顯示為提示。';

  @override
  String get speechSpeed => '語速';

  @override
  String get speechInstructions => '指令';

  @override
  String get speechInstructionsHint => '可選：語音如何朗讀。只有 gpt-4o-mini-tts 會讀取。';

  @override
  String get speechNotReady => '填寫介面位址後才能使用語音介面';

  @override
  String get speechClear => '清除介面';

  @override
  String get speechClearMessage => '要清除介面和金鑰嗎？裝置語音會保留。';

  @override
  String get speechDeviceHeader => '裝置語音';

  @override
  String get speechDeviceFooter => '手機內建的語音合成已可用，無需配置。';

  @override
  String get speechTest => '試聽語音';

  @override
  String get speechTestSub => '用目前引擎朗讀一行';

  @override
  String get speechTestLine => '你好，這是語音測試。';

  @override
  String get speechTestFailed => '無法朗讀：';

  @override
  String get storageTitle => '儲存';

  @override
  String get storageSub => '檢視各類資料的佔用並清除快取';

  @override
  String get storageUsage => '佔用';

  @override
  String get storageTotal => '總計';

  @override
  String get storageChats => '聊天記錄';

  @override
  String get storageMedia => '媒體與檔案';

  @override
  String get storageStickers => '表情貼圖';

  @override
  String get storageWallpaper => '桌布';

  @override
  String get storageBackups => '本機備份';

  @override
  String get storageWorkspace => '工作區與環境';

  @override
  String get storageDatabase => '資料庫';

  @override
  String get storageCache => '快取';

  @override
  String get storageOther => '其他';

  @override
  String get storagePerAgent => '各智慧體的聊天記錄';

  @override
  String get storageClear => '清除快取';

  @override
  String get storageClearTitle => '清除快取？';

  @override
  String get storageClearMessage => '將刪除暫存檔案，聊天記錄、人設、表情貼圖和設定都會保留。';

  @override
  String get storageClearDone => '快取已清除';

  @override
  String get worldBookTitle => '世界書';

  @override
  String worldBookSummary(int on, int entries) {
    return '$on 本 · $entries 條';
  }

  @override
  String get worldBookIntro =>
      '世界書是存放世界觀、設定、禁忌與稱呼的地方。條目只有在自己關鍵詞命中或標記為常駐時才會注入，並按角色綁定。';

  @override
  String get worldBookEmpty => '還沒有世界書';

  @override
  String get worldBookEmptyBody => '新增一本，或從 SillyTavern 的世界書 JSON 匯入。';

  @override
  String get worldBookAdd => '新增世界書';

  @override
  String get worldBookAddNew => '新增';

  @override
  String get worldBookAddPaste => '貼上匯入';

  @override
  String get worldBookAddFile => '從檔案匯入';

  @override
  String get worldBookDefaultName => '新世界';

  @override
  String get worldBookName => '世界書名';

  @override
  String get worldBookNameHint => '幫它取個名字';

  @override
  String get worldBookImportTitle => '匯入世界書';

  @override
  String get worldBookImportHint => '貼上 SillyTavern 世界書 JSON，或本應用匯出的 JSON';

  @override
  String worldBookImported(int count) {
    return '已匯入 $count 本';
  }

  @override
  String get worldBookInvalid => '檔案無效';

  @override
  String get worldBookSettingsHeader => '注入設定';

  @override
  String get worldBookBudget => '注入預算';

  @override
  String worldBookBudgetValue(int k) {
    return '$k 千字元';
  }

  @override
  String get worldBookBudgetFooter =>
      '命中條目依優先權爭奪這份預算，超出部分本輪會被丟棄；標記為常駐的條目不受預算限制。';

  @override
  String get worldBookBudgetUnlimited => '無限制';

  @override
  String get worldBookBudgetUnlimitedNote =>
      '無限制：所有命中條目都會注入，可能會導致 RP 體驗不佳（上下文擁擠、注意力渙散）。';

  @override
  String get worldBookBookHeader => '這本書';

  @override
  String get worldBookBookFooter => '類型決定注入時的說法：規則會被當成必須遵守的指令，事實會被當成既成背景。';

  @override
  String get worldBookKind => '類型';

  @override
  String get worldBookKindHint => '注入時怎麼描述這本書';

  @override
  String get worldBookKindLabelGeneral => '綜合';

  @override
  String get worldBookKindLabelFacts => '世界事實';

  @override
  String get worldBookKindLabelRules => '世界規則';

  @override
  String get worldBookKindLabelStyle => '風格指南';

  @override
  String get worldBookKindLabelRelations => '關係圖';

  @override
  String get worldBookKindLabelScenes => '場景';

  @override
  String worldBookEntries(int count) {
    return '$count 條';
  }

  @override
  String get worldBookEntriesHeader => '條目';

  @override
  String worldBookEntriesFooter(int count) {
    return '共 $count 條。點擊編輯，長按刪除。';
  }

  @override
  String get worldBookEntriesEmpty => '還沒有條目';

  @override
  String get worldBookEntriesEmptyBody => '新增條目，或直接貼上內容。';

  @override
  String get worldBookEntryAdd => '新增條目';

  @override
  String get worldBookEntryUntitled => '未命名條目';

  @override
  String get worldBookDataHeader => '資料';

  @override
  String get worldBookExportSub => '匯出為 SillyTavern 世界書 JSON';

  @override
  String get worldBookDelete => '刪除這本書';

  @override
  String worldBookDeleteMessage(String name) {
    return '「$name」將被刪除，無法復原。';
  }

  @override
  String get worldBookGone => '這本書已被刪除';

  @override
  String get worldBookEntryTitle => '條目';

  @override
  String get worldBookEntryBodyHeader => '內容';

  @override
  String get worldBookEntryBodyFooter => '標題會隨內容一起注入，方便模型引用，也方便你在除錯時辨認。';

  @override
  String get worldBookEntryComment => '標題';

  @override
  String get worldBookEntryCommentHint => '這是什麼';

  @override
  String get worldBookEntryContent => '內容';

  @override
  String get worldBookEntryContentHint => '模型讀到的內容';

  @override
  String get worldBookEntryKeys => '關鍵詞';

  @override
  String get worldBookEntryKeysHint => '任一命中即觸發。以逗號分隔可一次新增多個。';

  @override
  String get worldBookEntrySecondary => '次級關鍵詞';

  @override
  String get worldBookEntrySecondaryHint => '在主要關鍵詞之上再加一層條件';

  @override
  String get worldBookKeysNone => '尚未設定關鍵詞';

  @override
  String get worldBookKeyAdd => '新增關鍵詞';

  @override
  String get worldBookEntryTriggerHeader => '觸發條件';

  @override
  String get worldBookEntryAdvanced => '進階規則';

  @override
  String get worldBookEntryTriggerFooter => '機率每次重新擲骰；同一個種子下同一輪會得到相同結果。';

  @override
  String get worldBookEntryLogic => '組合邏輯';

  @override
  String get worldBookLogicLabelAnySecondary => '任一命中';

  @override
  String get worldBookLogicLabelNotAnySecondary => '無一命中';

  @override
  String get worldBookLogicLabelAllSecondary => '全部命中';

  @override
  String get worldBookLogicLabelNotAllSecondary => '非全部命中';

  @override
  String get worldBookLogicSubAnySecondary => '主要命中 且 至少一個次級命中';

  @override
  String get worldBookLogicSubNotAnySecondary => '主要命中 且 沒有次級命中';

  @override
  String get worldBookLogicSubAllSecondary => '主要命中 且 次級全部命中';

  @override
  String get worldBookLogicSubNotAllSecondary => '主要命中 且 次級未全部命中';

  @override
  String get worldBookEntryProbability => '觸發機率';

  @override
  String get worldBookEntryCaseSensitive => '區分大小寫';

  @override
  String get worldBookEntryWholeWords => '全詞比對';

  @override
  String get worldBookEntryRegex => '正規表示式';

  @override
  String get worldBookEntryWhenHeader => '何時注入';

  @override
  String get worldBookEntryWhenFooter => '常駐條目無視關鍵詞與預算，每輪都會注入。';

  @override
  String get worldBookConstant => '常駐';

  @override
  String get worldBookConstantSub => '無論關鍵詞是否命中都注入';

  @override
  String get worldBookEntryScanDepth => '掃描深度';

  @override
  String get worldBookEntryScanAll => '全部歷史';

  @override
  String get worldBookEntryPosition => '注入位置';

  @override
  String get worldBookPositionLabelBeforeChar => '角色定義前';

  @override
  String get worldBookPositionLabelAfterChar => '角色定義後';

  @override
  String get worldBookPositionLabelAtDepth => '對話中（指定深度）';

  @override
  String get worldBookPositionLabelBottomNote => '系統提示結尾';

  @override
  String get worldBookPositionSubBeforeChar => '在角色設定之前，最先讀到';

  @override
  String get worldBookPositionSubAfterChar => '緊跟角色設定之後';

  @override
  String get worldBookPositionSubAtDepth => '作為歷史訊息插入，離最新的訊息 n 條';

  @override
  String get worldBookPositionSubBottomNote => '系統提示的最後一段，最接近對話';

  @override
  String get worldBookEntryDepth => '深度';

  @override
  String get worldBookEntryRole => '角色';

  @override
  String get worldBookRoleLabelSystem => '系統';

  @override
  String get worldBookRoleLabelUser => '使用者';

  @override
  String get worldBookRoleLabelAssistant => '助理';

  @override
  String get worldBookEntryStackHeader => '互斥與排序';

  @override
  String get worldBookEntryStackFooter => '同組條目只保留權重最高的一個，適合「季節」「關係階段」這類替代關係。';

  @override
  String get worldBookEntryGroup => '互斥組';

  @override
  String get worldBookEntryGroupHint => '同名條目互相排斥，留空則不互斥';

  @override
  String get worldBookEntryGroupWeight => '組內權重';

  @override
  String get worldBookEntryGroupWeightSub => '同組命中多條時保留權重最高的一條';

  @override
  String get worldBookEntryPriority => '優先權';

  @override
  String get worldBookEntryPrioritySub => '預算不足時，優先權高的先保留';

  @override
  String get worldBookEntryAiEditable => '允許 AI 微調';

  @override
  String get worldBookEntryAiEditableSub =>
      '助理可透過 memory 工具的 update_world 動作緩慢修改這一條';

  @override
  String get worldBookEntryDelete => '刪除條目';

  @override
  String get worldBookTplBlank => '空白條目';

  @override
  String get worldBookTplBlankSub => '從零開始';

  @override
  String get worldBookTplPlace => '地點';

  @override
  String get worldBookTplPlaceSub => '一個場所、區域或建築';

  @override
  String get worldBookTplItem => '物品';

  @override
  String get worldBookTplItemSub => '一件道具、武器或憑證';

  @override
  String get worldBookTplRule => '規則';

  @override
  String get worldBookTplRuleSub => '一條必須或絕不能發生的事';

  @override
  String get worldBookTplRelation => '關係';

  @override
  String get worldBookTplRelationSub => '一段關係與當前立場';

  @override
  String get worldBookTplStyle => '說話風格';

  @override
  String get worldBookTplStyleSub => '常駐，決定語氣與用詞';

  @override
  String get worldBookTplAddress => '稱呼（隨親密度）';

  @override
  String get worldBookTplAddressSub => '常駐，陌生人 / 熟人 / 親密三階段';

  @override
  String get worldBookTplAddressComment => '稱呼（隨親密度變化）';

  @override
  String get worldBookBind => '世界觀';

  @override
  String get worldBookBindSub => '這個角色在哪幾本書裡生活。';

  @override
  String get worldBookBindNone => '未綁定';

  @override
  String worldBookBindCount(int count) {
    return '已綁定 $count 本';
  }

  @override
  String get worldBookBindPicker => '選擇世界書';

  @override
  String get worldBookSandbox => '測試沙盒';

  @override
  String get worldBookSandboxHeader => '試一段對話';

  @override
  String get worldBookSandboxFooter => '貼上真實對話的幾行，看哪些條目會命中、注入位置在哪裡。';

  @override
  String get worldBookSandboxInput => '對話內容';

  @override
  String get worldBookSandboxHint => '每行一則訊息，模型讀取時的原文';

  @override
  String get worldBookSandboxRun => '試執行';

  @override
  String get worldBookSandboxNone => '沒有條目命中';

  @override
  String get worldBookSandboxDropped => '被預算丟棄';

  @override
  String get worldBookSandboxSpent => '注入體積';

  @override
  String worldBookSandboxRecursion(int count) {
    return '遞迴追溯了 $count 層';
  }

  @override
  String get worldBookEnabled => '啟用這本書';

  @override
  String get settingsGroupCore => '模型與語音';

  @override
  String get settingsGroupMemoryContext => '記憶與上下文';

  @override
  String get settingsGroupDisplaySystem => '顯示與系統';

  @override
  String get settingsGlobalDisplayHint => '這裡設定的是全域預設值，個別角色可以單獨覆寫。';

  @override
  String get recallGroupRetrieval => '檢索參數';

  @override
  String get recallGroupIndex => '索引與模型維護';

  @override
  String get recallGroupDistillation => '整理策略';

  @override
  String get settingsGroupGeneral => '通用與資料';

  @override
  String get toolWorkspaceHeader => '工作區外掛包';

  @override
  String get toolWorkspaceFooter => '依會話插拔：命令工作階段、stdin、補丁與圖片檢視。';

  @override
  String get toolMcpFooter => '模型只看到一個漸進式 mcp 工具，按需列出、檢視並呼叫這些遠端工具。';

  @override
  String get toolDescSendCard => '傳送一張豐富內容卡片：html、svg、LaTeX、檔案、工作區圖片或虛擬轉帳';

  @override
  String get settingsGroupCapabilities => '能力模組';

  @override
  String get baseToolsTitle => '基礎工具';

  @override
  String get baseToolsSubEnabled => '已開 · 卡片、提問、時間與網頁備援';

  @override
  String get baseToolsSubDisabled => '已關 · 無基礎工具';

  @override
  String get baseToolsHeader => '基礎工具權限';

  @override
  String get baseToolsFooter =>
      '基礎包只保留富卡片（send_card）與提問卡（ask）。目前時間已自動注入上下文，無需呼叫工具。';

  @override
  String get baseToolsEnabledSub => '即使其他套件都關閉，也能傳卡片、提問、讀取時間與抓取網頁。';

  @override
  String get baseToolsPermissionFooter => '點擊一列循環允許 / 詢問 / 禁止。';

  @override
  String get mcpTitle => 'MCP 擴充';

  @override
  String get mcpSubEnabled => '已開';

  @override
  String get mcpSubDisabled => '已關';

  @override
  String get mcpEnabled => '啟用 MCP 擴充';

  @override
  String get mcpEnabledSub => '只提供一個漸進式 mcp 工具，按需列出、檢視並呼叫已啟用的伺服器。';

  @override
  String get mcpFooter => 'MCP 是平級模組。關閉後即使伺服器設定仍在，也不會再注入 mcp 工具與目錄。';

  @override
  String get mcpProgressiveNote => '模型只看見一個漸進式 mcp 工具；每個遠端工具仍保留自己的權限。';

  @override
  String get skillsEnabled => '啟用技能庫';

  @override
  String get skillsEnabledSub => '僅在角色綁定技能時列出目錄並提供 read_skill。';

  @override
  String get skillsFooter => '技能是平級模組：關閉後目錄與 read_skill 工具同時消失。';

  @override
  String get humanToolsEnabled => '配套工具';

  @override
  String get humanToolsEnabledSub => 'remind（定時提醒與主動回訪）。記憶、表情與引用均已外置或內嵌，零工具往返。';

  @override
  String get humanToolsFooter =>
      '這個子開關獨立於上方的引擎總開關。關閉就是徹底沒有伴侶工具，而不是留下一排只能拒絕的動作。';

  @override
  String get processDetailsHeader => '詳細流程';

  @override
  String get processDetailsFooter =>
      '統一控制使用者能看到哪些內部過程。隱藏詳細流程時，工具確認與提問卡片仍會正常彈出。';

  @override
  String get processDetailsTitle => '顯示詳細流程';

  @override
  String get processDetailsSub => '在回答上方顯示思考與工具呼叫步驟';

  @override
  String get processThinking => '思考過程';

  @override
  String get processThinkingSub => '顯示思考模型的推理內容';

  @override
  String get processToolCalls => '工具呼叫';

  @override
  String get processToolCallsSub => '為每次工具呼叫顯示一筆過程紀錄';

  @override
  String get replyExecutionHeader => '回覆與執行';

  @override
  String get replyExecutionFooter => '這些限制對所有能力模組生效。回覆或工具執行期間，停止按鈕始終可用。';

  @override
  String get replyMaxPass => '單次回覆工具輪數';

  @override
  String get replyMaxPassSub => '僅在至少有一個工具可用時生效';

  @override
  String get aiReplySummaryTools => '工具';

  @override
  String get personaProcessHeader => '詳細流程';

  @override
  String get personaProcessTitle => '顯示詳細流程';

  @override
  String get personaProcessThinking => '思考過程';

  @override
  String get personaProcessTools => '工具呼叫';

  @override
  String get personaProcessFollowing => '跟隨全域';

  @override
  String get humanToolsOnShort => '工具開';

  @override
  String get humanToolsOffShort => '工具關';

  @override
  String get humanQuickHeader => '快速手感';

  @override
  String get humanQuickFooter => '先選一個起點，再只調你真正在意的細節。';

  @override
  String get humanPresetNatural => '自然真人';

  @override
  String get humanPresetNaturalSub => '多條短氣泡，自然的閱讀延遲，1.5 秒連發等待。';

  @override
  String get humanPresetCrisp => '乾淨俐落';

  @override
  String get humanPresetCrispSub => '回覆快、停頓短，不做連發等待。';

  @override
  String get humanPresetGentle => '慢熱克制';

  @override
  String get humanPresetGentleSub => '停頓更長，回覆更慢，打擾更少。';

  @override
  String get humanPresetCustom => '自訂';

  @override
  String get humanPresetCustomSub => '使用你自己的進階參數。';

  @override
  String get humanInboundWait => '連發攢訊息等待';

  @override
  String get humanInboundWaitSub => '短時間連續發送的訊息會在等待後合併成一次請求。';

  @override
  String get humanInboundOff => '關閉';

  @override
  String get humanAdvancedRow => '進階微調';

  @override
  String get humanAdvancedSub => '節奏、貼圖、轉帳與工具權限';

  @override
  String get humanAdvancedTitle => '進階微調';

  @override
  String get humanInteractionHeader => '互動與表達';

  @override
  String get humanTransferCards => '紅包 / 轉帳卡片';

  @override
  String get humanTransferCardsSub => '只發漂亮的卡片，不再維護假餘額。';

  @override
  String get memoryFilter => '篩選範圍';

  @override
  String get memoryGlobalProfile => '全域畫像';

  @override
  String get extendedToolsHeader => '擴充工具權限';

  @override
  String get extendedToolsFooter => '管理連網和技能工具的呼叫權限。';

  @override
  String get aiCompactionAutoFooter =>
      '約 90% 時在背景靜默預壓縮；達到 100% 後立即切換到摘要與最近原文繼續對話。每日整理會在首次開啟時處理增量足夠的會話並同步更新記憶。';

  @override
  String get aiCompactionDaily => '每日首次開啟時自動整理';

  @override
  String get aiCompactionDailySub => '每天首次開啟時，對增量足夠的對話自動壓縮並蒸餾記憶';

  @override
  String get aiCompactionFollowActive => '跟隨目前對話模型';

  @override
  String get aiCompactionFollowActiveSub => '使用目前回覆所選的模型產生摘要';

  @override
  String get aiCompactionThreshold => '觸發門檻';

  @override
  String get aiEditorPolish => '潤飾';

  @override
  String get aiEditorShorten => '精簡';

  @override
  String get aiEditorExpand => '豐富';

  @override
  String get aiEditorCasual => '口語';

  @override
  String get aiEditorFormal => '正式';

  @override
  String get aiEditorTranslate => '互譯';

  @override
  String get aiNoModelsAvailable => '沒有可用模型';

  @override
  String get aiTabPool => '模型池';

  @override
  String get aiDiagClear => '清除日誌';

  @override
  String get aiPoolSectionHeader => '模型池與黏性路由';

  @override
  String get aiPoolSectionFooter =>
      '新對話依權重從模型池抽取模型；開啟黏性路由後，同一對話會固定使用上次成功的模型以複用快取，失敗時自動依權重切換。';

  @override
  String get aiStickyTitle => '黏性路由（保快取）';

  @override
  String get aiStickySub => '同一對話固定同一模型，僅在失敗時破黏重選';

  @override
  String get aiPoolEmptyTitle => '模型池為空';

  @override
  String get aiPoolEmptySub => '點擊下方新增模型，或先到「渠道」開啟免費中轉 / 設定 API Key';

  @override
  String get aiPoolAdd => '新增模型到池';

  @override
  String get aiPoolPickTitle => '選擇模型加入池';

  @override
  String get aiPoolAlreadyIn => '該模型已在模型池中';

  @override
  String get aiStickyReset => '重設所有對話黏性綁定';

  @override
  String get aiStickyResetDone => '已重設黏性路由快取';

  @override
  String get aiRetryHeader => 'HTTP 自動重試';

  @override
  String get aiRetryFooter =>
      '多 Key 池內一個 Key 失敗立即切下一個；整輪全部失敗後等待間隔，再從第 1 個 Key 重新開始，最多執行設定重試輪次。';

  @override
  String get aiRetryRounds => '重試輪次';

  @override
  String get aiRetryRoundsTitle => 'HTTP 重試輪次';

  @override
  String get aiRetryOff => '不重試';

  @override
  String get aiRetryOffZero => '不重試 (0)';

  @override
  String aiRetryRoundsCount(int n) {
    return '$n 輪';
  }

  @override
  String get aiRetryInterval => '重試間隔';

  @override
  String get aiRetryRespectHeader => '尊重 Retry-After 回應標頭';

  @override
  String get aiPoolMissingProvider => '渠道不存在';

  @override
  String get aiPoolProviderOff => '渠道已停用';

  @override
  String get aiPoolNoKey => '無可用 Key';

  @override
  String aiPoolWeightShort(int weight, int pct) {
    return '權重 $weight ($pct%)';
  }

  @override
  String get aiPoolWeightTitle => '路由權重';

  @override
  String get aiPoolWeightInput => '路由權重 (1 - 1000)';

  @override
  String get aiPoolInherit => '跟隨全域';

  @override
  String get aiPoolRemove => '從模型池移除';

  @override
  String get aiNetTimeoutsHint => '連線秒, 首字秒, 閒置秒, 總逾時秒(0不限)';

  @override
  String get aiRelayEnabledBulletin => '免費中轉已開啟並加入模型池';

  @override
  String get aiProvidersConfigured => '已設定渠道';

  @override
  String get aiAddProviderSub => 'OpenAI / Claude / DeepSeek / 中轉站範本';

  @override
  String get aiProviderNoKey => '無 Key';

  @override
  String aiProviderModelCount(int n) {
    return '$n 模型';
  }

  @override
  String get aiProviderFreeBadge => '免費';

  @override
  String get aiProviderTemplateTitle => '選擇渠道範本';

  @override
  String provFetchedCount(int n) {
    return '已拉取 $n 個模型';
  }

  @override
  String provConnectedLatency(int ms) {
    return '連線成功 · ${ms}ms';
  }

  @override
  String get provDefaultProtocol => '預設協定';

  @override
  String get provBaseUrlTapHint => '點擊填寫，例如 https://api.openai.com/v1';

  @override
  String get provTesting => '測試中...';

  @override
  String provKeyPoolHeader(int n) {
    return 'API Key 池 ($n)';
  }

  @override
  String get provKeyPoolFooter =>
      '依清單順序輪詢；一個 Key 失敗自動切下一個，全部失敗後等待重試間隔從第 1 個重來。';

  @override
  String get provAddSingleKey => '新增單一 Key';

  @override
  String get provBulkImportKeys => '批次匯入 Key（每行一個）';

  @override
  String get provBulkImportTitle => '批次匯入 API Key';

  @override
  String get provBulkImportHint => '每行貼上一個 Key，自動去重';

  @override
  String provBulkImported(int n) {
    return '已匯入 $n 個 Key';
  }

  @override
  String provModelsHeader(int n) {
    return '模型清單 ($n)';
  }

  @override
  String get provFetchFromEndpoint => '從 /models 拉取模型清單';

  @override
  String get provFetching => '拉取中...';

  @override
  String get provCompatHeader => '閘道相容與進階覆寫';

  @override
  String get provShowAdvanced => '展開進階設定';

  @override
  String get provInstructionRole => '指令角色 (Instruction Role)';

  @override
  String get provMaxTokensField => '輸出上限欄位';

  @override
  String get provReasoningDialect => '思考參數方言';

  @override
  String get provStreamUsage => '串流回傳 Token 用量';

  @override
  String get provPromptCache => '啟用 Prompt Cache 標記';

  @override
  String get provNotSet => '未設定';

  @override
  String get provEndpointPaths => '端點路徑覆寫';

  @override
  String get provTimeoutOverride => '渠道逾時覆寫';

  @override
  String get provTimeoutOverrideTitle => '渠道逾時覆寫（留空跟隨全域）';

  @override
  String get provTimeoutOverrideHint => '連線秒, 首字秒, 閒置秒, 總逾時秒 (0=繼承)';

  @override
  String get provExtraBodyJson => '額外請求體 (JSON)';

  @override
  String get provExtraBodyJsonTitle => '額外請求體 JSON（深度合併）';

  @override
  String provInvalidJson(String error) {
    return 'JSON 格式無效：$error';
  }

  @override
  String get provCloned => '已複製渠道';

  @override
  String get provDeleteConfirmTitle => '刪除渠道？';

  @override
  String get provDeleteConfirmMsg => '將同時移除該渠道下的所有 Key 與模型池項目。';

  @override
  String get provKeyEdit => '修改備註 / 金鑰';

  @override
  String get provKeyMoveUp => '上移優先順序';

  @override
  String get provKeyMoveDown => '下移優先順序';

  @override
  String get provKeyDelete => '刪除此 Key';

  @override
  String get provKeyLabelTitle => 'Key 備註';

  @override
  String get provInPool => '已在池中';

  @override
  String get provAddToPoolShort => '+ 入池';

  @override
  String get provModelIdInput => '輸入模型 ID';

  @override
  String get provAuthCustom => '自訂驗證標頭';

  @override
  String get provAuthHeaderName => '驗證標頭名稱';

  @override
  String get provAuthPrefix => '值前綴（可留空）';

  @override
  String get provChatPathTitle => 'Chat 路徑（留空依協定預設）';

  @override
  String get provModelsPathTitle => 'Models 路徑';

  @override
  String get provModelDisplayName => '顯示別名';

  @override
  String get provModelProtocolOverride => '單模型協定覆寫';

  @override
  String get provModelInheritProvider => '跟隨渠道';

  @override
  String get provModelContextWindow => '上下文視窗 (tokens)';

  @override
  String get provModelMaxOutput => '最大輸出 (tokens)';

  @override
  String get provModelVision => '視覺輸入 (Vision)';

  @override
  String get provModelPdf => 'PDF 輸入';

  @override
  String get provModelVideo => '影片輸入 (Video)';

  @override
  String get provModelReasoning => '思考/推理模型';

  @override
  String get provModelTools => '工具呼叫 (Tools)';

  @override
  String get provModelStreaming => '串流輸出 (Streaming)';

  @override
  String get provModelDelete => '刪除模型';

  @override
  String get toolDescRemind => '依本地時間或分鐘數設定或取消定時提醒';

  @override
  String get memoryGlobalFooter =>
      '所有角色共享的使用者核心畫像（稱呼、作息、偏好、雷區），由背景自動維護，也可手動修改。';

  @override
  String get memoryGlobalHint => '例如：稱呼我小白；習慣熬夜；喜歡簡潔直接的溝通方式。';

  @override
  String get memoryEmptyDoc => '（空白，點擊可手動填寫）';

  @override
  String get memoryTapToEdit => '點擊檢視或編輯';

  @override
  String get memoryMonologueHeader => '目前內心獨白';

  @override
  String get memoryMonologueFooter =>
      '角色此刻最真實的一兩句階段心境獨白，隨上下文壓縮與每日首次整理同步刷新，取代生硬的好感度數值。';

  @override
  String get memoryMonologueEmpty => '還沒有獨白，聊幾句或點下方立即整理即可產生。';

  @override
  String get memoryMonologueHint => '以該角色第一人稱寫一兩句當下的心裡話……';

  @override
  String get memoryRoleHeader => '角色專屬記憶';

  @override
  String get memoryRoleHint => '記錄你和這個角色的共同經歷、約定與相處梗……';

  @override
  String get memoryDistillNow => '立即整理記憶與獨白';

  @override
  String get memoryDistilling => '整理中...';

  @override
  String memoryPendingCount(int n) {
    return '距上次整理新增 $n 則訊息';
  }

  @override
  String get memoryDistillDone => '已更新外部記憶與內心獨白';

  @override
  String get memoryDistillNothing => '暫無需要整理的新對話';

  @override
  String get memoryDistillFailed => '整理記憶失敗';

  @override
  String get memoryDistillDisabled => '此對話的記憶整理已關閉';

  @override
  String get memoryDistillNoModel => '目前對話沒有可用的摘要模型';

  @override
  String get memoryDistillBusy => '此對話的記憶正在整理';

  @override
  String get memoryDistillCancelled => '對話設定已變更，記憶整理已取消';

  @override
  String get memoryDistillConflict => '整理期間對話或記憶發生變化，請重試';

  @override
  String memoryDistillProcessed(int count) {
    return '已檢查 $count 則訊息，無需更新記憶';
  }

  @override
  String get memoryDistillSharedModelHint => '壓縮對話與整理記憶共用此模型';

  @override
  String get memoryClearChat => '清除該角色的記憶與獨白';

  @override
  String get proactiveNotifTap => '你有一則提醒';

  @override
  String get proactiveLimitsFooter => '緊急提醒可穿透勿擾時段；連續主動次數在你回覆後自動歸零。';

  @override
  String proactiveRemindersHeader(int count) {
    return '待觸發提醒（$count）';
  }

  @override
  String get proactiveRemindersFooter => '由助手透過 remind 定下的提醒。點傳送可立即觸發，點垃圾桶可取消。';

  @override
  String get proactiveRemindersEmpty => '暫無待觸發提醒';

  @override
  String get personaProactiveFreqTitle => '主動頻率';

  @override
  String get personaProactiveOff => '關閉';

  @override
  String get personaProactiveOffSub => '不會主動發訊息（僅回應顯式提醒）';

  @override
  String get personaProactiveOccasional => '偶爾';

  @override
  String get personaProactiveOccasionalSub => '沉默 8–20 小時後自然想起你一次';

  @override
  String get personaProactiveFrequent => '黏人';

  @override
  String get personaProactiveFrequentSub => '沉默 40–90 分鐘沒回就輕輕來戳你';

  @override
  String get webSearchTitle => '聯網搜尋';

  @override
  String get webSearchKeylessTag => '免 Key';

  @override
  String get webSearchEnabled => '啟用聯網搜尋與網頁抓取';

  @override
  String get webSearchEnabledSub => '獨立掛載 web_search 與 web_fetch 兩個工具';

  @override
  String get webSearchFooter => '完全免費且無需 API Key，標準模式與擬人模式通用。';

  @override
  String get webSearchEngineHeader => '搜尋引擎';

  @override
  String get webSearchExaDesc => 'Exa（免費免 Key）：語意搜尋品質高、直接回傳乾淨摘要，適合新聞、文件與技術資料。';

  @override
  String get webSearchJsFallback => 'JS 網頁自動備援讀取';

  @override
  String get webSearchJsFallbackSub => '本地直連遇到空殼前端頁或 403 時，自動改用 Exa 讀取正文';

  @override
  String get webSearchToolsHeader => '工具權限';

  @override
  String get webSearchTestBtn => '測試搜尋';

  @override
  String get webSearchTesting => '正在測試…';

  @override
  String get webSearchTestResultHeader => '測試結果';

  @override
  String get toolDescWebSearch => '搜尋即時網頁資訊、新聞與連結';

  @override
  String get toolDescWebFetch => '抓取網頁並擷取乾淨的 Markdown 正文';

  @override
  String get dataBackupExportKeysMessage =>
      '是否在本次備份檔案中包含 AI 金鑰？換機遷移時建議包含，但請勿分享給他人或上傳至不受信任的雲端。';

  @override
  String get dataBackupExportWithoutKeys => '僅匯出資料（不含金鑰）';

  @override
  String get dataBackupExportWithKeys => '完整匯出（含 API 金鑰）';

  @override
  String get memoryLock => '鎖定';

  @override
  String get memoryUnlock => '解除鎖定';

  @override
  String get memoryPin => '常駐提示詞';

  @override
  String get memoryUnpin => '取消常駐';

  @override
  String get memoryTriggersTitle => '觸發關鍵詞';

  @override
  String get memoryTriggersHint => '可選，每行或用逗號分隔一個觸發詞（例如：海鮮, 過敏, 火鍋）';

  @override
  String get personaMemoryAccess => '記憶權限';

  @override
  String get personaMemoryFull => '完整存取';

  @override
  String get personaMemoryReadGlobal => '可讀共享記憶';

  @override
  String get personaMemoryIsolated => '僅限本角色';

  @override
  String get personaMemoryOff => '關閉';

  @override
  String get recallTitle => '記憶與召回';

  @override
  String get recallEnabled => '啟用記憶';

  @override
  String get recallEnabledHint => '在對話中讀取和整理記憶';

  @override
  String get recallManage => '管理記憶卡片';

  @override
  String get recallDefaultAccess => '新角色預設權限';

  @override
  String get recallEngineGroup => '檢索引擎與預算';

  @override
  String get recallHybridMode => '混合向量檢索';

  @override
  String get recallHybridOn => 'BM25 + 向量 · RRF';

  @override
  String get recallHybridOff => '僅 BM25 · CJK Bi-gram';

  @override
  String get recallBackendLexical => 'BM25 · CJK Bi-gram';

  @override
  String get recallBackendHybrid => 'BM25 + 端側向量 · RRF';

  @override
  String get recallMinCosine => '最低向量相似度';

  @override
  String get recallVectorWeight => '向量融合權重';

  @override
  String get recallBackend => '檢索後端';

  @override
  String get recallVectorModel => 'BGE-small-zh-v1.5 · Q8_0 · CLS · 512';

  @override
  String get recallVectorRun => '安裝並執行本機基準測試';

  @override
  String get recallVectorRebuild => '重建向量索引';

  @override
  String recallVectorCoverage(int indexed, int eligible) {
    return '已索引 $indexed / $eligible 條';
  }

  @override
  String get recallVectorUnload => '卸載並移除模型';

  @override
  String get recallVectorIdle => '體驗包內建模型 · 按需載入 · 單原生工作執行緒';

  @override
  String get recallTopK => 'Top-K';

  @override
  String get recallTopKHint => '每輪最多召回的條目數';

  @override
  String get recallBudget => '召回預算';

  @override
  String get recallBudgetHint => '每輪總字元數，含收編的世界書';

  @override
  String get recallMinScore => '最低相關分';

  @override
  String get recallMinScoreHint => '過濾低於此分數的匹配';

  @override
  String get recallBoost => '觸發詞倍率';

  @override
  String get recallBoostHint => '提高明確觸發詞命中的權重';

  @override
  String get recallQuery => '最短查詢字數';

  @override
  String get recallQueryHint => '短於此字數略過檢索，0 為關閉門控';

  @override
  String get recallPolicy => '世界書與整理策略';

  @override
  String get recallLore => '綠燈世界書跨輪駐留';

  @override
  String get recallLoreHint => '無互斥組的非 @D 綠燈命中共用預算';

  @override
  String get recallAuto => '壓縮後自動整理';

  @override
  String get recallAutoHint => '摘要儲存後在背景更新記憶';

  @override
  String get recallBatch => '整理批次';

  @override
  String get recallBatchHint => '單批最多處理的訊息數';

  @override
  String get recallRoleCap => '每個角色的卡片上限';

  @override
  String get recallGlobalCap => '全域卡片上限';

  @override
  String get recallCapacityReached => '已達容量上限';

  @override
  String get toolContextEnabled => '已注入上下文，可供呼叫';

  @override
  String get toolContextDisabled => '已關閉，不注入上下文';

  @override
  String get toolContextModuleOff => '所屬能力模組已關閉';

  @override
  String get toolAskBeforeUse => '使用前詢問';

  @override
  String get humanPromptEnabled => '擬人化提示詞';

  @override
  String get humanPromptEnabledSub => '注入擬人聊天風格與語氣引導';

  @override
  String get humanSplitEnabled => '結構化拆條與外部引擎';

  @override
  String get humanSplitEnabledSub => '解析回覆標籤並控制拆條和節奏';

  @override
  String get humanToolsIndependent => '擬人化工具';

  @override
  String get humanToolsIndependentSub => '提醒和轉帳卡能力，可獨立使用';
}
