// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

/// Centralized bilingual (`zh` / `en`) localized copy for all extension modules.
/// Eliminates hardcoded Chinese strings across Connect, Theme Engine, Folder Library,
/// Desktop Auto-Start, and Plugin Safety UI.
class ExtStrings {
  const ExtStrings._({required this.isZh});

  final bool isZh;

  static const ExtStrings zh = ExtStrings._(isZh: true);
  static const ExtStrings en = ExtStrings._(isZh: false);

  static ExtStrings of(String languageCode) =>
      languageCode.toLowerCase().startsWith('zh') ? zh : en;

  String _t(String z, String e) => isZh ? z : e;

  // ───── Common Actions & Shell ─────
  String get showSidebarTooltip =>
      _t('显示侧边栏 / 外观设置', 'Show sidebar / Appearance');
  String get actionPickFile => _t('选择文件', 'Choose file');
  String get actionClear => _t('清除', 'Clear');
  String get actionReset => _t('重置', 'Reset');
  String get actionEnabled => _t('已开启', 'Enabled');
  String get actionDisabled => _t('已关闭', 'Disabled');
  String get actionRefresh => _t('刷新', 'Refresh');
  String get actionCopy => _t('复制', 'Copy');
  String get actionDelete => _t('删除', 'Delete');
  String get actionPair => _t('配对', 'Pair');
  String get actionCancel => _t('取消', 'Cancel');
  String get actionClose => _t('关闭', 'Close');
  String get actionConfirm => _t('确认', 'Confirm');
  String get actionSave => _t('保存', 'Save');
  String get actionNotSet => _t('未设置', 'Not set');

  // ───── Windows Launch at Login ─────
  String get autoStartTitle => _t('开机自启动', 'Launch at Login');
  String get autoStartHint => _t(
    '登录 Windows 后自动启动 Sonara（无需管理员权限）',
    'Automatically start Sonara when signing into Windows',
  );
  String get autoStartMinimizedTitle =>
      _t('启动时静默到托盘', 'Start Minimized to Tray');
  String get autoStartMinimizedHint => _t(
    '开机自启动时不弹出主窗口，仅常驻系统托盘',
    'Keep the window hidden in the system tray when launched at login',
  );
  String get autoStartFailed =>
      _t('无法更新开机自启动设置', 'Failed to update launch at login');

  // ───── Appearance — Tier 1 (Quick & Easy) ─────
  String get appearanceTitle => _t('外观与个性化', 'Appearance & Personalization');
  String get appearanceSubtitle => _t(
    '可直接自定义背景图、字体、主题色、形状与歌词排版。',
    'Customize background image, fonts, accent color, shapes, and lyrics layout directly.',
  );
  String get appearanceQuickHeader => _t('基础外观', 'Quick Appearance');

  String get cardBackgroundTitle => _t('背景与质感', 'Background & Surface');
  String get backgroundImageLabel => _t('主页与界面背景图', 'App Background Image');
  String get backgroundImageHint => _t(
    '支持本地 PNG / JPG / WebP 图片，自动适配窗口与手机屏幕',
    'Supports local PNG / JPG / WebP images across desktop and mobile',
  );
  String get pickBackgroundImage => _t('选择图片', 'Choose Image');
  String get clearBackgroundImage => _t('移除背景图', 'Clear');
  String get backgroundBlurLabel => _t('背景模糊度', 'Background Blur');
  String get backgroundDimLabel => _t('背景压暗遮罩', 'Background Dim');
  String get glassBlurLabel => _t('毛玻璃模糊强度', 'Glass Blur');
  String get glassOpacityLabel => _t('卡片不透明度', 'Surface Opacity');
  String get radiusMdLabel => _t('控件圆角', 'Corner Radius');
  String get coverRadiusLabel => _t('专辑封面圆角', 'Cover Radius');

  String get cardAccentTitle => _t('主题色与明暗', 'Accent Color & Mode');
  String get accentSwatchesLabel => _t('基础主题色', 'Base Swatches');
  String get accentCustomLabel => _t('更多精选色', 'Curated Accents');
  String get accentOverrideHint => _t(
    '点击任意色块即可立即覆盖当前主题色',
    'Select any color to immediately override the active theme accent',
  );
  String get dynamicPaletteLabel => _t('封面动态取色', 'Dynamic Cover Palette');
  String get dynamicPaletteHint => _t(
    '播放时自动提取专辑封面主色调作为界面点缀色',
    'Extract dominant accent color from the playing track cover',
  );
  String get liquidGlassIntensity => _t('液态玻璃强度', 'Liquid Glass Intensity');
  String get reducedBlurLabel => _t('低功耗模糊模式', 'Reduced Blur Mode');
  String get reducedBlurHint => _t(
    '关闭实时高斯模糊以降低 GPU 占用并延长续航',
    'Disable real-time Gaussian blur to lower GPU usage',
  );

  String get cardFontsTitle => _t('字体', 'Fonts');
  String get uiFontLabel => _t('界面主字体', 'UI Primary Font');
  String get uiCjkFontLabel => _t('界面中文字体', 'UI CJK Font');
  String get lyricsFontLabel => _t('歌词主字体', 'Lyrics Primary Font');
  String get lyricsCjkFontLabel => _t('歌词中文字体', 'Lyrics CJK Font');
  String get pickFontFile => _t('导入 .ttf/.otf/.ttc', 'Load .ttf/.otf/.ttc');
  String get resetFont => _t('恢复默认', 'Reset');
  String get fontLoadFailed => _t(
    '字体加载失败，请确认文件为有效的 .ttf / .otf / .ttc',
    'Failed to load font (.ttf/.otf/.ttc)',
  );
  String get lyricsBackgroundLabel =>
      _t('歌词界面专属背景图', 'Lyrics Screen Background');
  String get lyricsBackgroundHint => _t(
    '仅应用于正在播放页与歌词页，不影响主界面',
    'Applies only to Now Playing & Lyrics without affecting the main UI',
  );
  String fontLoadedToast(String name) =>
      _t('已加载字体：$name', 'Loaded font: $name');
  String get fontPresetCustom => _t('自定义字体', 'Custom Font');

  String get cardLyricsTitle => _t('歌词与排版', 'Lyrics & Layout');
  String get lyricsAlignLabel => _t('歌词对齐', 'Lyrics Alignment');
  String get lyricsAlignLeft => _t('左对齐', 'Left');
  String get lyricsAlignCenter => _t('居中', 'Center');
  String get lyricsAlignRight => _t('右对齐', 'Right');
  String get lyricsFontSizeLabel => _t('歌词字号', 'Lyrics Font Size');
  String get lyricsLineHeightLabel => _t('歌词行高', 'Lyrics Line Height');
  String get inactiveLyricsBlurLabel => _t('非当前行模糊', 'Inactive Lyrics Blur');
  String get compactTrackListLabel => _t('紧凑歌单行距', 'Compact Track List');
  String get showSidebarLabel => _t('显示左侧导航栏', 'Show Sidebar');
  String get cardShapeLayoutTitle => _t('形状与布局', 'Shape & Layout');
  String get radiusScaleLabel => _t('全局圆角缩放', 'Radius Scale');
  String get surfaceOpacityLabel => _t('全局表面不透明度', 'Global Surface Opacity');
  String get borderWidthLabel => _t('全局边框宽度', 'Border Width');
  String get mobileNavStyleLabel => _t('手机底栏样式', 'Mobile Nav Style');
  String get mobileNavDocked => _t('贴底', 'Docked');
  String get mobileNavFloating => _t('悬浮胶囊', 'Floating');
  String get nowPlayingLayoutLabel => _t('播放页布局', 'Now Playing Layout');
  String get npLayoutClassic => _t('经典', 'Classic');
  String get npLayoutCentered => _t('居中', 'Centered');
  String get npLayoutVinyl => _t('黑胶', 'Vinyl');
  String get npLayoutImmersive => _t('沉浸', 'Immersive');
  String get scrubberStyleLabel => _t('进度条样式', 'Scrubber Style');
  String get scrubberBar => _t('经典条', 'Bar');
  String get scrubberPill => _t('发光胶囊', 'Pill');
  String get scrubberThin => _t('极细线', 'Thin');
  String get lyricHighlightLabel => _t('当前歌词高亮', 'Lyric Highlight');
  String get lyricHighlightStandard => _t('标准', 'Standard');
  String get lyricHighlightGlow => _t('柔光', 'Glow');
  String get lyricHighlightAccent => _t('主题色', 'Accent');
  String get fontScaleLabel => _t('全局字号缩放', 'Global Font Scale');
  String get motionSpeedLabel => _t('动画速度', 'Motion Speed');
  String get cardTypographyMotionTitle => _t('排版与动效', 'Typography & Motion');
  String get resetAllAppearance => _t('恢复全部默认外观', 'Reset All Defaults');

