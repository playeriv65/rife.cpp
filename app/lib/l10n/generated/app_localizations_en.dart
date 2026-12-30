// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class L10nEn extends L10n {
  L10nEn([String locale = 'en']) : super(locale);

  @override
  String get tools => 'Tools';

  @override
  String get back => 'Back';

  @override
  String get interpolate => 'Frame interpolation';

  @override
  String get interpolateAbout => 'Turns a video into 60 fps or another frame rate';

  @override
  String get slowMotion => 'Slow motion';

  @override
  String get slowMotionAbout => 'Slows a video down 2, 4 or 8 times and fills it with new frames';

  @override
  String get compare => 'Compare';

  @override
  String get compareAbout => 'Shows a video and its result together, frame by frame';

  @override
  String get dropVideos => 'Drop videos here';

  @override
  String get dropVideo => 'Drop a video here';

  @override
  String get original => 'Original';

  @override
  String get result => 'Result';

  @override
  String get chooseFiles => 'Choose files';

  @override
  String get chooseFile => 'Choose file';

  @override
  String get frameRate => 'Frame rate';

  @override
  String fps(String fps) {
    return '$fps fps';
  }

  @override
  String screenFps(int fps) {
    return 'Screen, $fps fps';
  }

  @override
  String times(String factor) {
    return '$factor×';
  }

  @override
  String get unchanged => 'Unchanged';

  @override
  String get model => 'Model';

  @override
  String unfinishedModel(String name) {
    return '$name, unfinished';
  }

  @override
  String get quality => 'Quality';

  @override
  String get smoothPreset => 'Smooth';

  @override
  String get balanced => 'Balanced';

  @override
  String get level => 'Level';

  @override
  String levelLines(String lines, String blocks) {
    return '$lines lines, $blocks';
  }

  @override
  String levelAll(String blocks) {
    return 'All lines, $blocks';
  }

  @override
  String get fourBlocks => '4 blocks';

  @override
  String get fiveBlocks => '5 blocks';

  @override
  String get gpu => 'GPU';

  @override
  String get slowdown => 'Slowdown';

  @override
  String get sound => 'Sound';

  @override
  String get soundSlow => 'Slowed';

  @override
  String get soundKeep => 'Original speed';

  @override
  String get soundNone => 'Removed';

  @override
  String get format => 'Format';

  @override
  String get formatSource => 'Like the original';

  @override
  String get formatEditing => 'For editing (ProRes)';

  @override
  String notKept(String what) {
    return 'Not kept: $what';
  }

  @override
  String get alpha => 'transparency';

  @override
  String colourSampling(String sampling) {
    return '$sampling colour';
  }

  @override
  String depth(String bits) {
    return '$bits bits per colour';
  }

  @override
  String get hdrMetadata => 'HDR metadata';

  @override
  String get dolbyVision => 'Dolby Vision';

  @override
  String get comma => ', ';

  @override
  String megabytes(String size) {
    return '$size MB';
  }

  @override
  String get waiting => 'Waiting';

  @override
  String remaining(String time) {
    return '$time left';
  }

  @override
  String get openFolder => 'Open folder';

  @override
  String get save => 'Save';

  @override
  String get whatIsCopied => 'Sound goes into the new file. Subtitles and chapters do not.';

  @override
  String get replace => 'Replace';

  @override
  String get cancel => 'Cancel';

  @override
  String get remove => 'Remove';

  @override
  String get previousFrame => 'Previous frame';

  @override
  String get nextFrame => 'Next frame';

  @override
  String get play => 'Play';

  @override
  String get pause => 'Pause';

  @override
  String get divider => 'Divider';

  @override
  String get sideBySide => 'Side by side';

  @override
  String get close => 'Close';

  @override
  String get errorProgramMissing => 'The program rife is not beside this one.';

  @override
  String get errorFfmpegMissing => 'ffmpeg is not beside this program.';

  @override
  String get errorModelMissing => 'The model file is missing or not readable.';

  @override
  String get errorNoDevice => 'No GPU with Vulkan was found. Update the graphics driver.';

  @override
  String get errorNoEncoder => 'This computer has no encoder for this codec.';

  @override
  String get errorInputMissing => 'The file no longer exists.';

  @override
  String get errorInputUnreadable => 'Not a video, or damaged.';

  @override
  String get errorDolbyVisionOnly =>
      'This Dolby Vision video has no HDR10, HLG or SDR base layer (profile 5, for example). The colours of the result would be wrong, so it was not converted.';

  @override
  String get errorRateReached => 'The video has this frame rate already; every frame would stay as it is.';

  @override
  String get errorOutputExists => 'The result exists already.';

  @override
  String get errorOutputUnwritable => 'The folder cannot be written to.';

  @override
  String get errorDiskFull => 'The disk is full.';

  @override
  String get errorDeviceFailed => 'The GPU ran out of memory or its driver stopped.';

  @override
  String get errorWrongPicture => 'This GPU computes wrong pictures. Update the graphics driver.';

  @override
  String get smooth => 'Smooth motion';

  @override
  String get openFile => 'Open file';

  @override
  String get openLink => 'Open link';

  @override
  String get linkHint => 'Link to a video';

  @override
  String get details => 'Details';

  @override
  String rateChange(String source, String shown) {
    return '$source → $shown fps';
  }

  @override
  String get perNewFrame => 'Per new frame';

  @override
  String milliseconds(String ms) {
    return '$ms ms';
  }

  @override
  String get motion => 'Frame rate';

  @override
  String get lastMinute => 'Last minute. Below the line nothing is late';

  @override
  String get opening => 'Opening…';

  @override
  String get noPicture => 'Sound only, no picture';

  @override
  String enough(String fps) {
    return 'The film already has $fps fps, nothing to add';
  }

  @override
  String get notReady => 'New frames took too long to begin, playing without them';

  @override
  String get preparing => 'Preparing new frames';

  @override
  String get byHand => 'By hand';

  @override
  String byHandLevel(String level) {
    return 'By hand: $level';
  }

  @override
  String get pageVideos => 'Videos on web pages';

  @override
  String get pageVideosAbout => 'The extension\'s button in the toolbar opens the switch for new frames';

  @override
  String get sites => 'Sites where new frames start by themselves';

  @override
  String get desktop => 'Desktop';

  @override
  String get allLevels => 'All levels';

  @override
  String get recommended => 'Recommended';

  @override
  String loweredTo(String level) {
    return 'Now $level, to keep up';
  }

  @override
  String get lessForGpu => 'The GPU gave up. New frames go on with less for it to do';

  @override
  String sameLevel(String presets) {
    return 'Same as $presets';
  }

  @override
  String get handTooSlow =>
      'This level takes longer than there is time here, so some frames are left out. A preset keeps up.';

  @override
  String get allTooSlow => 'Even the fastest level takes longer than there is time here, so some frames are left out.';

  @override
  String get videosTooMuch => 'The GPU makes new frames for two videos at once, more than it has time for.';

  @override
  String get levelTooMuch => 'This level is more than the GPU has time for, so some new frames are left out.';

  @override
  String get framesLate => 'Some pictures did not arrive in time.';

  @override
  String get useSmooth => 'Switch to Smooth';

  @override
  String measuredOn(String gpu) {
    return 'Time per new frame on $gpu';
  }

  @override
  String get processorLabel => 'Device';

  @override
  String get processorPath => 'Computed by the processor, slower than a GPU and with more power.';

  @override
  String processorHeavy(int percent) {
    return 'New frames keep the processor busy for $percent% of the time. A faster level draws less power.';
  }

  @override
  String get processorLevelTooMuch =>
      'This level is more than the processor has time for, so some new frames are left out.';

  @override
  String get processorVideosTooMuch =>
      'The processor makes new frames for two videos at once, more than it has time for.';

  @override
  String get processorHandTooSlow =>
      'The processor is too slow for this level, so some new frames are left out. A preset suits it better.';

  @override
  String get processorAllTooSlow =>
      'The processor is too slow even for the fastest level, so some new frames are left out.';

  @override
  String processorSlower(int percent) {
    return 'The processor is about $percent% slower than when last measured; the presets were chosen anew';
  }

  @override
  String processorFaster(int percent) {
    return 'The processor is about $percent% faster than when last measured; the presets were chosen anew';
  }

  @override
  String get processorSlowerReasons =>
      'Usual reasons: the device runs on battery or saves power, or another program uses the processor.';

  @override
  String get processorFailed => 'The computation stopped, possibly for lack of memory.';

  @override
  String get processorMissing =>
      'There is no usable GPU, and the processor does not support AVX2. Update the graphics driver.';

  @override
  String heavy(int percent) {
    return 'New frames keep the GPU busy for $percent% of the time. A faster level draws less power.';
  }

  @override
  String get tooSlow => 'Too slow';

  @override
  String get missedFrames => 'Came too late';

  @override
  String get lateBecause => 'Page / GPU busy';

  @override
  String get behindFilm => 'Behind the film';

  @override
  String get ownThread => 'own thread';

  @override
  String get pageThread => 'page';

  @override
  String measuredBusy(String gpu) {
    return 'Time per new frame on $gpu. The device was busy then, so it may be too long.';
  }

  @override
  String get notSmooth => 'New frames failed, playing without them';

  @override
  String get smoothOn => 'Smooth motion on';

  @override
  String get smoothOff => 'Smooth motion off';

  @override
  String get playerEnded => 'The player stopped unexpectedly.';

  @override
  String resume(String time) {
    return 'Continue from $time';
  }

  @override
  String get errorPlayerMissing => 'The player mpv is not beside this program.';

  @override
  String get errorNoWindow => 'This desktop cannot show the player in the window. X11 or XWayland is needed.';

  @override
  String get errorUnplayable => 'This file or link cannot be played.';

  @override
  String get errorUnplayableLink => 'This link cannot be played. Pages of video sites need the program yt-dlp.';

  @override
  String get errorUnplayablePage =>
      'This link cannot be played. It has to lead to the video itself, not to the page of a video site.';

  @override
  String errorUntrusted(String site) {
    return 'The certificate of $site is not valid. The link was not opened: somebody else could answer in its place.';
  }

  @override
  String get filmAsItIs => 'Original';

  @override
  String get halves => 'Split view';

  @override
  String get rightHalf => 'Right half';

  @override
  String get halvesStay => 'Computed once: the next time it plays at once.';

  @override
  String get halvesWait =>
      'This device is too slow to play while it computes. It plays from the beginning when all is computed.';

  @override
  String get tryAgain => 'Try again';

  @override
  String get playDemo => 'Play the demo';

  @override
  String get about => 'About';

  @override
  String get madeWith => 'New frames by rife.cpp, playback by mpv.';

  @override
  String get aboutDemo => 'The demo is an excerpt of Tears of Steel, smaller and without sound.';

  @override
  String get memc => 'MEMC (built from published papers)';

  @override
  String get models => 'Models';

  @override
  String get modelsOffline => 'GitHub cannot be reached: this is the list that came with the program.';

  @override
  String get builtIn => 'Built in';

  @override
  String get installed => 'Downloaded';

  @override
  String get notDownloaded => 'Not downloaded';

  @override
  String updateOf(String date) {
    return 'Update of $date';
  }

  @override
  String needsVersion(String version) {
    return 'Needs RIFE Kit $version';
  }

  @override
  String get use => 'Use';

  @override
  String get inUse => 'In use';

  @override
  String get download => 'Download';

  @override
  String get update => 'Update';

  @override
  String get errorNoConnection => 'The download failed. Check the connection and the proxy.';

  @override
  String get errorDownloadDamaged => 'The file arrived damaged and was deleted. Try again.';

  @override
  String get errorProgramTooOld => 'This model needs a newer RIFE Kit.';

  @override
  String get errorCurlMissing => 'Downloads need the program curl.';

  @override
  String get thisDevice => 'This device';

  @override
  String get player => 'Player';

  @override
  String get settings => 'Settings';

  @override
  String get settingsMenu => 'Settings…';

  @override
  String get fileMenu => 'File';

  @override
  String get openMenu => 'Open…';

  @override
  String get viewMenu => 'View';

  @override
  String get windowMenu => 'Window';

  @override
  String get language => 'Language';

  @override
  String get openWith => 'Open with';

  @override
  String get runsHere => 'RIFE runs here';

  @override
  String cannotRun(String reason) {
    return 'RIFE cannot run here: $reason';
  }

  @override
  String get measuring => 'Measuring';

  @override
  String get measure => 'Measure';

  @override
  String compiling(int done, int needed) {
    return 'Compiling $done / $needed';
  }

  @override
  String get measuringNow => 'Measuring';

  @override
  String get prepared => 'Ready';

  @override
  String get notMeasured => 'Not measured';

  @override
  String get stop => 'Stop';

  @override
  String measuredAt(String time) {
    return 'measured $time';
  }

  @override
  String memoryNow(String rate) {
    return 'Memory $rate GB/s';
  }

  @override
  String slowerPresets(int percent) {
    return 'The GPU is about $percent% slower than when last measured; the presets were chosen anew';
  }

  @override
  String fasterPresets(int percent) {
    return 'The GPU is about $percent% faster than when last measured; the presets were chosen anew';
  }

  @override
  String get slowerReasons =>
      'Usual reasons: the device runs on battery or saves power, or another program uses the GPU.';

  @override
  String get measureAgain => 'Measure again';

  @override
  String get busyWhenMeasured => 'The device was busy while it was measured.';

  @override
  String get copyForIssue => 'Copy as text';

  @override
  String get copied => 'Copied';

  @override
  String get p99Ms => 'P99 ms';

  @override
  String get p99About =>
      'Time per new frame when 24 fps become 60. Two lie between the same source frames, and each counts with half of what both take together. The first takes most of it, the second shares its work. 99 of 100 are no longer';

  @override
  String tableAbout(String fps) {
    return 'Blue labels: the levels of the three presets at $fps fps. P99: 99% of the new frames take no longer, 24 to 60 fps';
  }

  @override
  String get levelEmpty => 'Not timed, no preset needs it';

  @override
  String rateAbout(String fps) {
    return 'Whether a film with 24 frames per second can be shown with $fps';
  }

  @override
  String levelTimes(String ms, int count) {
    return 'Mean $ms ms, $count new frames per second';
  }

  @override
  String get levelFollows => 'Not timed, follows from the other levels';

  @override
  String get levelUnknown => 'Not timed';

  @override
  String get allPresets => 'All presets';

  @override
  String levelsKeepUp(String fps) {
    return 'All levels keep up at $fps fps';
  }

  @override
  String levelsTooSlow(String fps) {
    return 'No level keeps up at $fps fps';
  }

  @override
  String get yes => 'Keeps up';

  @override
  String get no => 'Does not keep up';

  @override
  String get unknown => 'Unknown';

  @override
  String get basicRates => 'Measured';

  @override
  String get memoryRead => 'Memory, read';

  @override
  String get memoryWrite => 'Memory, write';

  @override
  String get memoryCopy => 'Memory, copy';

  @override
  String arithmetic(String type) {
    return 'Arithmetic, $type';
  }

  @override
  String matrixArithmetic(String type) {
    return 'Matrix units, $type';
  }

  @override
  String get imageSamples => 'Image samples';

  @override
  String get kind => 'Kind';

  @override
  String get memory => 'Memory';

  @override
  String get shared => ', shared';

  @override
  String get driver => 'Driver';

  @override
  String get discrete => 'Graphics card';

  @override
  String get integrated => 'In the processor';

  @override
  String get virtualGpu => 'Virtual';

  @override
  String get cpuKind => 'Processor, no GPU';

  @override
  String get whatIsUsed => 'What the engine uses';

  @override
  String pathMatrix(String shape) {
    return 'Computes on the matrix units ($shape), the fastest way.';
  }

  @override
  String get pathNpu => 'Computes on the GPU and the NPU together, the fastest way.';

  @override
  String get pathWithoutNpu => 'Computes on the GPU alone, without the NPU.';

  @override
  String get pathPlainUnused =>
      'Computes in plain arithmetic, which takes 1.2 to 1.5 times as long. The engine cannot use these matrix units yet.';

  @override
  String get pathPlain => 'Computes in plain arithmetic, which takes 1.2 to 1.5 times as long as matrix units.';

  @override
  String get pathFp32 =>
      'Computes in plain 32-bit arithmetic: this GPU has neither matrix units nor 16-bit arithmetic.';

  @override
  String get featureFp16 => '16-bit arithmetic';

  @override
  String get featureFp16Storage => '16-bit values in memory';

  @override
  String get featureMatrix => 'Matrix units';

  @override
  String get featureMatrixInt8 => '8-bit matrix units';

  @override
  String get featureCubic => 'Cubic sampler';

  @override
  String get featureOnChip => 'On-chip memory';

  @override
  String get featureSubgroups => 'SIMD width';

  @override
  String get featureTimestamps => 'GPU timer';

  @override
  String get featureDsp => 'NPU';

  @override
  String get featureVectors => '256-bit vectors';

  @override
  String get featureCores => 'Cores';

  @override
  String get useYes => 'Used';

  @override
  String get useOnRequest => 'Optional';

  @override
  String get useNo => 'Not used';

  @override
  String get useMissing => 'Missing';

  @override
  String get useAbsent => 'Not present';

  @override
  String get off => 'Off';

  @override
  String get on => 'On';

  @override
  String get onOff => 'On and off';

  @override
  String get reset => 'Reset';

  @override
  String less(String name) {
    return 'Less: $name';
  }

  @override
  String more(String name) {
    return 'More: $name';
  }

  @override
  String get position => 'Position';

  @override
  String get newFrames => 'New frames';

  @override
  String perSecond(String count) {
    return '$count per second';
  }

  @override
  String get framesPerSecond => 'fps';

  @override
  String ofMilliseconds(String ms, String allowed) {
    return '$ms of $allowed ms';
  }

  @override
  String get droppedFrames => 'Dropped in total';

  @override
  String get video => 'Video';

  @override
  String get decoder => 'Decoding';

  @override
  String get cpuKindShort => 'Processor';

  @override
  String get subtitles => 'Subtitles';

  @override
  String get playback => 'Playback';

  @override
  String get chapters => 'Chapters';

  @override
  String chapter(int number) {
    return 'Chapter $number';
  }

  @override
  String get picture => 'Picture';

  @override
  String get videos => 'Videos';

  @override
  String get keys => 'Keys';

  @override
  String get moreControls => 'More';

  @override
  String get performance => 'Performance';

  @override
  String track(int number) {
    return 'Track $number';
  }

  @override
  String get noSound => 'The video has no sound';

  @override
  String get addSound => 'Add a sound file';

  @override
  String get addSubtitles => 'Add a subtitle file';

  @override
  String get volume => 'Volume';

  @override
  String get mute => 'Mute';

  @override
  String get muted => 'Muted';

  @override
  String get soundOn => 'Sound on';

  @override
  String get boost => 'Volume beyond 100%';

  @override
  String get soundDelay => 'Sound delay';

  @override
  String get subtitleDelay => 'Subtitle delay';

  @override
  String secondsText(String seconds) {
    return '$seconds s';
  }

  @override
  String get size => 'Size';

  @override
  String get height => 'Height';

  @override
  String get speed => 'Speed';

  @override
  String get oneFrame => 'One frame';

  @override
  String get repeat => 'Repeat';

  @override
  String get repeatVideo => 'Repeat the video';

  @override
  String get repeatSection => 'Repeat a section: start, end, off';

  @override
  String get sectionFrom => 'Repeat from here';

  @override
  String get sectionTo => 'Repeat up to here';

  @override
  String get sectionOff => 'End the section';

  @override
  String get aspect => 'Aspect ratio';

  @override
  String get cropBars => 'Cut off black bars, picture in';

  @override
  String get fillWindow => 'Fill the window';

  @override
  String get rotation => 'Rotation';

  @override
  String get screenshot => 'Screenshot';

  @override
  String get screenshotFilm => 'Screenshot without subtitles';

  @override
  String get withSubtitles => 'With subtitles';

  @override
  String get filmOnly => 'Without';

  @override
  String savedAs(String name) {
    return 'Saved in Pictures: $name';
  }

  @override
  String get notSaved => 'The screenshot could not be saved';

  @override
  String get inFolder => 'In this folder';

  @override
  String get recentlyOpened => 'Recently opened';

  @override
  String get previousVideo => 'Previous video';

  @override
  String get nextVideo => 'Next video';

  @override
  String get previousNextVideo => 'Previous, next video';

  @override
  String get playPause => 'Play, pause';

  @override
  String jumpBy(int seconds) {
    return 'Jump $seconds s';
  }

  @override
  String get speedTwofold => 'Half, double speed';

  @override
  String get speedNormal => 'Normal speed';

  @override
  String get nextTrack => 'Next track';

  @override
  String get fullScreen => 'Full screen';

  @override
  String get leaveFullScreen => 'Leave full screen';

  @override
  String get smallWindow => 'Small window on top';

  @override
  String get smallAtHome => 'Go on in a small window on the home screen';

  @override
  String get normalWindow => 'Normal window';

  @override
  String get openCopied => 'Open a copied link';

  @override
  String get closeVideo => 'Close the video';

  @override
  String get leave => 'Close the panel, leave full screen';

  @override
  String get bottom => 'Bottom';

  @override
  String get top => 'Top';

  @override
  String get copyPicture => 'Copy the picture';

  @override
  String get pictureCopied => 'Picture copied';

  @override
  String get notCopied => 'The picture could not be copied';

  @override
  String get windowOnTop => 'Window on top';

  @override
  String get showInFolder => 'Show in folder';

  @override
  String get fileDetails => 'File details';

  @override
  String get adjust => 'Adjust…';

  @override
  String get fileName => 'Name';

  @override
  String get folder => 'Folder';

  @override
  String get length => 'Length';

  @override
  String get container => 'Container';

  @override
  String get bitrate => 'Bit rate';

  @override
  String channels(int count) {
    return '$count channels';
  }

  @override
  String get opened => 'Opened in this page';

  @override
  String get browser => 'Browser';

  @override
  String get staysHere => 'It plays on this device and is not uploaded';

  @override
  String get madeWithBrowser => 'New frames by rife.cpp in your browser. Videos are not uploaded.';

  @override
  String get errorUnknownFormat =>
      'This browser does not know the format of this file. MP4 with H.264 and WebM usually play; HEVC depends on browser and GPU. RIFE Kit for computers plays nearly everything.';

  @override
  String get errorCodecUnknown => 'This browser cannot decode this video. The program can.';

  @override
  String get errorSoundUnknown => 'This browser cannot take over the sound of this video. The program can.';

  @override
  String get errorNoWebGpu =>
      'This browser offers no WebGPU, which new frames need. Use a current browser and update the graphics driver.';

  @override
  String get errorNotReadable => 'The site does not let other pages read this video, playing without new frames';

  @override
  String get pathBrowser =>
      'Computes in plain arithmetic. Browsers cannot use the matrix units of a GPU; RIFE Kit for computers is faster.';

  @override
  String get featureSmallImages => 'Writes 16-bit images';

  @override
  String get featureGroupMemory => 'Workgroup memory';

  @override
  String get featureSharedIn => 'Values that a workgroup shares lie in';

  @override
  String gigabytes(String size) {
    return '$size GB';
  }

  @override
  String get tuning => 'Tuning for this GPU';

  @override
  String get tuningAbout =>
      'Finds the fastest way for every layer of the network on this GPU. The picture stays the same, new frames come up to a few percent faster. Takes one to a few minutes; close games and videos first, and plug a laptop in.';

  @override
  String get tuningHint => 'Tune once: up to a few percent faster';

  @override
  String get tune => 'Tune';

  @override
  String get tuneAgain => 'Tune again';

  @override
  String get tuneReset => 'Back to default';

  @override
  String tuningGain(String size, String level, String before, String after) {
    return '$size $level: $before → $after ms per new frame';
  }

  @override
  String get tuningNothing => 'Done: the default is the fastest here already.';

  @override
  String get tuningOld => 'The driver or RIFE Kit has changed, so the earlier result is not used any more.';

  @override
  String get errorDeviceBusy => 'Other programs are using the GPU. Nothing has changed; close them and try again.';

  @override
  String get speedQuestion => 'Send these results to us, to help make it faster?';

  @override
  String get dontSend => 'No thanks';

  @override
  String get sendAlways => 'Send automatically from now on';

  @override
  String get speedContent => 'See what is sent';

  @override
  String get speedIsSent => 'Only this is sent: no log, no names of files, no addresses.';

  @override
  String get sendSpeeds => 'Send speed test results';

  @override
  String get sendReport => 'Send report';

  @override
  String get whatHappened => 'What happened? (optional)';

  @override
  String get whatIsSent =>
      'This is sent. No names of files, no paths, no user name, no address or title of a video. Open a line to read it.';

  @override
  String get sitesAreSent => 'Of videos on web pages the name of the site goes along, as in www.example.com.';

  @override
  String get reportLog => 'Log';

  @override
  String get reportTest => 'Last speed test';

  @override
  String get reportVersions => 'Versions';

  @override
  String get whereItGoes => 'It goes to the server of the developer of RIFE Kit and is deleted after 180 days.';

  @override
  String get send => 'Send';

  @override
  String get sending => 'Sending…';

  @override
  String get reportBusy => 'Too many reports are arriving. Try again in an hour.';

  @override
  String get reportRefused => 'The server did not take the report.';

  @override
  String get reportNoConnection => 'Not sent: the server cannot be reached. Check the network and try again.';

  @override
  String get reportSent => 'Sent';

  @override
  String get copy => 'Copy';

  @override
  String get openIssue => 'Open an issue';

  @override
  String get crashed => 'RIFE Kit did not close properly last time.';

  @override
  String get setUpPlayers => 'Set up players';

  @override
  String get setUpPlayersAbout => 'New frames in the player that you have, such as mpv-lazy or PotPlayer';

  @override
  String get noPlayers => 'No player was found.';

  @override
  String get chooseFolder => 'Choose a folder';

  @override
  String get chooseFolderAbout => 'If your player is missing here';

  @override
  String get noPlayerThere => 'There is no player in this folder that RIFE Kit knows.';

  @override
  String get setUp => 'Set up';

  @override
  String setUpPlayer(String name) {
    return 'Set up $name';
  }

  @override
  String get renew => 'Update';

  @override
  String get change => 'Change';

  @override
  String get check => 'Check';

  @override
  String get restore => 'Restore';

  @override
  String restorePlayer(String name) {
    return 'Restore $name';
  }

  @override
  String get apply => 'Apply';

  @override
  String get playerReady => 'Found, can be set up';

  @override
  String get playerSetUp => 'Set up';

  @override
  String get playerUpdate => 'Set up; RIFE Kit has a newer version for it';

  @override
  String get playerUnfinished => 'The setup was interrupted. Restore the player first.';

  @override
  String get playerWorking => 'Playing a short test clip. The first time takes up to a few minutes.';

  @override
  String playerWorks(int count) {
    return 'It works: the test clip had $count new frames';
  }

  @override
  String playerKey(String key) {
    return '$key turns new frames on and off';
  }

  @override
  String playerStatusKey(String key) {
    return '$key shows what they do';
  }

  @override
  String otherScript(String name) {
    return '$name starts with every video. Only one script can make new frames at a time.';
  }

  @override
  String otherReplaced(String name) {
    return '$name makes way for it while RIFE runs; it stays in place.';
  }

  @override
  String otherStays(String name) {
    return '$name starts as before; the key switches to RIFE.';
  }

  @override
  String get needsVapourSynth =>
      'This version lacks VapourSynth. Of mpv-lazy take the package without \"noVS\" in its name.';

  @override
  String get needsPluginFolder => 'It has no folder vs-plugins; its version is not supported.';

  @override
  String get needsSettings => 'It has no folder portable_config beside it.';

  @override
  String get needsRegistry =>
      'It keeps its settings in an INI file, which is not supported yet. Turn that off in its preferences (\"Store settings into .ini file\") and look again.';

  @override
  String get needsScripts => 'Scripts are turned off in its settings (load-scripts=no).';

  @override
  String get setUpByNewer => 'A newer RIFE Kit has set it up.';

  @override
  String get noSafeWay => 'RIFE Kit cannot set this player up yet.';

  @override
  String get speedOrQuality => 'Speed or quality';

  @override
  String get whenItRuns => 'New frames';

  @override
  String get startAlways => 'With every video';

  @override
  String get startWithKey => 'After pressing the key';

  @override
  String get startInMenu => 'After turning it on in its menu';

  @override
  String get playerMenu => '\"Enable VapourSynth processing\" in its menu turns new frames on and off';

  @override
  String filesAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count new files', one: '1 new file');
    return '$_temp0';
  }

  @override
  String filesChanged(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files changed',
      one: '1 file changed',
    );
    return '$_temp0';
  }

  @override
  String filesRemoved(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files removed',
      one: '1 file removed',
    );
    return '$_temp0';
  }

  @override
  String filesRestored(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files restored',
      one: '1 file restored',
    );
    return '$_temp0';
  }

  @override
  String get settingsChanged => 'its settings changed';

  @override
  String get canBeRestored => 'can be restored';

  @override
  String changesInAll(String changes) {
    return '$changes';
  }

  @override
  String get fileSettings => 'Settings';

  @override
  String get nothingChanges => 'Nothing';

  @override
  String get fileAdded => 'New';

  @override
  String get fileReplaced => 'Replaced';

  @override
  String get fileEdited => 'Edited';

  @override
  String get fileRemoved => 'Removed';

  @override
  String get fileRestored => 'Restored';

  @override
  String get changedSince => 'Somebody has changed this file since. That will be lost.';

  @override
  String get browserExtension => 'Browser extension';

  @override
  String get browserExtensionAbout => 'New frames for videos on web pages';

  @override
  String get openStore => 'Open the store';

  @override
  String get noBrowsers => 'Neither Chrome nor Microsoft Edge was found.';

  @override
  String get browserReady => 'Found, can be installed';

  @override
  String get install => 'Install';

  @override
  String get installAgain => 'Install again';

  @override
  String get extensionInstalled => 'Installed. Its button in the browser\'s toolbar turns new frames on';

  @override
  String get extensionOld => 'This version of RIFE Kit has a newer extension.';

  @override
  String get extensionRenewed => 'The extension is updated. Restart the browser to use it.';

  @override
  String stepAddress(String browser) {
    return 'In the new $browser window, press Ctrl+V and Enter: the address is already copied';
  }

  @override
  String get copyAddress => 'Copy the address';

  @override
  String stepDeveloper(String browser) {
    return 'Turn on \"Developer mode\"';
  }

  @override
  String stepLoad(String browser) {
    return 'Press \"Load unpacked\"';
  }

  @override
  String get stepFolder =>
      'Copy the folder here, paste it into the window that has opened, and press \"Select Folder\"';

  @override
  String get copyFolder => 'Copy the folder';

  @override
  String waitingForBrowser(String browser) {
    return 'Waiting for $browser';
  }

  @override
  String get errorPlayerRunning => 'The player is open. Close it and try again.';

  @override
  String get errorPartsMissing => 'Files for players are missing beside this program. Install RIFE Kit again.';

  @override
  String get errorSetupDamaged => 'The notes about the setup are damaged, so RIFE Kit changes nothing there.';

  @override
  String get errorNoNewFrames => 'It is set up, but no new frames came in the test clip.';

  @override
  String get errorPluginNotLoaded =>
      'It is set up, but the player did not load the plugin. Security software may have blocked rifecpp.dll.';

  @override
  String get webBrowser => 'Browser';

  @override
  String get addressOrSearch => 'Address or search';

  @override
  String get reload => 'Reload';

  @override
  String get forward => 'Forward';

  @override
  String get sitesPage => 'Sites';

  @override
  String get addNewFrames => 'Add new frames';

  @override
  String get desktopPage => 'Page for computers';

  @override
  String get addToHomeScreen => 'Add to home screen';

  @override
  String get webViewOld => 'No new frames: update “Android System WebView” first';

  @override
  String get webNoHttps => 'This site does not work with https';

  @override
  String get tabs => 'Tabs';

  @override
  String get newTab => 'New tab';

  @override
  String get incognitoTab => 'New incognito tab';

  @override
  String get incognito => 'Incognito';

  @override
  String get incognitoAbout =>
      'Pages opened here stay out of the history. Their cookies are deleted when the last incognito tab is closed. Downloads and bookmarks are kept.';

  @override
  String get bookmarks => 'Bookmarks';

  @override
  String get addBookmark => 'Add bookmark';

  @override
  String get removeBookmark => 'Remove bookmark';

  @override
  String get noBookmarks => 'No bookmarks yet';

  @override
  String get history => 'History';

  @override
  String get noHistory => 'No pages yet';

  @override
  String get clearHistory => 'Clear history';

  @override
  String get clearHistoryQuestion => 'Clear the whole history?';

  @override
  String get clear => 'Clear';

  @override
  String get webDownloads => 'Downloads';

  @override
  String get showMonitor => 'Show performance monitor';

  @override
  String get noDownloads => 'No downloads yet';

  @override
  String get downloadQuestion => 'Download this file?';

  @override
  String downloadStarted(String name) {
    return 'Downloading $name';
  }

  @override
  String get downloadRefused => 'This file cannot be downloaded';

  @override
  String get downloadFailed => 'Failed';

  @override
  String get downloadGone => 'Deleted';

  @override
  String get noAppForFile => 'No app on this phone opens this file';

  @override
  String get today => 'Today';

  @override
  String get yesterday => 'Yesterday';

  @override
  String get copyLink => 'Copy link';

  @override
  String get openInNewTab => 'Open in new tab';

  @override
  String get openInIncognito => 'Open in incognito tab';

  @override
  String get menu => 'Menu';

  @override
  String get webCertificate => 'The certificate of this site is not valid';

  @override
  String get closeTab => 'Close tab';

  @override
  String get insertText => 'Edit';
}
