// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class L10nZh extends L10n {
  L10nZh([String locale = 'zh']) : super(locale);

  @override
  String get interpolate => '提高帧率';

  @override
  String get slowMotion => '慢动作';

  @override
  String get compress => '压缩';

  @override
  String get cut => '剪切';

  @override
  String get compare => '对比';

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
  String get fastest => '最快';

  @override
  String get fast => '较快';

  @override
  String get balanced => '均衡';

  @override
  String get high => '高画质';

  @override
  String get best => '最高画质';

  @override
  String get medium => '中等画质';

  @override
  String get low => '低画质';

  @override
  String get gpu => '显卡';

  @override
  String get slowdown => '放慢';

  @override
  String get sound => '声音';

  @override
  String get soundSlow => '一起放慢';

  @override
  String get soundKeep => '原速';

  @override
  String get soundNone => '去掉';

  @override
  String get codec => '编码';

  @override
  String get sizeLimit => '大小上限';

  @override
  String get unlimited => '不限';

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
  String get replace => '替换';

  @override
  String get cancel => '取消';

  @override
  String get remove => '移除';

  @override
  String get cutLossless => '无损复制';

  @override
  String cutEncodes(String seconds) {
    return '$seconds 秒会重新编码';
  }

  @override
  String cutFromKeyFrame(String time) {
    return '从 $time 开始则无损';
  }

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
  String get errorProgramMissing => '本程序旁边没有 rife 程序。';

  @override
  String get errorFfmpegMissing => '本程序旁边没有 ffmpeg。';

  @override
  String get errorModelMissing => '模型文件缺失或无法读取。';

  @override
  String get errorNoDevice => '没有找到支持 Vulkan 的显卡，请更新显卡驱动。';

  @override
  String get errorNoEncoder => '这台电脑没有这种编码的编码器。';

  @override
  String get errorInputMissing => '文件已经不在了。';

  @override
  String get errorInputUnreadable => '不是视频，或者文件已损坏。';

  @override
  String get errorRateReached => '视频已经是这个帧率或更高。';

  @override
  String get errorOutputExists => '结果文件已经存在。';

  @override
  String get errorOutputUnwritable => '这个文件夹不能写入。';

  @override
  String get errorDiskFull => '磁盘已满。';

  @override
  String get errorDeviceFailed => '显存不足，或显卡驱动停止响应。';

  @override
  String get errorWrongPicture => '这块显卡算出的画面不对，请更新显卡驱动。';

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
  String get lastMinute => '最近一分钟，虚线以下不会迟到';

  @override
  String get opening => '正在打开…';

  @override
  String get noPicture => '只有声音，没有画面';

  @override
  String enough(String fps) {
    return '影片本来就有 $fps 帧/秒，不用补帧';
  }

  @override
  String get notReady => '补帧准备太久，先按原样播放';

  @override
  String get preparing => '正在准备补帧，第一次要久一些…';

  @override
  String get automatic => '自动';

  @override
  String get recommended => '推荐';

  @override
  String loweredTo(String quality) {
    return '为了跟上，现在用$quality';
  }

  @override
  String measuredOn(String gpu) {
    return '$gpu 做一个新画面的时间';
  }

  @override
  String heavy(int percent) {
    return '补帧占了显卡 $percent% 的时间。换低一档更省电。';
  }

  @override
  String get tooSlow => '跟不上';

  @override
  String suits(String hd, String uhd) {
    return '适合这台电脑：1080p $hd，4K $uhd';
  }

  @override
  String get missedFrames => '没赶上的画面';

  @override
  String measuredBusy(String gpu) {
    return '$gpu 做一个新画面的时间。测的时候电脑很忙，下次启动会再测一次。';
  }

  @override
  String get speedTest => '正在为这台电脑选画质，约 20 秒，风扇可能会响';

  @override
  String get skip => '跳过';

  @override
  String get notSmooth => '补帧出错了，按原样播放';

  @override
  String get smoothOn => '补帧：开';

  @override
  String get smoothOff => '补帧：关';

  @override
  String get playerEnded => '播放器意外退出了。';

  @override
  String resume(String time) {
    return '从 $time 继续';
  }

  @override
  String get errorPlayerMissing => '播放器 mpv 不在本程序旁边。';

  @override
  String get errorNoWindow => '这个桌面不能把播放器放进窗口，需要 X11 或 XWayland。';

  @override
  String get errorUnplayable => '这个文件或链接放不了。';

  @override
  String get errorUnplayableLink => '这个链接放不了。视频网站的页面需要程序 yt-dlp。';

  @override
  String get filmAsItIs => '原片';

  @override
  String get halves => '左右对比';

  @override
  String get halvesOn => '左边补帧，右边原片';

  @override
  String get halvesOff => '左右对比：关';

  @override
  String get playDemo => '看演示';

  @override
  String get about => '关于';

  @override
  String get madeWith => '用 rife.cpp 补帧，用 mpv 播放。';

  @override
  String get aboutDemo => '演示片段选自 Tears of Steel，有剪裁、缩小，没有声音。';

  @override
  String get memc => 'MEMC（按公开论文实现）';

  @override
  String get computedBefore => 'DIS 和 MEMC 事先算好，只有演示能选';

  @override
  String get models => '模型';

  @override
  String get modelsOffline => '连不上 GitHub，下面是程序自带的列表。';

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
  String get errorNoConnection => '下载失败，请检查网络和代理。';

  @override
  String get errorDownloadDamaged => '下载的文件有损坏，已删除，请重试。';

  @override
  String get errorProgramTooOld => '这个模型需要更新版本的 RIFE Kit。';

  @override
  String get errorCurlMissing => '下载需要 curl 程序。';

  @override
  String get thisDevice => '本机';

  @override
  String get player => '播放器';

  @override
  String get settings => '设置';

  @override
  String get language => '语言';

  @override
  String get runsHere => '可以运行 RIFE';

  @override
  String cannotRun(String reason) {
    return '不能运行 RIFE：$reason';
  }

  @override
  String recommendedLevels(String hd, String uhd) {
    return '推荐：1080p 用$hd，4K 用$uhd';
  }

  @override
  String get measuring => '正在测速，约 20 秒';

  @override
  String get measure => '测速';

  @override
  String get measureAgain => '重新测速';

  @override
  String get busyWhenMeasured => '测速时电脑正忙，结果可能偏慢。';

  @override
  String get copyForIssue => '复制为文本';

  @override
  String get copied => '已复制';

  @override
  String get meanMs => '平均毫秒';

  @override
  String get newFramesPerSecond => '新画面/秒';

  @override
  String get yes => '能';

  @override
  String get no => '不能';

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
  String get discrete => '独立显卡';

  @override
  String get integrated => '核显';

  @override
  String get virtualGpu => '虚拟显卡';

  @override
  String get cpuKind => '处理器，没有显卡';

  @override
  String get whatIsUsed => '引擎用到的功能';

  @override
  String pathMatrix(String shape) {
    return '用矩阵单元（$shape）计算，最快。';
  }

  @override
  String get pathPlainUnused => '用普通运算，慢 1.4 到 2 倍。引擎还不能用这种矩阵单元。';

  @override
  String get pathPlain => '用普通运算，比有矩阵单元时慢 1.4 到 2 倍。';

  @override
  String get featureFp16 => '16 位运算';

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
  String get featureDsp => '带矩阵单元的 DSP';

  @override
  String get useYes => '已使用';

  @override
  String get useOnRequest => '可选';

  @override
  String get useNo => '未使用';

  @override
  String get useMissing => '缺少';

  @override
  String get useAbsent => '没有';
}