  // ───── Connect Settings ─────
  String get connectTitle => _t('跨设备 Connect', 'Cross-Device Connect');
  String get connectSubtitle => _t(
    '局域网自动发现与 Spotify Connect 式接力播放。首次配对输入一次 6 位 PIN 码后自动记住设备。',
    'LAN auto-discovery and Spotify Connect-style handoff. Pair once with a 6-digit PIN to remember devices.',
  );
  String get tvSessionHint => _t('电视保留插件，断开后清除同步设置和登录数据。','TV keeps the plugin and clears synced settings and sign-in data on disconnect.');
  String get tvRelayHint => _t('通过来源设备搜索和点播，账号留在本机。','Search and play via this device. Credentials stay here.');
  String get tvDirect => _t('发送到电视','Send to TV');
  String get tvShortcut => _t('接力到电视','Relay to TV');
  String get tvSend => _t('向电视发送插件 ZIP', 'Send plugin ZIP to TV');
  String get tvSent => _t('请在电视上确认安装', 'Confirm installation on the TV');
  String get tvFailed => _t('发送失败，请检查连接、插件权限与版本。','Check the connection, plugin permissions and version.');
  String get tvInstalled => _t('电视已安装插件', 'Plugin installed on TV');
  String get tvRejected => _t('电视未安装插件', 'Plugin not installed on TV');
  String get connectStatusCardTitle => _t('服务与本机信息', 'Service & This Device');
  String get connectEnableLabel =>
      _t('启用 Connect 接力服务', 'Enable Connect Service');
  String get connectEnableHint => _t(
    '允许同局域网已配对设备控制与接力播放',
    'Allow paired devices on the same LAN to control and hand off playback',
  );
  String get connectDeviceNameLabel => _t('本机设备名', 'Device Name');
  String get connectPortLabel => _t('监听端口', 'Listen Port');
  String get connectAutoDiscoverLabel => _t('局域网自动发现', 'LAN Auto-Discovery');
  String get connectStatusRunning => _t('运行中', 'Running');
  String get connectStatusStopped => _t('已停止', 'Stopped');
  String get connectThisAddress => _t('本机地址', 'Local Address');
  String get connectFingerprint => _t('证书指纹', 'Cert Fingerprint');
  String get connectPairedCardTitle => _t('已记住的设备', 'Remembered Devices');
  String get connectNearbyCardTitle => _t('局域网发现的设备', 'Nearby Devices');
  String get connectEmptyPaired => _t('尚未配对任何设备', 'No paired devices yet');
  String get connectEmptyNearby => _t(
    '暂未发现其他在线设备，请确认两端处于同一局域网并已开启 Connect。',
    'No nearby devices found yet. Ensure both devices are on the same LAN with Connect enabled.',
  );
  String get connectManualCardTitle => _t('手动添加设备', 'Manual Pair');
  String get connectManualHint => _t(
    '当路由器隔离 mDNS/UDP 广播时，可输入对方的 IP 地址与端口直接配对。',
    'If your router blocks LAN broadcast, enter the peer IP and port directly.',
  );
  String get connectManualHostPlaceholder =>
      _t('IP 或主机名，例如 192.168.1.20', 'IP or host, e.g. 192.168.1.20');
  String get connectManualPortPlaceholder => _t('端口', 'Port');
  String get connectManualConnectBtn => _t('发起配对', 'Pair Device');
  String get connectPinTitle => _t('Connect 配对确认', 'Connect Pairing Request');
  String connectPinBody(String peerName) => _t(
    '设备「$peerName」请求配对，请在对方设备上输入此 6 位 PIN 码：',
    'Device "$peerName" wants to pair. Enter this 6-digit PIN on the other device:',
  );
  String get connectInputPinPlaceholder =>
      _t('输入 6 位数字 PIN', 'Enter 6-digit PIN');
  String connectConnectingTo(String name) =>
      _t('连接到「$name」', 'Connect to "$name"');
  String get connectSwitchOutput => _t('切换至此设备播放', 'Transfer playback here');
  String get connectStopRemote => _t('切回本机播放', 'Play on this device');
  String connectActiveOn(String name) => _t('正在 $name 播放', 'Playing on $name');
  String get connectForgetDevice => _t('移除设备', 'Forget');
  String get connectCopyLogs => _t('复制诊断日志', 'Copy Diagnostics');
  String get connectLogsCardTitle => _t('诊断与日志', 'Diagnostics & Logs');
  String get connectCopiedToast => _t('已复制到剪贴板', 'Copied to clipboard');
  String get connectSelfLoopbackBtn => _t('本机健康检查', 'Loopback Health Check');
  String get connectModalTitle => _t('Connect 设备', 'Connect Devices');
  String get connectRemoteFallback => _t('远端设备', 'Remote device');
  String get connectThisDeviceShort => _t('本机', 'This device');
  String connectConnectedTo(String name) =>
      _t('已连接至「$name」', 'Connected to "$name"');
  String get connectSwitchBackShort => _t('切回本机', 'Switch back');
  String get connectSwitchOutputTooltip => _t('切换输出设备', 'Switch output device');
  String get connectButtonTooltip =>
      _t('Connect 设备接力与遥控', 'Connect device handoff & remote');
  String get connectSyncingQueue => _t('正在同步远端队列…', 'Syncing remote queue…');
  String get connectPinRefresh => _t('刷新 PIN', 'Refresh PIN');
  String get connectPinReject => _t('拒绝', 'Reject');
  String get connectPinSending =>
      _t('正在向对方屏幕发送配对请求…', 'Sending pairing request…');
  String get connectPinGuide => _t(
    '请在对方屏幕上查看弹出的 6 位 PIN 码并输入（只需配对一次，以后自动记住）：',
    'Enter the 6-digit PIN shown on the other device (pair once, remembered forever):',
  );
  String connectPinTriggerFailed(String err) =>
      _t('无法触发对方弹窗：$err', 'Failed to prompt peer: $err');
  String get connectPinInvalid =>
      _t('PIN 码无效或已过期，请核对后重试', 'Invalid or expired PIN. Check and retry.');
  String get connectPairingProgress => _t('配对中…', 'Pairing…');
  String get connectResendPrompt => _t('重新发送弹窗', 'Resend prompt');
  String get connectBackToList => _t('返回设备列表', 'Back to devices');
  String connectThisDeviceRow(String name) =>
      _t('本机 · $name', 'This device · $name');
  String get connectTapToSwitchBack =>
      _t('点击将播放切回本机', 'Tap to play on this device');
  String get connectCurrentPlayingHere =>
      _t('当前输出 · 正在本机播放', 'Active output · Playing here');
  String get connectCurrentReady => _t('当前输出 · 就绪', 'Active output · Ready');
  String get connectEnableBtn => _t('开启', 'Enable');
  String get connectL3Notice => _t(
    '正在播放 L3 远端本地无损串流：源设备休眠或退出将中断音频流。',
    'Playing L3 local lossless stream: sleeping or closing the source device interrupts playback.',
  );
  String get connectVolumeLabel => _t('音量', 'Volume');
  String get connectPrevLabel => _t('上一首', 'Previous');
  String get connectNextLabel => _t('下一首', 'Next');
  String get connectPlayLabel => _t('播放', 'Play');
  String get connectPauseLabel => _t('暂停', 'Pause');
  String get connectCurrentOutputDevice => _t('当前输出设备', 'Active output device');
  String get connectConnectedTapSwitch =>
      _t('已连接 · 点击切换到此设备播放', 'Connected · Tap to transfer playback');
  String get connectOnlineTapSwitch =>
      _t('局域网在线 · 点击一键切换', 'Online on LAN · Tap to switch');
  String get connectOffline => _t('离线', 'Offline');
  String get connectDisconnect => _t('断开', 'Disconnect');
  String get connectForgetShort => _t('忘记', 'Forget');
  String get connectDiscoveryOffHint => _t(
    '局域网发现未开启，点击上方「开启」后会自动搜索同一 Wi-Fi 下的设备。',
    'LAN discovery is off. Tap "Enable" above to find devices on the same Wi-Fi.',
  );
  String get connectSearchingLan => _t(
    '正在局域网搜索设备… 请确保电脑和手机在同一 Wi-Fi 并已打开本应用。',
    'Searching LAN… Make sure both devices are on the same Wi-Fi with the app open.',
  );
  String get connectFirstPairPinHint => _t(
    '首次连接需在对方查看 6 位 PIN 码',
    'First pairing requires the 6-digit PIN from the peer',
  );
  String get connectMoreSettingsHint => _t(
    '跨网 / Tailscale / 二维码与网络诊断请前往「设置 → Connect」',
    'For remote IP / Tailscale / QR / diagnostics, open Settings → Connect',
  );
  String connectRememberedToast(String name) =>
      _t('已记住设备 $name', 'Remembered device $name');
  String get folderActionPlay => _t('播放', 'Play');
  String get folderActionShuffle => _t('随机', 'Shuffle');
  String get connectQrHint =>
      _t('对准桌面端或电视端 Connect 二维码', 'Align with desktop or TV Connect QR code');
  String get connectTvPairTitle => _t('确认配对电视', 'Pair with TV');
  String connectTvPairBody(String host) => _t(
    '将向局域网内的电视（$host）发送当前设备的 Sonara Connect 配对邀请，随后请在电视屏幕上确认连接。',
    'Send a Sonara Connect pairing invitation to the TV at $host. Confirm the connection on your TV screen afterward.',
  );
  String get connectTvPairConfirm => _t('确认配对', 'Confirm pairing');
  String get connectTvPairSent =>
      _t('已发送配对邀请，请在电视上确认连接', 'Pairing invitation sent. Confirm on your TV.');
  String get connectTvPairFailed => _t(
    '无法连接到电视，请确认两台设备在同一局域网且二维码未过期',
    'Could not reach TV. Check LAN connection and refresh the QR code.',
  );

