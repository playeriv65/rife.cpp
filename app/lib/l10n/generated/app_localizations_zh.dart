// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class L10nZh extends L10n {
  L10nZh([String locale = 'zh']) : super(locale);

  @override
  String get tools => '工具';

  @override
  String get back => '返回';

  @override
  String get interpolate => '补帧';

  @override
  String get interpolateAbout => '将视频补到 60 帧或其他帧率';

  @override
  String get slowMotion => '慢动作';

  @override
  String get slowMotionAbout => '将视频放慢 2、4、8 倍，并生成中间画面';

  @override
  String get compare => '对比';

  @override
  String get compareAbout => '并排显示原视频和结果，逐帧对比';

  @override
  String get dropVideos => '把视频拖到这里';

  @override
  String get dropVideo => '把视频拖到这里';

  @override
  String get original => '原视频';

  @override
  String get result => '结果';

  @override
  String get chooseFiles => '选择文件';

  @override
  String get chooseFile => '选择文件';

  @override
  String get frameRate => '帧率';

  @override
  String fps(String fps) {
    return '$fps 帧/秒';
  }

  @override
  String screenFps(int fps) {
    return '屏幕 $fps 帧/秒';
  }

  @override
  String times(String factor) {
    return '$factor 倍';
  }

  @override
  String get unchanged => '不变';

  @override
  String get model => '模型';

  @override
  String unfinishedModel(String name) {
    return '$name（未完成）';
  }

  @override
  String get quality => '画质';

  @override
  String get smoothPreset => '流畅';

  @override
  String get balanced => '平衡';

  @override
  String get level => '级别';

  @override
  String levelLines(String lines, String blocks) {
    return '$lines 行$blocks';
  }

  @override
  String levelAll(String blocks) {
    return '全部行$blocks';
  }

  @override
  String get fourBlocks => '四模块';

  @override
  String get fiveBlocks => '五模块';

  @override
  String get gpu => 'GPU';

  @override
  String get slowdown => '放慢';

  @override
  String get sound => '声音';

  @override
  String get soundSlow => '同步放慢';

  @override
  String get soundKeep => '原速';

  @override
  String get soundNone => '去掉';

  @override
  String get format => '格式';

  @override
  String get formatSource => '与原视频相同';

  @override
  String get formatEditing => '用于剪辑（ProRes）';

  @override
  String notKept(String what) {
    return '不保留：$what';
  }

  @override
  String get alpha => '透明';

  @override
  String colourSampling(String sampling) {
    return '$sampling 色彩采样';
  }

  @override
  String depth(String bits) {
    return '$bits 位色深';
  }

  @override
  String get hdrMetadata => 'HDR 元数据';

  @override
  String get dolbyVision => '杜比视界';

  @override
  String get comma => '、';

  @override
  String megabytes(String size) {
    return '$size MB';
  }

  @override
  String get waiting => '等待中';

  @override
  String remaining(String time) {
    return '剩余 $time';
  }

  @override
  String get openFolder => '打开文件夹';

  @override
  String get save => '保存';

  @override
  String get whatIsCopied => '新文件保留声音，不保留字幕和章节。';

  @override
  String get replace => '替换';

  @override
  String get cancel => '取消';

  @override
  String get remove => '移除';

  @override
  String get previousFrame => '上一帧';

  @override
  String get nextFrame => '下一帧';

  @override
  String get play => '播放';

  @override
  String get pause => '暂停';

  @override
  String get divider => '分界线';

  @override
  String get sideBySide => '并排';

  @override
  String get close => '关闭';

  @override
  String get errorProgramMissing => '程序文件夹中缺少 rife 程序。';

  @override
  String get errorFfmpegMissing => '程序文件夹中缺少 ffmpeg。';

  @override
  String get errorModelMissing => '模型文件缺失或无法读取。';

  @override
  String get errorNoDevice => '未找到支持 Vulkan 的 GPU，请更新 GPU 驱动。';

  @override
  String get errorNoEncoder => '这台电脑不支持该编码格式。';

  @override
  String get errorInputMissing => '文件不存在。';

  @override
  String get errorInputUnreadable => '文件不是视频，或已损坏。';

  @override
  String get errorDolbyVisionOnly => '该杜比视界视频不含兼容 HDR10、HLG 或 SDR 的基础层（例如 Profile 5），转换后颜色会出错，因此未进行转换。';

  @override
  String get errorRateReached => '视频已达到该帧率，无需补帧。';

  @override
  String get errorOutputExists => '结果文件已存在。';

  @override
  String get errorOutputUnwritable => '无法写入该文件夹。';

  @override
  String get errorDiskFull => '磁盘已满。';

  @override
  String get errorDeviceFailed => '显存不足，或 GPU 驱动停止响应。';

  @override
  String get errorWrongPicture => '这块 GPU 的计算结果有误，请更新 GPU 驱动。';

  @override
  String get smooth => '补帧';

  @override
  String get openFile => '打开文件';

  @override
  String get openLink => '打开链接';

  @override
  String get linkHint => '视频的链接';

  @override
  String get details => '详情';

  @override
  String rateChange(String source, String shown) {
    return '$source → $shown 帧/秒';
  }

  @override
  String get perNewFrame => '每个新画面';

  @override
  String milliseconds(String ms) {
    return '$ms 毫秒';
  }

  @override
  String get motion => '帧率';

  @override
  String get lastMinute => '最近一分钟，低于虚线表示按时完成';

  @override
  String get opening => '正在打开…';

  @override
  String get noPicture => '只有声音，没有画面';

  @override
  String enough(String fps) {
    return '影片原本就有 $fps 帧/秒，无需补帧';
  }

  @override
  String get notReady => '补帧准备时间过长，先播放原片';

  @override
  String get preparing => '补帧准备中';

  @override
  String get byHand => '手动';

  @override
  String byHandLevel(String level) {
    return '手动：$level';
  }

  @override
  String get pageVideos => '网页视频';

  @override
  String get pageVideosAbout => '点击工具栏上的插件图标，打开补帧开关';

  @override
  String get sites => '自动开启补帧的网站';

  @override
  String get desktop => '桌面版';

  @override
  String get allLevels => '所有级别';

  @override
  String get recommended => '推荐';

  @override
  String loweredTo(String level) {
    return '为保证流畅，当前使用 $level';
  }

  @override
  String get lessForGpu => 'GPU 负载过高，已切换到更省资源的方式';

  @override
  String sameLevel(String presets) {
    return '与$presets相同';
  }

  @override
  String get handTooSlow => 'GPU 速度不足以使用该级别，部分新画面会缺失。建议改用预设。';

  @override
  String get allTooSlow => 'GPU 速度不足，使用最快的级别仍会缺失部分新画面。';

  @override
  String get videosTooMuch => 'GPU 正在同时为两个视频补帧，速度不足。';

  @override
  String get levelTooMuch => '该级别超出 GPU 的速度，部分新画面缺失。';

  @override
  String get framesLate => '部分画面未能按时显示。';

  @override
  String get useSmooth => '切换到流畅';

  @override
  String measuredOn(String gpu) {
    return '$gpu 生成一个新画面的用时';
  }

  @override
  String get processorLabel => '计算设备';

  @override
  String get processorPath => '由处理器计算，速度低于 GPU，耗电更多。';

  @override
  String processorHeavy(int percent) {
    return '补帧占用处理器 $percent% 的时间，使用更快的级别可以省电。';
  }

  @override
  String get processorLevelTooMuch => '该级别超出处理器的速度，部分新画面缺失。';

  @override
  String get processorVideosTooMuch => '处理器正在同时为两个视频补帧，速度不足。';

  @override
  String get processorHandTooSlow => '处理器速度不足以使用该级别，部分新画面会缺失。建议改用预设。';

  @override
  String get processorAllTooSlow => '处理器速度不足，使用最快的级别仍会缺失部分新画面。';

  @override
  String processorSlower(int percent) {
    return '处理器比上次测速时慢约 $percent%，已重新选择级别';
  }

  @override
  String processorFaster(int percent) {
    return '处理器比上次测速时快约 $percent%，已重新选择级别';
  }

  @override
  String get processorSlowerReasons => '常见原因：设备使用电池供电、处于省电模式，或其他程序正在占用处理器。';

  @override
  String get processorFailed => '计算中断，可能是内存不足。';

  @override
  String get processorMissing => '没有可用的 GPU，处理器也不支持 AVX2。请更新 GPU 驱动。';

  @override
  String heavy(int percent) {
    return '补帧占用 GPU $percent% 的时间，使用更快的级别可以省电。';
  }

  @override
  String get tooSlow => '速度不足';

  @override
  String get missedFrames => '缺失的新画面';

  @override
  String get lateBecause => '原因：网页 / GPU';

  @override
  String get behindFilm => '相对原片延迟';

  @override
  String get ownThread => '独立线程';

  @override
  String get pageThread => '网页线程';

  @override
  String measuredBusy(String gpu) {
    return '$gpu 生成一个新画面的用时。测速时设备负载较高，结果可能偏慢。';
  }

  @override
  String get notSmooth => '补帧出错，正在播放原片';

  @override
  String get smoothOn => '补帧：开';

  @override
  String get smoothOff => '补帧：关';

  @override
  String get playerEnded => '播放器意外退出。';

  @override
  String resume(String time) {
    return '从 $time 继续';
  }

  @override
  String get errorPlayerMissing => '程序文件夹中缺少播放器 mpv。';

  @override
  String get errorNoWindow => '当前桌面环境不支持在窗口中嵌入播放器，需要 X11 或 XWayland。';

  @override
  String get errorUnplayable => '无法播放该文件或链接。';

  @override
  String get errorUnplayableLink => '无法播放该链接。播放视频网站的页面需要安装 yt-dlp。';

  @override
  String get errorUnplayablePage => '无法播放该链接。请使用视频文件的直接链接，不支持视频网站的页面。';

  @override
  String errorUntrusted(String site) {
    return '$site 的证书无效，该网站可能是仿冒的，已停止打开链接。';
  }

  @override
  String get filmAsItIs => '原片';

  @override
  String get halves => '左右对比';

  @override
  String get rightHalf => '右半边';

  @override
  String get halvesStay => '仅首次播放需要计算。';

  @override
  String get halvesWait => '这台设备无法实时计算，完成后将从头播放。';

  @override
  String get tryAgain => '重试';

  @override
  String get playDemo => '播放演示';

  @override
  String get about => '关于';

  @override
  String get madeWith => '使用 rife.cpp 补帧，使用 mpv 播放。';

  @override
  String get aboutDemo => '演示片段选自 Tears of Steel，已缩小，无声音。';

  @override
  String get memc => 'MEMC（按公开论文实现）';

  @override
  String get models => '模型';

  @override
  String get modelsOffline => '无法连接 GitHub，以下为程序自带的列表。';

  @override
  String get builtIn => '自带';

  @override
  String get installed => '已下载';

  @override
  String get notDownloaded => '未下载';

  @override
  String updateOf(String date) {
    return '有 $date 的更新';
  }

  @override
  String needsVersion(String version) {
    return '需要 RIFE Kit $version';
  }

  @override
  String get use => '使用';

  @override
  String get inUse => '使用中';

  @override
  String get download => '下载';

  @override
  String get update => '更新';

  @override
  String get errorNoConnection => '下载失败，请检查网络和代理设置。';

  @override
  String get errorDownloadDamaged => '下载的文件已损坏并删除，请重试。';

  @override
  String get errorProgramTooOld => '该模型需要更新版本的 RIFE Kit。';

  @override
  String get errorCurlMissing => '下载需要 curl 程序。';

  @override
  String get thisDevice => '本机';

  @override
  String get player => '播放器';

  @override
  String get settings => '设置';

  @override
  String get settingsMenu => '设置…';

  @override
  String get fileMenu => '文件';

  @override
  String get openMenu => '打开…';

  @override
  String get viewMenu => '显示';

  @override
  String get windowMenu => '窗口';

  @override
  String get language => '语言';

  @override
  String get openWith => '启动时显示';

  @override
  String get runsHere => '可以运行 RIFE';

  @override
  String cannotRun(String reason) {
    return '无法运行 RIFE：$reason';
  }

  @override
  String get measuring => '正在测速';

  @override
  String get measure => '测速';

  @override
  String compiling(int done, int needed) {
    return '编译 $done / $needed';
  }

  @override
  String get measuringNow => '测速中';

  @override
  String get prepared => '就绪';

  @override
  String get notMeasured => '尚未测速';

  @override
  String get stop => '停止';

  @override
  String measuredAt(String time) {
    return '$time 测';
  }

  @override
  String memoryNow(String rate) {
    return '内存 $rate GB/s';
  }

  @override
  String slowerPresets(int percent) {
    return 'GPU 比上次测速时慢约 $percent%，已重新选择级别';
  }

  @override
  String fasterPresets(int percent) {
    return 'GPU 比上次测速时快约 $percent%，已重新选择级别';
  }

  @override
  String get slowerReasons => '常见原因：设备使用电池供电、处于省电模式，或其他程序正在使用 GPU。';

  @override
  String get measureAgain => '重新测速';

  @override
  String get busyWhenMeasured => '测速时设备负载较高，结果可能偏慢。';

  @override
  String get copyForIssue => '复制为文本';

  @override
  String get copied => '已复制';

  @override
  String get p99Ms => 'P99 毫秒';

  @override
  String get p99About => '24 帧补到 60 帧时每个新画面的用时：两张原画面之间有两个新画面，各按两者总用时的一半计。第一个占去大部分时间，第二个沿用它的计算。99% 的情况不超过该值';

  @override
  String tableAbout(String fps) {
    return '蓝色标签：补到 $fps 帧时各预设使用的级别；P99：24 帧补到 60 帧时，99% 的新画面用时不超过该值';
  }

  @override
  String get levelEmpty => '未测速，预设不使用该级别';

  @override
  String rateAbout(String fps) {
    return '能否将 24 帧/秒的影片补到 $fps 帧/秒';
  }

  @override
  String levelTimes(String ms, int count) {
    return '平均 $ms 毫秒，每秒 $count 个新画面';
  }

  @override
  String get levelFollows => '未单独测速，由其他级别推算';

  @override
  String get levelUnknown => '未测速';

  @override
  String get allPresets => '所有预设';

  @override
  String levelsKeepUp(String fps) {
    return '所有级别均可达到 $fps 帧/秒';
  }

  @override
  String levelsTooSlow(String fps) {
    return '所有级别均无法达到 $fps 帧/秒';
  }

  @override
  String get yes => '速度足够';

  @override
  String get no => '速度不足';

  @override
  String get unknown => '未知';

  @override
  String get basicRates => '实测速率';

  @override
  String get memoryRead => '显存读取';

  @override
  String get memoryWrite => '显存写入';

  @override
  String get memoryCopy => '显存复制';

  @override
  String arithmetic(String type) {
    return '普通运算 $type';
  }

  @override
  String matrixArithmetic(String type) {
    return '矩阵单元 $type';
  }

  @override
  String get imageSamples => '图像采样';

  @override
  String get kind => '类型';

  @override
  String get memory => '显存';

  @override
  String get shared => '，与内存共用';

  @override
  String get driver => '驱动';

  @override
  String get discrete => '独立 GPU';

  @override
  String get integrated => '集成 GPU';

  @override
  String get virtualGpu => '虚拟 GPU';

  @override
  String get cpuKind => '处理器，没有 GPU';

  @override
  String get whatIsUsed => '引擎使用的功能';

  @override
  String pathMatrix(String shape) {
    return '使用矩阵单元（$shape）计算，速度最快。';
  }

  @override
  String get pathNpu => 'GPU 和 NPU 一起计算，速度最快。';

  @override
  String get pathWithoutNpu => '仅使用 GPU 计算，未使用 NPU。';

  @override
  String get pathPlainUnused => '使用普通运算，用时为矩阵单元的 1.2 到 1.5 倍。引擎尚不支持这种矩阵单元。';

  @override
  String get pathPlain => '使用普通运算，用时为矩阵单元的 1.2 到 1.5 倍。';

  @override
  String get pathFp32 => '使用 32 位普通运算：这块 GPU 没有矩阵单元，也不支持 16 位运算。';

  @override
  String get featureFp16 => '16 位运算';

  @override
  String get featureFp16Storage => '内存中的 16 位数值';

  @override
  String get featureMatrix => '矩阵单元';

  @override
  String get featureMatrixInt8 => '8 位矩阵单元';

  @override
  String get featureCubic => '三次插值采样';

  @override
  String get featureOnChip => '片上内存';

  @override
  String get featureSubgroups => 'SIMD 宽度';

  @override
  String get featureTimestamps => 'GPU 计时器';

  @override
  String get featureDsp => 'NPU';

  @override
  String get featureVectors => '256 位向量';

  @override
  String get featureCores => '核心';

  @override
  String get useYes => '已使用';

  @override
  String get useOnRequest => '可选';

  @override
  String get useNo => '未使用';

  @override
  String get useMissing => '缺少';

  @override
  String get useAbsent => '不支持';

  @override
  String get off => '关';

  @override
  String get on => '开';

  @override
  String get onOff => '开关';

  @override
  String get reset => '还原';

  @override
  String less(String name) {
    return '$name −';
  }

  @override
  String more(String name) {
    return '$name +';
  }

  @override
  String get position => '播放位置';

  @override
  String get newFrames => '新画面';

  @override
  String perSecond(String count) {
    return '每秒 $count 个';
  }

  @override
  String get framesPerSecond => '帧/秒';

  @override
  String ofMilliseconds(String ms, String allowed) {
    return '$ms / $allowed 毫秒';
  }

  @override
  String get droppedFrames => '累计丢帧';

  @override
  String get video => '视频';

  @override
  String get decoder => '解码';

  @override
  String get cpuKindShort => '处理器';

  @override
  String get subtitles => '字幕';

  @override
  String get playback => '播放';

  @override
  String get chapters => '章节';

  @override
  String chapter(int number) {
    return '第 $number 章';
  }

  @override
  String get picture => '画面';

  @override
  String get videos => '视频列表';

  @override
  String get keys => '快捷键';

  @override
  String get moreControls => '更多';

  @override
  String get performance => '性能';

  @override
  String track(int number) {
    return '第 $number 条';
  }

  @override
  String get noSound => '视频无声音';

  @override
  String get addSound => '添加音频文件';

  @override
  String get addSubtitles => '添加字幕文件';

  @override
  String get volume => '音量';

  @override
  String get mute => '静音';

  @override
  String get muted => '静音';

  @override
  String get soundOn => '取消静音';

  @override
  String get boost => '音量可超过 100%';

  @override
  String get soundDelay => '声音延迟';

  @override
  String get subtitleDelay => '字幕延迟';

  @override
  String secondsText(String seconds) {
    return '$seconds 秒';
  }

  @override
  String get size => '大小';

  @override
  String get height => '高度';

  @override
  String get speed => '速度';

  @override
  String get oneFrame => '逐帧';

  @override
  String get repeat => '循环';

  @override
  String get repeatVideo => '循环播放';

  @override
  String get repeatSection => '循环片段：起点、终点、关闭';

  @override
  String get sectionFrom => '设为循环起点';

  @override
  String get sectionTo => '设为循环终点';

  @override
  String get sectionOff => '取消片段循环';

  @override
  String get aspect => '宽高比';

  @override
  String get cropBars => '裁掉黑边，画面比例';

  @override
  String get fillWindow => '铺满窗口';

  @override
  String get rotation => '旋转';

  @override
  String get screenshot => '截图';

  @override
  String get screenshotFilm => '截图，不含字幕';

  @override
  String get withSubtitles => '包含字幕';

  @override
  String get filmOnly => '不含字幕';

  @override
  String savedAs(String name) {
    return '已保存到“图片”：$name';
  }

  @override
  String get notSaved => '截图保存失败';

  @override
  String get inFolder => '当前文件夹';

  @override
  String get recentlyOpened => '最近打开';

  @override
  String get previousVideo => '上一个视频';

  @override
  String get nextVideo => '下一个视频';

  @override
  String get previousNextVideo => '上一个、下一个视频';

  @override
  String get playPause => '播放、暂停';

  @override
  String jumpBy(int seconds) {
    return '跳转 $seconds 秒';
  }

  @override
  String get speedTwofold => '速度减半、加倍';

  @override
  String get speedNormal => '恢复原速';

  @override
  String get nextTrack => '下一条';

  @override
  String get fullScreen => '全屏';

  @override
  String get leaveFullScreen => '退出全屏';

  @override
  String get smallWindow => '小窗置顶';

  @override
  String get smallAtHome => '回到桌面时用小窗继续播放';

  @override
  String get normalWindow => '恢复窗口';

  @override
  String get openCopied => '打开复制的链接';

  @override
  String get closeVideo => '关闭视频';

  @override
  String get leave => '关闭面板、退出全屏';

  @override
  String get bottom => '底部';

  @override
  String get top => '顶部';

  @override
  String get copyPicture => '复制画面';

  @override
  String get pictureCopied => '画面已复制';

  @override
  String get notCopied => '画面复制失败';

  @override
  String get windowOnTop => '窗口置顶';

  @override
  String get showInFolder => '在文件夹中显示';

  @override
  String get fileDetails => '文件信息';

  @override
  String get adjust => '调整…';

  @override
  String get fileName => '文件名';

  @override
  String get folder => '文件夹';

  @override
  String get length => '时长';

  @override
  String get container => '封装格式';

  @override
  String get bitrate => '码率';

  @override
  String channels(int count) {
    return '$count 声道';
  }

  @override
  String get opened => '本次打开';

  @override
  String get browser => '浏览器';

  @override
  String get staysHere => '视频在本机播放，不会上传';

  @override
  String get madeWithBrowser => '使用 rife.cpp 在浏览器中补帧，视频不会上传。';

  @override
  String get errorUnknownFormat => '浏览器不支持该格式。MP4（H.264）和 WebM 通常可以播放，HEVC 取决于浏览器和 GPU。桌面版 RIFE Kit 支持几乎所有格式。';

  @override
  String get errorCodecUnknown => '浏览器无法解码该视频，请使用桌面版。';

  @override
  String get errorSoundUnknown => '浏览器无法处理该视频的声音，请使用桌面版。';

  @override
  String get errorNoWebGpu => '浏览器无法使用 WebGPU，因此无法补帧。请使用新版浏览器，并更新 GPU 驱动。';

  @override
  String get errorNotReadable => '该网站禁止其他网页读取视频，无法补帧，正在播放原片';

  @override
  String get pathBrowser => '使用普通运算。浏览器无法使用 GPU 的矩阵单元，桌面版速度更快。';

  @override
  String get featureSmallImages => '写入 16 位图像';

  @override
  String get featureGroupMemory => '工作组内存';

  @override
  String get featureSharedIn => '工作组共享数据的位置';

  @override
  String gigabytes(String size) {
    return '$size GB';
  }

  @override
  String get tuning => 'GPU 调优';

  @override
  String get tuningAbout => '为网络的每一层选择这块 GPU 上最快的算法。画面不变，补帧速度最多提高几个百分点。需要一到几分钟，请先关闭游戏和视频，笔记本请接通电源。';

  @override
  String get tuningHint => '调优后，速度最多可提高几个百分点';

  @override
  String get tune => '开始调优';

  @override
  String get tuneAgain => '重新调优';

  @override
  String get tuneReset => '恢复默认';

  @override
  String tuningGain(String size, String level, String before, String after) {
    return '$size $level：每个新画面 $before → $after ms';
  }

  @override
  String get tuningNothing => '已完成，默认方式已是最快。';

  @override
  String get tuningOld => '驱动或 RIFE Kit 已更新，之前的调优结果不再使用。';

  @override
  String get errorDeviceBusy => '其他程序正在使用 GPU，未做任何改动。请关闭这些程序后重试。';

  @override
  String get speedQuestion => '是否发送本次测速结果，帮助我们改进速度？';

  @override
  String get dontSend => '不发送';

  @override
  String get sendAlways => '以后自动发送';

  @override
  String get speedContent => '查看发送内容';

  @override
  String get speedIsSent => '仅发送以下内容，不含日志、文件名和网址。';

  @override
  String get sendSpeeds => '自动发送测速结果';

  @override
  String get sendReport => '发送报告';

  @override
  String get whatHappened => '问题描述（选填）';

  @override
  String get whatIsSent => '将发送以下内容，点击可查看全文。不含文件名、路径、用户名，也不含视频的地址和标题。';

  @override
  String get sitesAreSent => '网页视频的记录包含网站名，例如 www.example.com。';

  @override
  String get reportLog => '日志';

  @override
  String get reportTest => '上次测速';

  @override
  String get reportVersions => '版本';

  @override
  String get whereItGoes => '报告将发送到 RIFE Kit 开发者的服务器，180 天后自动删除。';

  @override
  String get send => '发送';

  @override
  String get sending => '正在发送…';

  @override
  String get reportBusy => '当前收到的报告过多，请一小时后重试。';

  @override
  String get reportRefused => '服务器未接受该报告。';

  @override
  String get reportNoConnection => '发送失败，无法连接服务器。请检查网络后重试。';

  @override
  String get reportSent => '已发送';

  @override
  String get copy => '复制';

  @override
  String get openIssue => '在 GitHub 上提交问题';

  @override
  String get crashed => 'RIFE Kit 上次未正常关闭。';

  @override
  String get setUpPlayers => '接入播放器';

  @override
  String get setUpPlayersAbout => '为已有的播放器添加补帧，例如 mpv-lazy、PotPlayer';

  @override
  String get noPlayers => '未找到播放器。';

  @override
  String get chooseFolder => '选择文件夹';

  @override
  String get chooseFolderAbout => '列表中没有所需的播放器时使用';

  @override
  String get noPlayerThere => '该文件夹中没有 RIFE Kit 支持的播放器。';

  @override
  String get setUp => '接入';

  @override
  String setUpPlayer(String name) {
    return '接入 $name';
  }

  @override
  String get renew => '更新';

  @override
  String get change => '更改';

  @override
  String get check => '检查';

  @override
  String get restore => '还原';

  @override
  String restorePlayer(String name) {
    return '还原 $name';
  }

  @override
  String get apply => '应用';

  @override
  String get playerReady => '已找到，可以接入';

  @override
  String get playerSetUp => '已接入';

  @override
  String get playerUpdate => '已接入，RIFE Kit 中有更新的版本';

  @override
  String get playerUnfinished => '上次接入中断，请先还原。';

  @override
  String get playerWorking => '正在播放一段测试画面，首次可能需要几分钟';

  @override
  String playerWorks(int count) {
    return '接入成功：测试画面中生成了 $count 个新画面';
  }

  @override
  String playerKey(String key) {
    return '播放时按 $key 开关补帧';
  }

  @override
  String playerStatusKey(String key) {
    return '按 $key 查看状态';
  }

  @override
  String otherScript(String name) {
    return '$name 会随视频自动启动。同一时间只能有一个补帧脚本。';
  }

  @override
  String otherReplaced(String name) {
    return 'RIFE 补帧时将停用 $name，其文件会保留。';
  }

  @override
  String otherStays(String name) {
    return '$name 仍会自动启动，按键后切换为 RIFE。';
  }

  @override
  String get needsVapourSynth => '此版本不含 VapourSynth。mpv-lazy 请下载名称中不带 noVS 的包。';

  @override
  String get needsPluginFolder => '缺少 vs-plugins 文件夹，不支持此版本。';

  @override
  String get needsSettings => '播放器所在位置缺少 portable_config 文件夹。';

  @override
  String get needsRegistry => '该播放器的设置保存在 INI 文件中，暂不支持。请在其参数选项中取消“保存设置到 INI 文件”，然后返回此页。';

  @override
  String get needsScripts => '该播放器的设置中关闭了脚本（load-scripts=no）。';

  @override
  String get setUpByNewer => '该播放器由更新版本的 RIFE Kit 接入。';

  @override
  String get noSafeWay => '暂不支持此播放器。';

  @override
  String get speedOrQuality => '流畅或画质';

  @override
  String get whenItRuns => '何时补帧';

  @override
  String get startAlways => '打开视频时';

  @override
  String get startWithKey => '按键后';

  @override
  String get startInMenu => '在播放器菜单中开启后';

  @override
  String get playerMenu => '播放器菜单中的“使用 VapourSynth”可开关补帧';

  @override
  String filesAdded(int count) {
    return '新增 $count 个文件';
  }

  @override
  String filesChanged(int count) {
    return '修改 $count 个文件';
  }

  @override
  String filesRemoved(int count) {
    return '删除 $count 个文件';
  }

  @override
  String filesRestored(int count) {
    return '恢复 $count 个文件';
  }

  @override
  String get settingsChanged => '修改播放器设置';

  @override
  String get canBeRestored => '可还原';

  @override
  String changesInAll(String changes) {
    return '将$changes';
  }

  @override
  String get fileSettings => '设置';

  @override
  String get nothingChanges => '没有改动';

  @override
  String get fileAdded => '新增';

  @override
  String get fileReplaced => '替换';

  @override
  String get fileEdited => '修改';

  @override
  String get fileRemoved => '删除';

  @override
  String get fileRestored => '还原';

  @override
  String get changedSince => '该文件后来被修改过，这些修改将丢失。';

  @override
  String get browserExtension => '浏览器扩展';

  @override
  String get browserExtensionAbout => '为网页视频补帧';

  @override
  String get openStore => '打开商店页面';

  @override
  String get noBrowsers => '未找到 Chrome 或 Microsoft Edge。';

  @override
  String get browserReady => '已找到，可以安装';

  @override
  String get install => '安装';

  @override
  String get installAgain => '重新安装';

  @override
  String get extensionInstalled => '已安装，点击浏览器工具栏上的扩展图标即可打开补帧';

  @override
  String get extensionOld => '当前版本的 RIFE Kit 带有更新的扩展。';

  @override
  String get extensionRenewed => '扩展已更新，重启浏览器后生效。';

  @override
  String stepAddress(String browser) {
    return '在新打开的 $browser 窗口按 Ctrl+V，再按回车（地址已复制）';
  }

  @override
  String get copyAddress => '复制地址';

  @override
  String stepDeveloper(String browser) {
    String _temp0 = intl.Intl.selectLogic(browser, {'edge': '打开“开发人员模式”', 'other': '打开“开发者模式”'});
    return '$_temp0';
  }

  @override
  String stepLoad(String browser) {
    String _temp0 = intl.Intl.selectLogic(browser, {'edge': '点击“加载解压缩的扩展”', 'other': '点击“加载未打包的扩展程序”'});
    return '$_temp0';
  }

  @override
  String get stepFolder => '在这里复制文件夹，粘贴到弹出的窗口，再点击“选择文件夹”';

  @override
  String get copyFolder => '复制文件夹';

  @override
  String waitingForBrowser(String browser) {
    return '正在等待 $browser';
  }

  @override
  String get errorPlayerRunning => '播放器正在运行，请关闭后重试。';

  @override
  String get errorPartsMissing => '缺少接入播放器所需的文件，请重新安装 RIFE Kit。';

  @override
  String get errorSetupDamaged => '接入记录已损坏，RIFE Kit 不会再修改该播放器。';

  @override
  String get errorNoNewFrames => '已接入，但测试画面中没有出现新画面。';

  @override
  String get errorPluginNotLoaded => '已接入，但播放器未能加载补帧插件，rifecpp.dll 可能已被安全软件拦截。';

  @override
  String get webBrowser => '浏览器';

  @override
  String get addressOrSearch => '输入网址或搜索';

  @override
  String get reload => '刷新';

  @override
  String get forward => '前进';

  @override
  String get sitesPage => '网站';

  @override
  String get addNewFrames => '补帧';

  @override
  String get desktopPage => '电脑版网页';

  @override
  String get addToHomeScreen => '添加到桌面';

  @override
  String get webViewOld => '无法补帧：请先更新“Android System WebView”';

  @override
  String get webNoHttps => '该网站不支持 https';

  @override
  String get tabs => '标签页';

  @override
  String get newTab => '新标签页';

  @override
  String get incognitoTab => '新无痕标签页';

  @override
  String get incognito => '无痕浏览';

  @override
  String get incognitoAbout => '这里打开的网页不会留在历史记录里，关闭最后一个无痕标签页时会清除 Cookie。下载的文件和书签会保留。';

  @override
  String get bookmarks => '书签';

  @override
  String get addBookmark => '添加书签';

  @override
  String get removeBookmark => '移除书签';

  @override
  String get noBookmarks => '还没有书签';

  @override
  String get history => '历史记录';

  @override
  String get noHistory => '还没有浏览记录';

  @override
  String get clearHistory => '清空历史记录';

  @override
  String get clearHistoryQuestion => '清空全部历史记录？';

  @override
  String get clear => '清空';

  @override
  String get webDownloads => '下载内容';

  @override
  String get showMonitor => '显示性能监控';

  @override
  String get noDownloads => '还没有下载';

  @override
  String get downloadQuestion => '下载这个文件？';

  @override
  String downloadStarted(String name) {
    return '正在下载 $name';
  }

  @override
  String get downloadRefused => '无法下载这个文件';

  @override
  String get downloadFailed => '下载失败';

  @override
  String get downloadGone => '已删除';

  @override
  String get noAppForFile => '手机上没有能打开此文件的应用';

  @override
  String get today => '今天';

  @override
  String get yesterday => '昨天';

  @override
  String get copyLink => '复制链接';

  @override
  String get openInNewTab => '在新标签页中打开';

  @override
  String get openInIncognito => '在无痕标签页中打开';

  @override
  String get menu => '菜单';

  @override
  String get webCertificate => '该网站的证书无效';

  @override
  String get closeTab => '关闭标签页';

  @override
  String get insertText => '填入地址栏';
}