  // ───── Folder Library ─────
  String get folderLibraryTitle => _t('本地文件夹音乐', 'Local Folder Music');
  String get folderLibraryAdd => _t('添加文件夹', 'Add Folder');
  String get folderLibraryRescan => _t('重新扫描', 'Rescan');
  String get folderLibraryEmpty => _t(
    '尚未添加任何本地音乐文件夹。点击「添加文件夹」开始扫描 FLAC / MP3 / M4A / OGG / WAV。',
    'No local folders added yet. Click "Add Folder" to scan FLAC / MP3 / M4A / OGG / WAV.',
  );
  String folderLibraryTrackCount(int n) => _t('共 $n 首曲目', '$n tracks');
  String get folderLibraryPlayAll => _t('播放全部', 'Play All');
  String get folderLibrarySearchHint =>
      _t('筛选本地曲目...', 'Filter local tracks...');
  String get folderLibraryNoMatch => _t('没有匹配的曲目', 'No matching tracks');

  // ───── Plugin Safety & Extended Permissions ─────
  String get pluginSafeModeTitle => _t('插件安全模式', 'Plugin Safe Mode');
  String get pluginSafeModeHint => _t(
    '一键停用所有第三方插件与自定义插槽（不会删除插件或配置），用于排查异常或保障安全。',
    'Temporarily disable all third-party plugins and custom slots without deleting data.',
  );
  String get pluginSafeModeActiveBadge => _t('安全模式已开启', 'Safe Mode ON');
  String get pluginRiskLow => _t('低风险', 'Low Risk');
  String get pluginRiskMedium => _t('中风险', 'Medium Risk');
  String get pluginRiskHigh => _t('高风险', 'High Risk');
  String get pluginRiskBannerWildcard => _t(
    '高风险警告：该插件申请了通配符 (*) 网络权限，可访问任意外部域名，请仅在信任来源时安装。',
    'High risk: this plugin requests wildcard (*) network access to any domain. Only install from trusted authors.',
  );
  String get pluginRiskBannerProcess => _t(
    '高风险警告：该插件申请了本地进程执行权限，请务必保持谨慎并可在安装后随时关闭。',
    'High risk: this plugin requests local process execution. Keep it disabled unless required and trusted.',
  );
  String get pluginPermRuntimeTitle => _t('运行时权限开关', 'Runtime Permissions');
  String get pluginPermNetworkToggle => _t('允许网络请求', 'Allow Network');
  String get pluginPermPlayerControl => _t('播放控制', 'Playback Control');
  String get pluginPermPlayerControlDetail => _t(
    '允许插件触发播放、暂停、切歌、跳转进度与音量调整',
    'Allow plugin to trigger play, pause, skip, seek, and volume changes',
  );
  String get pluginPermPlayerQueue => _t('读取播放队列', 'Read Playback Queue');
  String get pluginPermPlayerQueueDetail => _t(
    '允许插件读取当前播放列表中的歌曲摘要信息',
    'Allow plugin to inspect summary metadata of the current queue',
  );
  String get pluginPermUiSlots => _t('声明式界面插槽', 'Declarative UI Slots');
  String get pluginPermUiSlotsDetail => _t(
    '允许插件在首页卡片、播放页信息条或右键菜单中注入安全 JSON 项',
    'Allow plugin to register safe JSON cards, banner text, or menu actions',
  );
  String get pluginPermThemeRead => _t('读取主题令牌', 'Read Theme Tokens');
  String get pluginPermThemeReadDetail => _t(
    '允许插件读取当前深浅模式、主色调与基础字号设置',
    'Allow plugin to read current theme mode, accent color, and base sizing',
  );
  String get pluginPermThemeOverride => _t('主题样式微调', 'Theme Token Overrides');
  String get pluginPermThemeOverrideDetail => _t(
    '允许插件提交受边界限制的主题色/圆角/毛玻璃微调参数',
    'Allow plugin to submit clamped accent, radius, or blur overrides',
  );
  String get pluginHomeCardsTitle => _t('插件扩展卡片', 'Plugin Widgets');

  // ───── Pro Audio, PEQ & Signal Path (v1.3.0) ─────
  String get proAudioSectionTitle => _t('专业音频与输出', 'Pro Audio & Output');
  String get audioOutputDeviceLabel => _t('输出设备', 'Output Device');
  String get audioSystemDefaultDevice => _t('系统默认设备', 'System Default');
  String get audioRefreshDevices => _t('刷新设备', 'Refresh Devices');
  String get audioExclusiveModeLabel =>
      _t('独占模式 (WASAPI / CoreAudio)', 'Exclusive Mode (WASAPI / CoreAudio)');
  String get audioExclusiveModeHint => _t(
    '绕过系统混音器以降低重采样与延迟；默认保留 EQ 与音量保护',
    'Bypass the OS mixer to avoid resampling; keeps EQ & volume protection by default',
  );
  String get audioExclusiveFallbackNotice => _t(
    '独占模式开启失败，已自动回退到共享模式',
    'Exclusive mode failed to engage; safely fell back to shared mode',
  );
  String get audioBitPerfectLabel =>
      _t('纯直通 Bit-Perfect 模式', 'Bit-Perfect Mode');
  String get audioBitPerfectHint => _t(
    '开启后绕过 EQ、PEQ 与 ReplayGain，仅在独占模式下实现真正比特直通',
    'Bypasses EQ, PEQ, and ReplayGain; achieves true bit-perfect output with exclusive mode',
  );
  String get audioVolumeCeilingLabel =>
      _t('最大音量保护上限', 'Volume Protection Ceiling');
  String get audioDeviceProfileHint => _t(
    '已按当前输出设备独立记忆 EQ、独占模式、直通与音量上限',
    'EQ, exclusive mode, bit-perfect, and volume ceiling are saved per output device',
  );
  String get peqModeLabel => _t('均衡器模式', 'Equalizer Mode');
  String get peqModeGraphic => _t('十段图形 EQ', '10-Band Graphic');
  String get peqModeParametric => _t('参数 EQ (PEQ)', 'Parametric EQ');
  String get peqEnabledLabel => _t('启用参数均衡器', 'Enable Parametric EQ');
  String get peqAddBand => _t('添加频段', 'Add Band');
  String get peqImportAutoEq => _t('导入 AutoEQ', 'Import AutoEQ');
  String get peqAutoEqTitle =>
      _t('导入 AutoEQ / EqualizerAPO 配置', 'Import AutoEQ / EqualizerAPO');
  String get peqAutoEqHint => _t(
    '粘贴标准 ParametricEQ.txt 文本（支持 Preamp 与 Filter PK/LSC/HSC/LP/HP）',
    'Paste ParametricEQ.txt text (supports Preamp and PK/LSC/HSC/LP/HP filters)',
  );
  String peqAutoEqImported(int count) =>
      _t('已导入 $count 个参数频段', 'Imported $count parametric bands');
  String get peqAutoPreampLabel => _t('自动前置衰减防削波', 'Auto Preamp & Clip Guard');
  String get peqClipProtectionLabel => _t('削波保护', 'Clip Protection');
  String get peqFilterTypePeaking => _t('峰值 PK', 'Peaking');
  String get peqFilterTypeLowShelf => _t('低架 LS', 'Low Shelf');
  String get peqFilterTypeHighShelf => _t('高架 HS', 'High Shelf');
  String get peqFilterTypeLowPass => _t('低通 LP', 'Low Pass');
  String get peqFilterTypeHighPass => _t('高通 HP', 'High Pass');
  String get peqPreampLabel => _t('前置增益', 'Preamp');
  String get peqFreqLabel => _t('频率 Hz', 'Freq Hz');
  String get peqGainLabel => _t('增益 dB', 'Gain dB');
  String get peqQLabel => _t('Q 值', 'Q');
  String get peqBandLimitReached => _t('最多支持 32 个频段', 'Maximum 32 bands');
  String get signalPathTitle => _t('信号链 (Signal Path)', 'Signal Path');
  String get signalPathStageSource => _t('音源', 'Source');
  String get signalPathStageDecode => _t('解码', 'Decode');
  String get signalPathStageDsp => _t('音效处理', 'DSP');
  String get signalPathStageResample => _t('重采样', 'Resample');
  String get signalPathStageOutput => _t('输出', 'Output');
  String get signalPathBitPerfectBadge => _t('比特直通', 'Bit-Perfect');
  String get signalPathLosslessBadge => _t('无损', 'Lossless');
  String get signalPathEnhancedBadge => _t('DSP 增强', 'Enhanced');
  String get signalPathStandardBadge => _t('标准输出', 'Standard');
  String get signalPathActiveDevice => _t('当前设备', 'Device');
  String get signalPathVolume => _t('输出音量', 'Volume');

  // ───── Desktop Lyrics, Mini-Player & Command Palette (v1.3.0) ─────
  String get desktopLyricsTitle => _t('桌面悬浮歌词', 'Desktop Lyrics');
  String get desktopLyricsShow => _t('显示悬浮歌词', 'Show Desktop Lyrics');
  String get desktopLyricsHideOnPause => _t('暂停时隐藏', 'Hide when paused');
  String get desktopLyricsHide => _t('隐藏悬浮歌词', 'Hide Desktop Lyrics');
  String get desktopLyricsLock => _t('锁定点击穿透', 'Lock Click-Through');
  String get desktopLyricsUnlock => _t('解锁拖动', 'Unlock Dragging');
  String get desktopLyricsLockedBadge => _t('已锁定', 'Locked');
  String get desktopLyricsFontSizeLabel => _t('悬浮歌词字号', 'Lyrics Font Size');
  String get desktopLyricsTranslationLabel => _t('显示双语译文', 'Show Translation');
  String get desktopLyricsSupportedPlatforms => _t(
    '独立透明置顶悬浮歌词目前支持 Windows 和 macOS',
    'Standalone floating lyrics are available on Windows and macOS',
  );
  String get miniPlayerTitle => _t('迷你播控窗', 'Mini-Player');
  String get miniPlayerEnter => _t('切换到迷你窗', 'Switch to Mini-Player');
  String get miniPlayerExit => _t('恢复主窗口', 'Restore Full Window');
  String get miniPlayerPin => _t('窗口置顶', 'Always on Top');
  String get commandPaletteTitle => _t('命令面板', 'Command Palette');
  String get commandPalettePlaceholder => _t(
    '搜索播放控制、输出设备、EQ、悬浮歌词、页面…',
    'Search playback, audio devices, EQ, lyrics, pages…',
  );
  String get commandPaletteEmpty => _t('没有匹配的命令', 'No matching commands');
  String get commandPaletteCatPlayback => _t('播放控制', 'Playback');
  String get commandPaletteCatAudio => _t('专业音频', 'Pro Audio');
  String get commandPaletteCatWindow => _t('窗口与歌词', 'Window & Lyrics');
  String get commandPaletteCatNav => _t('页面导航', 'Navigation');
  String get commandTogglePlay => _t('播放 / 暂停', 'Play / Pause');
  String get commandNextTrack => _t('下一首', 'Next Track');
  String get commandPrevTrack => _t('上一首', 'Previous Track');
  String get commandToggleShuffle => _t('切换随机播放', 'Toggle Shuffle');
  String get commandCycleRepeat => _t('切换循环模式', 'Cycle Repeat Mode');
  String get commandToggleLike => _t('喜欢 / 取消喜欢', 'Toggle Like');
  String get commandToggleEq => _t('开关均衡器', 'Toggle Equalizer');
  String get commandToggleExclusive => _t('开关独占模式', 'Toggle Exclusive Mode');
  String get commandToggleBitPerfect => _t('开关纯直通模式', 'Toggle Bit-Perfect');
  String get commandOpenSignalPath => _t('查看信号链', 'Open Signal Path');
  String get commandSwitchDevicePrefix => _t('切换输出设备：', 'Switch Output: ');
  String get commandNavNowPlaying => _t('打开正在播放', 'Open Now Playing');
  String get commandNavHome => _t('前往首页', 'Go to Home');
  String get commandNavLibrary => _t('前往音乐库', 'Go to Library');
  String get commandNavSettings => _t('打开设置', 'Open Settings');
  String get commandNavAppearance => _t('外观与主题', 'Appearance & Themes');
  String get commandNavConnect => _t('Connect 设备接力', 'Connect Devices');
  String get commandNavPlugins => _t('插件管理', 'Plugins');
  String get explicitBadgeTooltip => _t('含敏感内容 (Explicit)', 'Explicit Content');

  // Command palette localized search keywords (keeps extension UI free of hardcoded CJK).
  String get kwPlayPause => _t('play pause toggle 播放 暂停', 'play pause toggle');
  String get kwNext => _t('next skip 下一首', 'next skip');
  String get kwPrev => _t('prev previous back 上一首', 'prev previous back');
  String get kwShuffle => _t('shuffle random 随机', 'shuffle random');
  String get kwRepeat => _t('repeat loop 循环', 'repeat loop');
  String get kwLike => _t('like heart fav 喜欢 收藏', 'like heart fav');
  String get kwEq => _t('eq equalizer 均衡器', 'eq equalizer');
  String get kwExclusive =>
      _t('exclusive wasapi coreaudio 独占', 'exclusive wasapi coreaudio');
  String get kwBitPerfect =>
      _t('bit perfect bitperfect 直通', 'bit perfect bitperfect');
  String get kwSignalPath => _t(
    'signal path lossless sample rate 信号链 采样率',
    'signal path lossless sample rate',
  );
  String get kwOutputDevice => _t(
    'output device audio dac speaker 输出 设备',
    'output device audio dac speaker',
  );
  String get kwDesktopLyrics =>
      _t('lyrics overlay desktop 歌词 悬浮', 'lyrics overlay desktop');
  String get kwDesktopLyricsLock =>
      _t('lyrics lock click through 锁定 穿透', 'lyrics lock click through');
  String get kwMiniPlayer =>
      _t('mini compact window 迷你 小窗', 'mini compact window');
  String get kwNavNowPlaying =>
      _t('now playing lyrics 正在播放', 'now playing lyrics');
  String get kwNavHome => _t('home discover 首页', 'home discover');
  String get kwNavLibrary =>
      _t('library playlist album 音乐库 歌单', 'library playlist album');
  String get kwNavSettings =>
      _t('settings preferences 设置', 'settings preferences');
  String get kwNavAppearance =>
      _t('theme appearance font 外观 主题 字体', 'theme appearance font');
  String get kwNavConnect =>
      _t('connect handoff device 设备 接力', 'connect handoff device');
  String get kwNavPlugins => _t('plugin extension 插件', 'plugin extension');

  // Lyrics management (v1.4.0)
  String get lyricsManagement => _t('歌词管理', 'Lyrics Management');
  String get lyricsOffset => _t('歌词时间偏移', 'Lyrics Timing Offset');
  String get lyricsOffsetReset => _t('重置偏移', 'Reset Offset');
  String lyricsOffsetValue(int ms) {
    if (ms == 0) return '0.0s';
    final sec = (ms / 1000).toStringAsFixed(1);
    return ms > 0 ? '+${sec}s' : '${sec}s';
  }

  String lyricsOffsetMinus(String label) => _t('提前 $label', 'Earlier $label');
  String lyricsOffsetPlus(String label) => _t('延后 $label', 'Later $label');
  String get lyricsDisplayMode => _t('译文显示', 'Translation Display');
  String get lyricsModeOriginal => _t('仅原文', 'Original Only');
  String get lyricsModeBoth => _t('双语显示', 'Bilingual');
  String get lyricsModeTrans => _t('仅译文', 'Translation Only');
  String get lyricsSource => _t('歌词来源', 'Lyrics Source');
  String get lyricsSourceAuto => _t('自动（跟随音源）', 'Auto (Track Source)');
  String get lyricsReload => _t('重新加载歌词', 'Reload Lyrics');
  String get lyricsReloaded => _t('正在重新加载歌词…', 'Reloading lyrics…');
  String get lyricsCopy => _t('复制完整歌词', 'Copy Lyrics');
  String get lyricsCopied => _t('歌词已复制', 'Lyrics copied');
  String get lyricsEmptyCopy => _t('当前没有可复制的歌词', 'No lyrics to copy');
  String get lyricsAppearance => _t('歌词调节面板…', 'Lyrics Controls…');
  String get lyricsAppearanceTitle => _t('歌词管理与外观', 'Lyrics & Appearance');
  String get lyricsFontSize => _t('歌词字号', 'Font Size');
  String get lyricsAlignment => _t('对齐方式', 'Alignment');
  String get lyricsBlur => _t('非当前行模糊', 'Inactive Line Blur');
  String get lyricsResetAppearance => _t('恢复默认外观', 'Reset Style');
  String get desktopLyricsToggle => _t('桌面悬浮歌词', 'Desktop Lyrics Overlay');
  String get addCurrentToPlaylist => _t('加入歌单', 'Add to Playlist');
  String get signalPathLabel => _t('信号链', 'Signal Path');

  // Playlist & queue management (v1.4.0)
  String get newPlaylist => _t('新建歌单', 'New Playlist');
  String get newPlaylistTitle => _t('新建歌单', 'New Playlist');
  String get newPlaylistPlaceholder => _t('歌单名称', 'Playlist name');
  String get batchSelect => _t('多选', 'Select');
  String batchSelectedCount(int n) => _t('已选 $n 首', '$n selected');
  String get batchSelectAll => _t('全选', 'All');
  String get batchClearSelection => _t('取消', 'Clear');
  String get batchPlayNext => _t('下一首播放', 'Play Next');
  String get batchAddToQueue => _t('加入队列', 'Add to Queue');
  String get batchAddToPlaylist => _t('加入歌单', 'Add to Playlist');
  String get batchRemoveFromPlaylist => _t('移除', 'Remove');
  String get batchDone => _t('完成', 'Done');
  String batchAddedToQueue(int n) =>
      _t('已将 $n 首歌曲加入队列', 'Added $n tracks to queue');
  String batchAddedToPlaylist(int n, String name) =>
      _t('已添加 $n 首歌曲到「$name」', 'Added $n tracks to "$name"');
  String batchRemovedFromPlaylist(int n) =>
      _t('已从歌单移除 $n 首歌曲', 'Removed $n tracks from playlist');
  String get batchNoEditablePlaylist =>
      _t('当前音源没有可添加的自建歌单', 'No editable playlists on this source');
  String get saveQueueAsPlaylist => _t('存为歌单', 'Save as Playlist');
  String get saveQueueAsPlaylistTitle =>
      _t('将当前队列存为歌单', 'Save Queue as Playlist');
  String queueSavedAsPlaylist(String name) =>
      _t('已存为歌单「$name」', 'Saved queue as "$name"');
  String queueSavedPartial(String name, int saved, int skipped) => _t(
    '已存为歌单「$name」（已保存 $saved 首，跳过 $skipped 首其他音源曲目）',
    'Saved "$name" ($saved saved, $skipped from other sources skipped)',
  );
  String get queueLocateCurrent => _t('定位当前', 'Locate Current');
  String get queueClear => _t('清空队列', 'Clear Queue');
  String get queueCleared => _t('队列已清空', 'Queue cleared');
  String get queueEmptyCannotSave => _t('队列为空，无法保存', 'Queue is empty');
  String get removeFromQueue => _t('从队列移除', 'Remove from queue');
  String get localPlaylistNoEditableSource =>
      _t('当前音源不支持创建歌单', 'This source does not support playlists');
  String get playlistCreatedLocal => _t('本地歌单', 'Local Playlist');
  String get playlistUpdatedToast => _t('歌单已更新', 'Playlist updated');
  String get playlistReorderHint => _t('拖拽手柄可调整顺序', 'Drag handle to reorder');

  // Updater diagnostics (v1.4.0)
  String get updateCheckRateLimited =>
      _t('请求受限（GitHub API 限流），请稍后重试', 'Rate limited by GitHub API');
  String updateCheckFailedDetail(String reason) =>
      _t('检查更新失败：$reason', 'Update check failed: $reason');

  // Desktop lyrics card, styles, karaoke & EQ upgrade (v1.5.0)
  String get desktopLyricsStyle => _t('悬浮样式', 'Overlay Style');
  String get desktopLyricsStyleClassic => _t('经典歌词', 'Classic Lyrics');
  String get desktopLyricsStyleCard => _t('封面卡片', 'Cover Card');
  String get desktopLyricsTextAlign => _t('文字对齐', 'Text Alignment');
  String get desktopLyricsAlignLeft => _t('靠左', 'Left');
  String get desktopLyricsAlignCenter => _t('居中', 'Center');
  String get desktopLyricsAlignRight => _t('靠右', 'Right');
  String get desktopLyricsAllSystemFonts => _t('全部系统字体', 'All System Fonts');
  String get trackBannerSection =>
      _t('切歌提示（电台风格）', 'Track Change Banner (Radio HUD)');
  String get trackBannerEnable => _t('启用切歌提示', 'Enable Track Banner');
  String get trackBannerHint => _t(
    '切歌时在桌面显示封面和歌曲信息',
    'Show artwork and track details when the song changes',
  );
  String get trackBannerLockPosition => _t('锁定位置', 'Lock position');
  String get trackBannerPositionHint => _t(
    '解锁后拖动预览窗口，松手自动保存位置',
    'Unlock and drag the preview. Release to save its position.',
  );
  String get trackBannerResetPosition => _t('重置位置', 'Reset position');
  String get trackBannerAnimation => _t('切换动画', 'Animation');
  String get trackBannerPop => _t('弹出', 'Pop in');
  String get trackBannerFade => _t('淡入淡出', 'Fade in and out');
  String get trackBannerDirection => _t('弹出方向', 'Slide in from');
  String get trackBannerFromTop => _t('从上方', 'Top');
  String get trackBannerFromBottom => _t('从下方', 'Bottom');
  String get trackBannerFromLeft => _t('从左侧', 'Left');
  String get trackBannerFromRight => _t('从右侧', 'Right');
  String get trackBannerDuration => _t('显示时长', 'Display Duration');
  String get trackBannerPreview => _t('预览', 'Preview');
  String get trackBannerAlwaysShow => _t('一直显示', 'Always Show');
  String get trackBannerShowTitle => _t('显示歌名', 'Show Track Title');
  String get trackBannerShowArtist => _t('显示歌曲作者', 'Show Artist');
  String get trackBannerAppearance => _t('提示窗外观', 'Banner Appearance');
  String get trackBannerPanelRadius => _t('文字底板圆角', 'Panel Radius');
  String get trackBannerPanelOpacity => _t('文字底板不透明度', 'Panel Opacity');
  String get trackBannerShadowOpacity => _t('文字阴影强度', 'Text Shadow Strength');
  String get desktopLyricsOpacity => _t('背景透明度', 'Background Opacity');
  String get lyricsSimulateKaraoke => _t('普通歌词平滑扫过', 'Smooth LRC Sweep');
  String get lyricsSimulateKaraokeHint =>
      _t('无逐字时间戳时按行时长模拟逐字染色', 'Simulate word sweep on line-timed LRC');
  String eqPreampAuto(double db) => _t(
    '防削波前级：${db.toStringAsFixed(1)} dB',
    'Auto Preamp: ${db.toStringAsFixed(1)} dB',
  );
  String get eqPreampManual => _t('手动前级微调', 'Preamp Trim');
  String get eqSavePreset => _t('保存预设', 'Save Preset');
  String get eqSavePresetTitle => _t('保存为自定义预设', 'Save Custom Preset');
  String get eqPresetNamePlaceholder => _t('预设名称', 'Preset name');
  String get eqDeletePreset => _t('删除预设', 'Delete');
  String eqPresetSaved(String name) =>
      _t('已保存预设「$name」', 'Saved preset "$name"');
  String eqPresetDeleted(String name) =>
      _t('已删除预设「$name」', 'Deleted preset "$name"');
  String get eqQuickTitle => _t('10 段均衡器', '10-Band Equalizer');
  String get eqMenuLabel => _t('均衡器', 'Equalizer');
  String get eqCustomPresetsHeader => _t('我的预设', 'Saved Presets');

  // Reorganized settings tabs & fine-grained desktop lyrics (v1.6.0)
  String get settingsTabAppearance => _t('外观与主题', 'Appearance');
  String get settingsTabAudio => _t('播放与音频', 'Audio & Playback');
  String get settingsTabLyrics => _t('歌词与悬浮窗', 'Lyrics & Overlay');
  String get settingsSystemSection => _t('系统与窗口', 'System & Window');
  String get settingsColorScheme => _t('深浅外观', 'Appearance Mode');
  String get settingsInAppLyrics => _t('页内歌词', 'In-App Lyrics');
  String get connectTooltip =>
      _t('Connect 设备接力与遥控', 'Connect & Remote Control');
  String get desktopLyricsShowCover => _t('显示歌曲封面', 'Show Cover Art');
  String get desktopLyricsShowProgress => _t('显示底部进度条', 'Show Progress Bar');
  String get desktopLyricsBoldFont => _t('粗体文字', 'Bold Text');
  String get desktopLyricsTextStroke => _t('文字描边（增强对比）', 'Text Outline');
  String get desktopLyricsGlow => _t('逐字柔光效果', 'Karaoke Glow');
  String get desktopLyricsWidth => _t('悬浮窗宽度', 'Window Width');
  String get desktopLyricsWidthCompact => _t('紧凑', 'Compact');
  String get desktopLyricsWidthStandard => _t('标准', 'Standard');
  String get desktopLyricsWidthWide => _t('加宽', 'Wide');
  String get desktopLyricsColorMode => _t('配色模式', 'Color Mode');
  String get desktopLyricsFollowTheme => _t('跟随主题', 'Follow Theme');
  String get desktopLyricsCustomColors => _t('自定义配色', 'Custom Colors');
  String get desktopLyricsActiveColor => _t('已唱歌词色', 'Active Lyric Color');
  String get desktopLyricsInactiveColor => _t('未唱歌词色', 'Inactive Lyric Color');
  String get desktopLyricsBgColor => _t('背景底色', 'Background Color');
  String get desktopLyricsResetTheme => _t('重置为跟随主题', 'Reset to Theme');
  String get desktopLyricsTransparentHint =>
      _t('设为 0% 时完全透明并自动隐藏底框与阴影', '0% = fully transparent background');
  String get lyricsKaraokeAutoHint => _t(
    '有真逐字时间戳时精确逐字推进；普通 LRC 自动按字词权重模拟扫字（支持多行折行）',
    'Uses native word timings when available; simulates weighted sweep on line-timed LRC',
  );
  String get desktopLyricsOpenSettings =>
      _t('更多悬浮窗设置…', 'More Overlay Settings…');
  String get desktopLyricsElementsSection => _t('卡片元素', 'Card Elements');
  String get desktopLyricsTypographySection =>
      _t('字体与描边', 'Typography & Outline');

  // Customizable soft glow & wave-float karaoke effects
  String get lyricsKaraokeGlow => _t('逐字柔光效果', 'Word Soft Glow');
  String get lyricsKaraokeGlowHint => _t(
    '唱到每个字时柔和发光，长音更饱满并缓慢消散（页内与桌面悬浮窗共用）',
    'Soft halo on active words with richer held notes (shared with desktop overlay)',
  );
  String get lyricsKaraokeGlowRadius => _t('柔光范围', 'Glow Spread');
  String get lyricsKaraokeGlowIntensity => _t('柔光强度', 'Glow Intensity');
  String get lyricsKaraokeFloat => _t('逐字缓慢浮起', 'Word Float-Up');
  String get lyricsKaraokeFloatHint => _t(
    '唱到当前字时轻柔上浮并保持波浪感，切行后复位',
    'Gently floats each sung word upward until the next line',
  );
  String get lyricsKaraokePreviewLabel => _t('实时效果预览', 'Live Preview');
  String get lyricsKaraokePreviewSample =>
      _t('光影随旋律缓缓浮起', 'Soft glow floats with the beat');

  // Android desktop lyrics overlay (per-orientation X/Y/Z + font size)
  String get desktopLyricsShortTitle => _t('桌面歌词', 'Desktop Lyrics');
  String get desktopLyricsEmpty => _t('暂无歌词', 'No lyrics');
  String get desktopLyricsAnimation => _t('切换动画', 'Transition Animation');
  String get desktopLyricsAnimationHint =>
      _t('歌词切行时平滑淡入过渡', 'Smooth fade and slide when lyric lines change');
  String get desktopLyricsFontColor => _t('桌面歌词字体颜色', 'Lyrics Font Color');
  String get desktopLyricsAlign => _t('歌词对齐方式', 'Lyrics Alignment');
  String get desktopLyricsLockHint => _t(
    '锁定后点击穿透到底层应用，解锁后可直接拖动歌词调整位置',
    'Pass touches through when locked; unlock to drag directly on screen',
  );
  String get desktopLyricsPermissionNeeded => _t(
    '需要悬浮窗权限才能在其他应用上方显示桌面歌词',
    'Overlay permission is required to show lyrics above other apps',
  );
  String get desktopLyricsPermissionGrant =>
      _t('授权悬浮窗权限', 'Grant Overlay Permission');
  String get desktopLyricsPermissionGranted =>
      _t('已获得悬浮窗权限', 'Overlay permission granted');
  String get desktopLyricsPermissionDeniedToast =>
      _t('未获得悬浮窗权限，无法开启桌面歌词', 'Overlay permission was not granted');
  String get desktopLyricsLayoutTitle =>
      _t('大小与位置（横竖屏独立）', 'Size & Position (Per Orientation)');
  String get desktopLyricsLayoutHint => _t(
    '横屏与竖屏分别保存 X / Y / Z 轴，横屏默认水平居中',
    'Portrait and landscape store X / Y / Z independently; landscape centers horizontally by default',
  );
  String get desktopLyricsPortrait => _t('竖屏', 'Portrait');
  String get desktopLyricsLandscape => _t('横屏', 'Landscape');
  String get desktopLyricsAxisX => _t('X 轴（水平位置）', 'X Axis (Horizontal)');
  String get desktopLyricsAxisY => _t('Y 轴（垂直位置）', 'Y Axis (Vertical)');
  String get desktopLyricsAxisZ => _t('Z 轴（悬浮窗宽度）', 'Z Axis (Overlay Width)');
  String get desktopLyricsCentered => _t('居中', 'Center');
  String get desktopLyricsCenterX => _t('水平居中', 'Center X');
  String get desktopLyricsResetAxis => _t('恢复默认', 'Reset');
  String get desktopLyricsPreviewLabel => _t('悬浮歌词预览', 'Overlay Preview');

  // ───── Experimental & Room Acoustics ─────
  String get settingsTabExperimental => _t('实验性', 'Experimental');
  String get experimentalSectionTitle => _t('实验性功能', 'Experimental Features');
  String get experimentalMasterLabel =>
      _t('启用实验性功能', 'Enable Experimental Features');
  String get experimentalMasterHint => _t(
    '抢先体验仍在演进的新能力，随时可以关闭并恢复默认音频与界面行为',
    'Try upcoming capabilities early; disable anytime to restore standard behavior',
  );
  String get experimentalTvDeferredLabel =>
      _t('Android TV 客厅大屏端', 'Android TV 10-Foot UI');
  String get experimentalTvDeferredHint => _t(
    '规划已就绪，当前阶段暂缓实现，将优先完善房间声学体验',
    'Planned and deferred for a later release while Room Acoustics is prioritized',
  );
  String get experimentalBadgeDeferred => _t('延后规划', 'Deferred');
  String get experimentalBadgePreview => _t('实验预览', 'Preview');
  String get experimentalEnablePrompt => _t(
    '开启上方的「启用实验性功能」后即可配置并使用房间声学校准与动态等响度。',
    'Turn on "Enable Experimental Features" above to configure Room Acoustics and Adaptive Loudness.',
  );

  String get roomSectionTitle => _t('房间声学（Room Acoustics）', 'Room Acoustics');
  String get roomEnableLabel => _t('启用房间声学', 'Enable Room Acoustics');
  String get roomEnableHint => _t(
    '针对外放音箱进行房间频响修正与自适应听感优化，独立于 10 段均衡器运行',
    'Room frequency correction & adaptive loudness for speakers, independent from 10-band EQ',
  );
  String get roomProfilesLabel => _t('房间档案', 'Room Profiles');
  String get roomAddButton => _t('新建房间', 'Add Room');
  String get roomRenameButton => _t('重命名', 'Rename');
  String get roomDeleteButton => _t('删除房间', 'Delete');
  String get roomDefaultNewName => _t('自定义房间', 'Custom Room');
  String get roomNameFieldHint => _t('例如：客厅电视、书房桌面', 'e.g. Living Room, Desk');
  String get roomAutoSwitchLabel =>
      _t('按输出设备自动切档', 'Auto-Switch by Output Device');
  String get roomAutoSwitchHint => _t(
    '切换到已绑定的音箱/输出设备时自动加载对应房间档案',
    'Automatically activate the room profile bound to the selected output device',
  );
  String get roomAutoBypassHeadphonesLabel =>
      _t('检测到耳机自动旁路', 'Auto-Bypass on Headphones');
  String get roomAutoBypassHeadphonesHint => _t(
    '切换至有线或蓝牙耳机时自动暂停房间声学补偿，切回外放时恢复',
    'Pause room compensation when headphones or earbuds are active',
  );
  String get roomBoundDevicesLabel => _t('绑定输出设备', 'Bound Output Devices');
  String get roomBoundDevicesHint => _t(
    '选择该房间使用的音频输出设备（可多选），切到该设备时自动应用',
    'Select output devices belonging to this room for automatic switching',
  );

  String get roomStatusActive => _t('生效中', 'Active');
  String get roomStatusDisabled => _t('未启用', 'Disabled');
  String get roomStatusBypassBitPerfect =>
      _t('已旁路（Bit-Perfect 独占优先）', 'Bypassed (Bit-Perfect Priority)');
  String get roomStatusBypassHeadphones =>
      _t('已旁路（检测到耳机输出）', 'Bypassed (Headphones Detected)');
  String get roomStatusBypassAb =>
      _t('A/B 对比：当前为原声', 'A/B Compare: Original Bypass');

  String get roomAbOriginal => _t('当前：原声', 'A/B: Original');
  String get roomAbCalibrated => _t('当前：已校准', 'A/B: Calibrated');
  String get roomAbHint => _t('一键切换原声与校准后听感', 'Toggle Original vs Calibrated');

  String get roomTuningSectionTitle =>
      _t('听感与动态等响度', 'Sound Shaping & Adaptive Loudness');
  String get roomStrengthLabel => _t('校准强度', 'Calibration Strength');
  String get roomAdaptiveLoudnessLabel =>
      _t('动态等响度（Adaptive Loudness）', 'Adaptive Loudness');
  String get roomAdaptiveLoudnessHint => _t(
    '参考 ISO 226 随播放音量自动补偿低频与空气感，小音量更饱满、大音量零干预',
    'ISO 226 volume-linked bass & air compensation: richer at low volume, flat above 75%',
  );
  String get roomToneLabel => _t('房间听感风格', 'Listening Style');
  String get roomToneNatural => _t('自然均衡', 'Natural');
  String get roomToneVocal => _t('人声清透', 'Vocal');
  String get roomToneCinema => _t('影院氛围', 'Cinema');
  String get roomToneNight => _t('深夜模式', 'Night');

  String get roomPlacementLabel => _t('音箱摆位预设', 'Speaker Placement');
  String get roomPlacementHint => _t(
    '未采音时作为免录音兜底修正；采音后用于滚降边界参考',
    'Zero-mic fallback shaping when uncalibrated, and rolloff reference after calibration',
  );
  String get roomPlacementFree => _t('独立摆放', 'Free-Standing');
  String get roomPlacementWall => _t('靠墙放置', 'Near Wall');
  String get roomPlacementCorner => _t('墙角放置', 'Corner');
  String get roomPlacementTv => _t('电视内置', 'TV Built-In');
  String get roomPlacementUnknown => _t('标准默认', 'Default');

  String get roomWallBassLabel => _t('低频减轰头 ↔ 暖厚', 'Bass Trim ↔ Warmth');
  String get roomVocalClarityLabel => _t('人声柔和 ↔ 清透', 'Soft ↔ Vocal Clarity');

  String get roomCurveSectionTitle =>
      _t('声学频响与诊断', 'Response Curve & Diagnostics');
  String get roomCurveLegendMeasured => _t('校准前实测', 'Measured');
  String get roomCurveLegendEffective => _t('当前生效修正', 'Active Correction');
  String get roomCurveLegendLoudness => _t('含动态等响度', 'Incl. Loudness');
  String get roomNoMeasurementHint => _t(
    '尚未录制房间响应，当前使用摆位预设 + 动态等响度曲线。可点击下方按钮进行 6.5 秒无损采音校准。',
    'Not measured yet — using placement preset & adaptive loudness. Run a 6.5s lossless sweep to calibrate.',
  );
  String get roomStartCalibration => _t('无损采音校准', 'Calibrate Room');
  String get roomRecalibrate => _t('重新采音校准', 'Recalibrate');
  String get roomClearCalibration => _t('清除实测数据', 'Clear Calibration');
  String get roomAdvancedToggleShow => _t('展开 PEQ 与发烧友详情', 'Show PEQ Details');
  String get roomAdvancedToggleHide => _t('收起 PEQ 详情', 'Hide PEQ Details');
  String get roomCopyAutoEq => _t('复制 AutoEQ 文本', 'Copy AutoEQ');
  String get roomAutoEqCopied => _t('已复制 AutoEQ 校准参数', 'Copied AutoEQ preset');

  String get roomBadgeLosslessRaw => _t('无损原音直录', 'Lossless Raw PCM');
  String get roomBadgeConservative => _t('保守保护模式', 'Conservative Mode');
  String get roomBadgePresetOnly => _t('免录音摆位预设', 'Placement Preset');
  String get roomMetricSnr => _t('信噪比', 'SNR');
  String get roomMetricRolloff => _t('低频下限', 'Rolloff');
  String get roomMetricPoints => _t('测点数', 'Points');
  String get roomMetricHeadroom => _t('防削波裕量', 'Headroom');

  // Calibration Wizard
  String get roomWizardTitle => _t('房间无损声学校准', 'Lossless Room Calibration');
  String get roomWizardStep1 => _t('1. 确认房间与摆位', '1. Room & Placement');
  String get roomWizardStep2 => _t('2. 无损原音采音', '2. Lossless Capture');
  String get roomWizardStep3 => _t('3. 校准结果与试听', '3. Result & A/B');
  String get roomWizardMethodLocal => _t('本机麦克风直录', 'Local Microphone');
  String get roomWizardMethodConnect =>
      _t('Connect 手机无线麦', 'Phone Mic via Connect');
  String get roomWizardMethodPreset =>
      _t('跳过录音（摆位预设）', 'Skip Mic (Placement Preset)');
  String get roomWizardPointsSingle =>
      _t('单点主听位（6.5 秒）', '1-Point Sweet Spot (6.5s)');
  String get roomWizardPointsMulti => _t('3 点能量平均（更稳）', '3-Point RMS Average');
  String get roomWizardStartSweep => _t('开始播放测试扫频', 'Start Calibration Sweep');
  String get roomWizardRunning => _t(
    '正在采集底噪并播放 20Hz–20kHz 扫频，请保持安静…',
    'Capturing noise floor & sweeping 20Hz–20kHz. Please keep quiet…',
  );
  String get roomWizardApply => _t('保存并应用校准', 'Save & Apply');
  String get roomWizardApplyPreset => _t('应用摆位预设', 'Apply Preset');
  String get roomWizardNoConnectPeer => _t(
    '请先在「Connect」页面连接一台已配对的手机设备',
    'Connect a paired phone in the Connect tab first',
  );
  String get roomWizardMicReady => _t('麦克风原音通道就绪', 'Raw Mic Channel Ready');
  String get roomWizardMicUnsupported => _t(
    '当前平台暂不支持本地原音采集，可使用 Connect 手机无线麦或摆位预设',
    'Local raw capture unavailable on this platform — use Connect phone mic or placement preset',
  );
  String get roomWizardErrClipped => _t(
    '录音峰值超过 -0.5 dBFS（削波），请将外放音量调小 1–2 格后重试',
    'Capture clipped (>= -0.5 dBFS). Lower speaker volume slightly and retry.',
  );
  String get roomWizardErrLowSnr => _t(
    '环境底噪偏高或距离过远（SNR < 25 dB），请保持安静或适当提高音量后重试',
    'Signal-to-noise ratio too low (< 25 dB). Reduce noise or raise volume and retry.',
  );
  String get roomWizardErrAgc => _t(
    '检测到系统自动增益（AGC）漂移，已自动切换为保守保护区间（80Hz–8kHz, ±4dB）',
    'OS AGC drift detected — switched to conservative bounds (80Hz–8kHz, ±4dB).',
  );
  String get roomWizardErrPermission =>
      _t('未获得麦克风录音权限，无法开始本地采音', 'Microphone permission was denied.');

  // HomePod-style automatic music sensing & quick controls
  String get roomHomePodAutoSenseLabel =>
      _t('边听边自动房间感知（HomePod 模式）', 'Auto Room Sensing (HomePod Mode)');
  String get roomHomePodAutoSenseHint => _t(
    '播放音乐时静默聆听房间反射并自动平滑锁档，无需播放扫频测试音；锁档后立即释放麦克风',
    'Quietly senses room reflections from your playing music and smoothly locks in without test sweeps; releases mic immediately',
  );
  String get roomHomePodSenseNow => _t('随音乐感知房间', 'Sense While Playing');
  String get roomHomePodMovedSpeaker =>
      _t('我移动了音箱 · 重新感知', 'Speaker Moved · Re-Sense');
  String get roomHomePodSensingActive => _t(
    '正在聆听当前播放的音乐并分析房间声学反射…',
    'Listening to playing music & analyzing room reflections…',
  );
  String get roomHomePodLockedBadge => _t('随音乐自动锁档', 'Auto-Sensed Lock');
  String get roomHomePodCoherenceLabel => _t('音乐相干度', 'Coherence');
  String get roomHomePodReduceBassLabel => _t('减少低音（不扰邻）', 'Reduce Bass');
  String get roomHomePodReduceBassHint => _t(
    '类似 HomePod 减少低音，收敛 85 Hz 以下穿墙低频，同时保留清晰中低频弹性',
    'Tames wall-shaking sub-bass below 85 Hz while preserving tight mid-bass punch',
  );
  String get roomHomePodEnhanceDialogueLabel =>
      _t('增强人声（清晰对白）', 'Enhance Dialogue');
  String get roomHomePodEnhanceDialogueHint => _t(
    '突出人声与歌词清晰度并消除箱体浑浊感，适合播客、人声流行与小音量聆听',
    'Clarifies vocals and lyrics while clearing boxy mid-bass mud',
  );
  String get roomHomePodSpatialLabel => _t('空间感拓展（声场宽度）', 'Spatial Ambience');
  String get roomHomePodSpatialHint => _t(
    '温和拓宽近场外放声场营造环绕氛围（耳机与 Bit-Perfect 时自动旁路）',
    'Gently widens near-field speaker soundstage (auto-bypassed on headphones & Bit-Perfect)',
  );
  String get roomHomePodExcursionHint => _t(
    '低音量自动补偿饱满低频，高音量（>84%）自动启动防破音冲程保护',
    'Richer bass at low volume + automatic high-volume (>84%) excursion protection',
  );
  String get roomHomePodErrNoMusic => _t(
    '请先播放一首音乐（并保持外放有声音），再开始随音乐自动感知房间',
    'Start playing music through your speakers first to sense the room.',
  );
  String get roomHomePodErrLowCoherence => _t(
    '环境噪声偏大或外放音量过低（音乐相干度不足），请适当提高音量后重试',
    'Music coherence too low (noisy room or very low volume). Raise volume slightly and retry.',
  );
  String get roomHomePodLockedToast =>
      _t('房间声学已平滑锁定（HomePod 模式）', 'Room acoustics smoothly locked in');
}
