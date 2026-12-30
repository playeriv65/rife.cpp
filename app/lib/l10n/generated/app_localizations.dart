import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of L10n
/// returned by `L10n.of(context)`.
///
/// Applications need to include `L10n.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: L10n.localizationsDelegates,
///   supportedLocales: L10n.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the L10n.supportedLocales
/// property.
abstract class L10n {
  L10n(String locale) : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static L10n of(BuildContext context) {
    return Localizations.of<L10n>(context, L10n)!;
  }

  static const LocalizationsDelegate<L10n> delegate = _L10nDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates = <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[Locale('en'), Locale('zh')];

  /// No description provided for @tools.
  ///
  /// In en, this message translates to:
  /// **'Tools'**
  String get tools;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @interpolate.
  ///
  /// In en, this message translates to:
  /// **'Frame interpolation'**
  String get interpolate;

  /// No description provided for @interpolateAbout.
  ///
  /// In en, this message translates to:
  /// **'Turns a video into 60 fps or another frame rate'**
  String get interpolateAbout;

  /// No description provided for @slowMotion.
  ///
  /// In en, this message translates to:
  /// **'Slow motion'**
  String get slowMotion;

  /// No description provided for @slowMotionAbout.
  ///
  /// In en, this message translates to:
  /// **'Slows a video down 2, 4 or 8 times and fills it with new frames'**
  String get slowMotionAbout;

  /// No description provided for @compare.
  ///
  /// In en, this message translates to:
  /// **'Compare'**
  String get compare;

  /// No description provided for @compareAbout.
  ///
  /// In en, this message translates to:
  /// **'Shows a video and its result together, frame by frame'**
  String get compareAbout;

  /// No description provided for @dropVideos.
  ///
  /// In en, this message translates to:
  /// **'Drop videos here'**
  String get dropVideos;

  /// No description provided for @dropVideo.
  ///
  /// In en, this message translates to:
  /// **'Drop a video here'**
  String get dropVideo;

  /// No description provided for @original.
  ///
  /// In en, this message translates to:
  /// **'Original'**
  String get original;

  /// No description provided for @result.
  ///
  /// In en, this message translates to:
  /// **'Result'**
  String get result;

  /// No description provided for @chooseFiles.
  ///
  /// In en, this message translates to:
  /// **'Choose files'**
  String get chooseFiles;

  /// No description provided for @chooseFile.
  ///
  /// In en, this message translates to:
  /// **'Choose file'**
  String get chooseFile;

  /// No description provided for @frameRate.
  ///
  /// In en, this message translates to:
  /// **'Frame rate'**
  String get frameRate;

  /// No description provided for @fps.
  ///
  /// In en, this message translates to:
  /// **'{fps} fps'**
  String fps(String fps);

  /// No description provided for @screenFps.
  ///
  /// In en, this message translates to:
  /// **'Screen, {fps} fps'**
  String screenFps(int fps);

  /// No description provided for @times.
  ///
  /// In en, this message translates to:
  /// **'{factor}×'**
  String times(String factor);

  /// No description provided for @unchanged.
  ///
  /// In en, this message translates to:
  /// **'Unchanged'**
  String get unchanged;

  /// No description provided for @model.
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get model;

  /// No description provided for @unfinishedModel.
  ///
  /// In en, this message translates to:
  /// **'{name}, unfinished'**
  String unfinishedModel(String name);

  /// No description provided for @quality.
  ///
  /// In en, this message translates to:
  /// **'Quality'**
  String get quality;

  /// No description provided for @smoothPreset.
  ///
  /// In en, this message translates to:
  /// **'Smooth'**
  String get smoothPreset;

  /// No description provided for @balanced.
  ///
  /// In en, this message translates to:
  /// **'Balanced'**
  String get balanced;

  /// No description provided for @level.
  ///
  /// In en, this message translates to:
  /// **'Level'**
  String get level;

  /// No description provided for @levelLines.
  ///
  /// In en, this message translates to:
  /// **'{lines} lines, {blocks}'**
  String levelLines(String lines, String blocks);

  /// No description provided for @levelAll.
  ///
  /// In en, this message translates to:
  /// **'All lines, {blocks}'**
  String levelAll(String blocks);

  /// No description provided for @fourBlocks.
  ///
  /// In en, this message translates to:
  /// **'4 blocks'**
  String get fourBlocks;

  /// No description provided for @fiveBlocks.
  ///
  /// In en, this message translates to:
  /// **'5 blocks'**
  String get fiveBlocks;

  /// No description provided for @gpu.
  ///
  /// In en, this message translates to:
  /// **'GPU'**
  String get gpu;

  /// No description provided for @slowdown.
  ///
  /// In en, this message translates to:
  /// **'Slowdown'**
  String get slowdown;

  /// No description provided for @sound.
  ///
  /// In en, this message translates to:
  /// **'Sound'**
  String get sound;

  /// No description provided for @soundSlow.
  ///
  /// In en, this message translates to:
  /// **'Slowed'**
  String get soundSlow;

  /// No description provided for @soundKeep.
  ///
  /// In en, this message translates to:
  /// **'Original speed'**
  String get soundKeep;

  /// No description provided for @soundNone.
  ///
  /// In en, this message translates to:
  /// **'Removed'**
  String get soundNone;

  /// No description provided for @format.
  ///
  /// In en, this message translates to:
  /// **'Format'**
  String get format;

  /// No description provided for @formatSource.
  ///
  /// In en, this message translates to:
  /// **'Like the original'**
  String get formatSource;

  /// No description provided for @formatEditing.
  ///
  /// In en, this message translates to:
  /// **'For editing (ProRes)'**
  String get formatEditing;

  /// No description provided for @notKept.
  ///
  /// In en, this message translates to:
  /// **'Not kept: {what}'**
  String notKept(String what);

  /// No description provided for @alpha.
  ///
  /// In en, this message translates to:
  /// **'transparency'**
  String get alpha;

  /// No description provided for @colourSampling.
  ///
  /// In en, this message translates to:
  /// **'{sampling} colour'**
  String colourSampling(String sampling);

  /// No description provided for @depth.
  ///
  /// In en, this message translates to:
  /// **'{bits} bits per colour'**
  String depth(String bits);

  /// No description provided for @hdrMetadata.
  ///
  /// In en, this message translates to:
  /// **'HDR metadata'**
  String get hdrMetadata;

  /// No description provided for @dolbyVision.
  ///
  /// In en, this message translates to:
  /// **'Dolby Vision'**
  String get dolbyVision;

  /// No description provided for @comma.
  ///
  /// In en, this message translates to:
  /// **', '**
  String get comma;

  /// No description provided for @megabytes.
  ///
  /// In en, this message translates to:
  /// **'{size} MB'**
  String megabytes(String size);

  /// No description provided for @waiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting'**
  String get waiting;

  /// No description provided for @remaining.
  ///
  /// In en, this message translates to:
  /// **'{time} left'**
  String remaining(String time);

  /// No description provided for @openFolder.
  ///
  /// In en, this message translates to:
  /// **'Open folder'**
  String get openFolder;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @whatIsCopied.
  ///
  /// In en, this message translates to:
  /// **'Sound goes into the new file. Subtitles and chapters do not.'**
  String get whatIsCopied;

  /// No description provided for @replace.
  ///
  /// In en, this message translates to:
  /// **'Replace'**
  String get replace;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @remove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove;

  /// No description provided for @previousFrame.
  ///
  /// In en, this message translates to:
  /// **'Previous frame'**
  String get previousFrame;

  /// No description provided for @nextFrame.
  ///
  /// In en, this message translates to:
  /// **'Next frame'**
  String get nextFrame;

  /// No description provided for @play.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get play;

  /// No description provided for @pause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get pause;

  /// No description provided for @divider.
  ///
  /// In en, this message translates to:
  /// **'Divider'**
  String get divider;

  /// No description provided for @sideBySide.
  ///
  /// In en, this message translates to:
  /// **'Side by side'**
  String get sideBySide;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @errorProgramMissing.
  ///
  /// In en, this message translates to:
  /// **'The program rife is not beside this one.'**
  String get errorProgramMissing;

  /// No description provided for @errorFfmpegMissing.
  ///
  /// In en, this message translates to:
  /// **'ffmpeg is not beside this program.'**
  String get errorFfmpegMissing;

  /// No description provided for @errorModelMissing.
  ///
  /// In en, this message translates to:
  /// **'The model file is missing or not readable.'**
  String get errorModelMissing;

  /// No description provided for @errorNoDevice.
  ///
  /// In en, this message translates to:
  /// **'No GPU with Vulkan was found. Update the graphics driver.'**
  String get errorNoDevice;

  /// No description provided for @errorNoEncoder.
  ///
  /// In en, this message translates to:
  /// **'This computer has no encoder for this codec.'**
  String get errorNoEncoder;

  /// No description provided for @errorInputMissing.
  ///
  /// In en, this message translates to:
  /// **'The file no longer exists.'**
  String get errorInputMissing;

  /// No description provided for @errorInputUnreadable.
  ///
  /// In en, this message translates to:
  /// **'Not a video, or damaged.'**
  String get errorInputUnreadable;

  /// No description provided for @errorDolbyVisionOnly.
  ///
  /// In en, this message translates to:
  /// **'This Dolby Vision video has no HDR10, HLG or SDR base layer (profile 5, for example). The colours of the result would be wrong, so it was not converted.'**
  String get errorDolbyVisionOnly;

  /// No description provided for @errorRateReached.
  ///
  /// In en, this message translates to:
  /// **'The video has this frame rate already; every frame would stay as it is.'**
  String get errorRateReached;

  /// No description provided for @errorOutputExists.
  ///
  /// In en, this message translates to:
  /// **'The result exists already.'**
  String get errorOutputExists;

  /// No description provided for @errorOutputUnwritable.
  ///
  /// In en, this message translates to:
  /// **'The folder cannot be written to.'**
  String get errorOutputUnwritable;

  /// No description provided for @errorDiskFull.
  ///
  /// In en, this message translates to:
  /// **'The disk is full.'**
  String get errorDiskFull;

  /// No description provided for @errorDeviceFailed.
  ///
  /// In en, this message translates to:
  /// **'The GPU ran out of memory or its driver stopped.'**
  String get errorDeviceFailed;

  /// No description provided for @errorWrongPicture.
  ///
  /// In en, this message translates to:
  /// **'This GPU computes wrong pictures. Update the graphics driver.'**
  String get errorWrongPicture;

  /// No description provided for @smooth.
  ///
  /// In en, this message translates to:
  /// **'Smooth motion'**
  String get smooth;

  /// No description provided for @openFile.
  ///
  /// In en, this message translates to:
  /// **'Open file'**
  String get openFile;

  /// No description provided for @openLink.
  ///
  /// In en, this message translates to:
  /// **'Open link'**
  String get openLink;

  /// No description provided for @linkHint.
  ///
  /// In en, this message translates to:
  /// **'Link to a video'**
  String get linkHint;

  /// No description provided for @details.
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get details;

  /// No description provided for @rateChange.
  ///
  /// In en, this message translates to:
  /// **'{source} → {shown} fps'**
  String rateChange(String source, String shown);

  /// No description provided for @perNewFrame.
  ///
  /// In en, this message translates to:
  /// **'Per new frame'**
  String get perNewFrame;

  /// No description provided for @milliseconds.
  ///
  /// In en, this message translates to:
  /// **'{ms} ms'**
  String milliseconds(String ms);

  /// No description provided for @motion.
  ///
  /// In en, this message translates to:
  /// **'Frame rate'**
  String get motion;

  /// No description provided for @lastMinute.
  ///
  /// In en, this message translates to:
  /// **'Last minute. Below the line nothing is late'**
  String get lastMinute;

  /// No description provided for @opening.
  ///
  /// In en, this message translates to:
  /// **'Opening…'**
  String get opening;

  /// No description provided for @noPicture.
  ///
  /// In en, this message translates to:
  /// **'Sound only, no picture'**
  String get noPicture;

  /// No description provided for @enough.
  ///
  /// In en, this message translates to:
  /// **'The film already has {fps} fps, nothing to add'**
  String enough(String fps);

  /// No description provided for @notReady.
  ///
  /// In en, this message translates to:
  /// **'New frames took too long to begin, playing without them'**
  String get notReady;

  /// No description provided for @preparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing new frames'**
  String get preparing;

  /// No description provided for @byHand.
  ///
  /// In en, this message translates to:
  /// **'By hand'**
  String get byHand;

  /// No description provided for @byHandLevel.
  ///
  /// In en, this message translates to:
  /// **'By hand: {level}'**
  String byHandLevel(String level);

  /// No description provided for @pageVideos.
  ///
  /// In en, this message translates to:
  /// **'Videos on web pages'**
  String get pageVideos;

  /// No description provided for @pageVideosAbout.
  ///
  /// In en, this message translates to:
  /// **'The extension\'s button in the toolbar opens the switch for new frames'**
  String get pageVideosAbout;

  /// No description provided for @sites.
  ///
  /// In en, this message translates to:
  /// **'Sites where new frames start by themselves'**
  String get sites;

  /// No description provided for @desktop.
  ///
  /// In en, this message translates to:
  /// **'Desktop'**
  String get desktop;

  /// No description provided for @allLevels.
  ///
  /// In en, this message translates to:
  /// **'All levels'**
  String get allLevels;

  /// No description provided for @recommended.
  ///
  /// In en, this message translates to:
  /// **'Recommended'**
  String get recommended;

  /// No description provided for @loweredTo.
  ///
  /// In en, this message translates to:
  /// **'Now {level}, to keep up'**
  String loweredTo(String level);

  /// No description provided for @lessForGpu.
  ///
  /// In en, this message translates to:
  /// **'The GPU gave up. New frames go on with less for it to do'**
  String get lessForGpu;

  /// No description provided for @sameLevel.
  ///
  /// In en, this message translates to:
  /// **'Same as {presets}'**
  String sameLevel(String presets);

  /// No description provided for @handTooSlow.
  ///
  /// In en, this message translates to:
  /// **'This level takes longer than there is time here, so some frames are left out. A preset keeps up.'**
  String get handTooSlow;

  /// No description provided for @allTooSlow.
  ///
  /// In en, this message translates to:
  /// **'Even the fastest level takes longer than there is time here, so some frames are left out.'**
  String get allTooSlow;

  /// No description provided for @videosTooMuch.
  ///
  /// In en, this message translates to:
  /// **'The GPU makes new frames for two videos at once, more than it has time for.'**
  String get videosTooMuch;

  /// No description provided for @levelTooMuch.
  ///
  /// In en, this message translates to:
  /// **'This level is more than the GPU has time for, so some new frames are left out.'**
  String get levelTooMuch;

  /// No description provided for @framesLate.
  ///
  /// In en, this message translates to:
  /// **'Some pictures did not arrive in time.'**
  String get framesLate;

  /// No description provided for @useSmooth.
  ///
  /// In en, this message translates to:
  /// **'Switch to Smooth'**
  String get useSmooth;

  /// No description provided for @measuredOn.
  ///
  /// In en, this message translates to:
  /// **'Time per new frame on {gpu}'**
  String measuredOn(String gpu);

  /// No description provided for @processorLabel.
  ///
  /// In en, this message translates to:
  /// **'Device'**
  String get processorLabel;

  /// No description provided for @processorPath.
  ///
  /// In en, this message translates to:
  /// **'Computed by the processor, slower than a GPU and with more power.'**
  String get processorPath;

  /// No description provided for @processorHeavy.
  ///
  /// In en, this message translates to:
  /// **'New frames keep the processor busy for {percent}% of the time. A faster level draws less power.'**
  String processorHeavy(int percent);

  /// No description provided for @processorLevelTooMuch.
  ///
  /// In en, this message translates to:
  /// **'This level is more than the processor has time for, so some new frames are left out.'**
  String get processorLevelTooMuch;

  /// No description provided for @processorVideosTooMuch.
  ///
  /// In en, this message translates to:
  /// **'The processor makes new frames for two videos at once, more than it has time for.'**
  String get processorVideosTooMuch;

  /// No description provided for @processorHandTooSlow.
  ///
  /// In en, this message translates to:
  /// **'The processor is too slow for this level, so some new frames are left out. A preset suits it better.'**
  String get processorHandTooSlow;

  /// No description provided for @processorAllTooSlow.
  ///
  /// In en, this message translates to:
  /// **'The processor is too slow even for the fastest level, so some new frames are left out.'**
  String get processorAllTooSlow;

  /// No description provided for @processorSlower.
  ///
  /// In en, this message translates to:
  /// **'The processor is about {percent}% slower than when last measured; the presets were chosen anew'**
  String processorSlower(int percent);

  /// No description provided for @processorFaster.
  ///
  /// In en, this message translates to:
  /// **'The processor is about {percent}% faster than when last measured; the presets were chosen anew'**
  String processorFaster(int percent);

  /// No description provided for @processorSlowerReasons.
  ///
  /// In en, this message translates to:
  /// **'Usual reasons: the device runs on battery or saves power, or another program uses the processor.'**
  String get processorSlowerReasons;

  /// No description provided for @processorFailed.
  ///
  /// In en, this message translates to:
  /// **'The computation stopped, possibly for lack of memory.'**
  String get processorFailed;

  /// No description provided for @processorMissing.
  ///
  /// In en, this message translates to:
  /// **'There is no usable GPU, and the processor does not support AVX2. Update the graphics driver.'**
  String get processorMissing;

  /// No description provided for @heavy.
  ///
  /// In en, this message translates to:
  /// **'New frames keep the GPU busy for {percent}% of the time. A faster level draws less power.'**
  String heavy(int percent);

  /// No description provided for @tooSlow.
  ///
  /// In en, this message translates to:
  /// **'Too slow'**
  String get tooSlow;

  /// No description provided for @missedFrames.
  ///
  /// In en, this message translates to:
  /// **'Came too late'**
  String get missedFrames;

  /// No description provided for @lateBecause.
  ///
  /// In en, this message translates to:
  /// **'Page / GPU busy'**
  String get lateBecause;

  /// No description provided for @behindFilm.
  ///
  /// In en, this message translates to:
  /// **'Behind the film'**
  String get behindFilm;

  /// No description provided for @ownThread.
  ///
  /// In en, this message translates to:
  /// **'own thread'**
  String get ownThread;

  /// No description provided for @pageThread.
  ///
  /// In en, this message translates to:
  /// **'page'**
  String get pageThread;

  /// No description provided for @measuredBusy.
  ///
  /// In en, this message translates to:
  /// **'Time per new frame on {gpu}. The device was busy then, so it may be too long.'**
  String measuredBusy(String gpu);

  /// No description provided for @notSmooth.
  ///
  /// In en, this message translates to:
  /// **'New frames failed, playing without them'**
  String get notSmooth;

  /// No description provided for @smoothOn.
  ///
  /// In en, this message translates to:
  /// **'Smooth motion on'**
  String get smoothOn;

  /// No description provided for @smoothOff.
  ///
  /// In en, this message translates to:
  /// **'Smooth motion off'**
  String get smoothOff;

  /// No description provided for @playerEnded.
  ///
  /// In en, this message translates to:
  /// **'The player stopped unexpectedly.'**
  String get playerEnded;

  /// No description provided for @resume.
  ///
  /// In en, this message translates to:
  /// **'Continue from {time}'**
  String resume(String time);

  /// No description provided for @errorPlayerMissing.
  ///
  /// In en, this message translates to:
  /// **'The player mpv is not beside this program.'**
  String get errorPlayerMissing;

  /// No description provided for @errorNoWindow.
  ///
  /// In en, this message translates to:
  /// **'This desktop cannot show the player in the window. X11 or XWayland is needed.'**
  String get errorNoWindow;

  /// No description provided for @errorUnplayable.
  ///
  /// In en, this message translates to:
  /// **'This file or link cannot be played.'**
  String get errorUnplayable;

  /// No description provided for @errorUnplayableLink.
  ///
  /// In en, this message translates to:
  /// **'This link cannot be played. Pages of video sites need the program yt-dlp.'**
  String get errorUnplayableLink;

  /// No description provided for @errorUnplayablePage.
  ///
  /// In en, this message translates to:
  /// **'This link cannot be played. It has to lead to the video itself, not to the page of a video site.'**
  String get errorUnplayablePage;

  /// No description provided for @errorUntrusted.
  ///
  /// In en, this message translates to:
  /// **'The certificate of {site} is not valid. The link was not opened: somebody else could answer in its place.'**
  String errorUntrusted(String site);

  /// No description provided for @filmAsItIs.
  ///
  /// In en, this message translates to:
  /// **'Original'**
  String get filmAsItIs;

  /// No description provided for @halves.
  ///
  /// In en, this message translates to:
  /// **'Split view'**
  String get halves;

  /// No description provided for @rightHalf.
  ///
  /// In en, this message translates to:
  /// **'Right half'**
  String get rightHalf;

  /// No description provided for @halvesStay.
  ///
  /// In en, this message translates to:
  /// **'Computed once: the next time it plays at once.'**
  String get halvesStay;

  /// No description provided for @halvesWait.
  ///
  /// In en, this message translates to:
  /// **'This device is too slow to play while it computes. It plays from the beginning when all is computed.'**
  String get halvesWait;

  /// No description provided for @tryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get tryAgain;

  /// No description provided for @playDemo.
  ///
  /// In en, this message translates to:
  /// **'Play the demo'**
  String get playDemo;

  /// No description provided for @about.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  /// No description provided for @madeWith.
  ///
  /// In en, this message translates to:
  /// **'New frames by rife.cpp, playback by mpv.'**
  String get madeWith;

  /// No description provided for @aboutDemo.
  ///
  /// In en, this message translates to:
  /// **'The demo is an excerpt of Tears of Steel, smaller and without sound.'**
  String get aboutDemo;

  /// No description provided for @memc.
  ///
  /// In en, this message translates to:
  /// **'MEMC (built from published papers)'**
  String get memc;

  /// No description provided for @models.
  ///
  /// In en, this message translates to:
  /// **'Models'**
  String get models;

  /// No description provided for @modelsOffline.
  ///
  /// In en, this message translates to:
  /// **'GitHub cannot be reached: this is the list that came with the program.'**
  String get modelsOffline;

  /// No description provided for @builtIn.
  ///
  /// In en, this message translates to:
  /// **'Built in'**
  String get builtIn;

  /// No description provided for @installed.
  ///
  /// In en, this message translates to:
  /// **'Downloaded'**
  String get installed;

  /// No description provided for @notDownloaded.
  ///
  /// In en, this message translates to:
  /// **'Not downloaded'**
  String get notDownloaded;

  /// No description provided for @updateOf.
  ///
  /// In en, this message translates to:
  /// **'Update of {date}'**
  String updateOf(String date);

  /// No description provided for @needsVersion.
  ///
  /// In en, this message translates to:
  /// **'Needs RIFE Kit {version}'**
  String needsVersion(String version);

  /// No description provided for @use.
  ///
  /// In en, this message translates to:
  /// **'Use'**
  String get use;

  /// No description provided for @inUse.
  ///
  /// In en, this message translates to:
  /// **'In use'**
  String get inUse;

  /// No description provided for @download.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get download;

  /// No description provided for @update.
  ///
  /// In en, this message translates to:
  /// **'Update'**
  String get update;

  /// No description provided for @errorNoConnection.
  ///
  /// In en, this message translates to:
  /// **'The download failed. Check the connection and the proxy.'**
  String get errorNoConnection;

  /// No description provided for @errorDownloadDamaged.
  ///
  /// In en, this message translates to:
  /// **'The file arrived damaged and was deleted. Try again.'**
  String get errorDownloadDamaged;

  /// No description provided for @errorProgramTooOld.
  ///
  /// In en, this message translates to:
  /// **'This model needs a newer RIFE Kit.'**
  String get errorProgramTooOld;

  /// No description provided for @errorCurlMissing.
  ///
  /// In en, this message translates to:
  /// **'Downloads need the program curl.'**
  String get errorCurlMissing;

  /// No description provided for @thisDevice.
  ///
  /// In en, this message translates to:
  /// **'This device'**
  String get thisDevice;

  /// No description provided for @player.
  ///
  /// In en, this message translates to:
  /// **'Player'**
  String get player;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @settingsMenu.
  ///
  /// In en, this message translates to:
  /// **'Settings…'**
  String get settingsMenu;

  /// No description provided for @fileMenu.
  ///
  /// In en, this message translates to:
  /// **'File'**
  String get fileMenu;

  /// No description provided for @openMenu.
  ///
  /// In en, this message translates to:
  /// **'Open…'**
  String get openMenu;

  /// No description provided for @viewMenu.
  ///
  /// In en, this message translates to:
  /// **'View'**
  String get viewMenu;

  /// No description provided for @windowMenu.
  ///
  /// In en, this message translates to:
  /// **'Window'**
  String get windowMenu;

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// No description provided for @openWith.
  ///
  /// In en, this message translates to:
  /// **'Open with'**
  String get openWith;

  /// No description provided for @runsHere.
  ///
  /// In en, this message translates to:
  /// **'RIFE runs here'**
  String get runsHere;

  /// No description provided for @cannotRun.
  ///
  /// In en, this message translates to:
  /// **'RIFE cannot run here: {reason}'**
  String cannotRun(String reason);

  /// No description provided for @measuring.
  ///
  /// In en, this message translates to:
  /// **'Measuring'**
  String get measuring;

  /// No description provided for @measure.
  ///
  /// In en, this message translates to:
  /// **'Measure'**
  String get measure;

  /// No description provided for @compiling.
  ///
  /// In en, this message translates to:
  /// **'Compiling {done} / {needed}'**
  String compiling(int done, int needed);

  /// No description provided for @measuringNow.
  ///
  /// In en, this message translates to:
  /// **'Measuring'**
  String get measuringNow;

  /// No description provided for @prepared.
  ///
  /// In en, this message translates to:
  /// **'Ready'**
  String get prepared;

  /// No description provided for @notMeasured.
  ///
  /// In en, this message translates to:
  /// **'Not measured'**
  String get notMeasured;

  /// No description provided for @stop.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get stop;

  /// No description provided for @measuredAt.
  ///
  /// In en, this message translates to:
  /// **'measured {time}'**
  String measuredAt(String time);

  /// No description provided for @memoryNow.
  ///
  /// In en, this message translates to:
  /// **'Memory {rate} GB/s'**
  String memoryNow(String rate);

  /// No description provided for @slowerPresets.
  ///
  /// In en, this message translates to:
  /// **'The GPU is about {percent}% slower than when last measured; the presets were chosen anew'**
  String slowerPresets(int percent);

  /// No description provided for @fasterPresets.
  ///
  /// In en, this message translates to:
  /// **'The GPU is about {percent}% faster than when last measured; the presets were chosen anew'**
  String fasterPresets(int percent);

  /// No description provided for @slowerReasons.
  ///
  /// In en, this message translates to:
  /// **'Usual reasons: the device runs on battery or saves power, or another program uses the GPU.'**
  String get slowerReasons;

  /// No description provided for @measureAgain.
  ///
  /// In en, this message translates to:
  /// **'Measure again'**
  String get measureAgain;

  /// No description provided for @busyWhenMeasured.
  ///
  /// In en, this message translates to:
  /// **'The device was busy while it was measured.'**
  String get busyWhenMeasured;

  /// No description provided for @copyForIssue.
  ///
  /// In en, this message translates to:
  /// **'Copy as text'**
  String get copyForIssue;

  /// No description provided for @copied.
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get copied;

  /// No description provided for @p99Ms.
  ///
  /// In en, this message translates to:
  /// **'P99 ms'**
  String get p99Ms;

  /// No description provided for @p99About.
  ///
  /// In en, this message translates to:
  /// **'Time per new frame when 24 fps become 60. Two lie between the same source frames, and each counts with half of what both take together. The first takes most of it, the second shares its work. 99 of 100 are no longer'**
  String get p99About;

  /// No description provided for @tableAbout.
  ///
  /// In en, this message translates to:
  /// **'Blue labels: the levels of the three presets at {fps} fps. P99: 99% of the new frames take no longer, 24 to 60 fps'**
  String tableAbout(String fps);

  /// No description provided for @levelEmpty.
  ///
  /// In en, this message translates to:
  /// **'Not timed, no preset needs it'**
  String get levelEmpty;

  /// No description provided for @rateAbout.
  ///
  /// In en, this message translates to:
  /// **'Whether a film with 24 frames per second can be shown with {fps}'**
  String rateAbout(String fps);

  /// No description provided for @levelTimes.
  ///
  /// In en, this message translates to:
  /// **'Mean {ms} ms, {count} new frames per second'**
  String levelTimes(String ms, int count);

  /// No description provided for @levelFollows.
  ///
  /// In en, this message translates to:
  /// **'Not timed, follows from the other levels'**
  String get levelFollows;

  /// No description provided for @levelUnknown.
  ///
  /// In en, this message translates to:
  /// **'Not timed'**
  String get levelUnknown;

  /// No description provided for @allPresets.
  ///
  /// In en, this message translates to:
  /// **'All presets'**
  String get allPresets;

  /// No description provided for @levelsKeepUp.
  ///
  /// In en, this message translates to:
  /// **'All levels keep up at {fps} fps'**
  String levelsKeepUp(String fps);

  /// No description provided for @levelsTooSlow.
  ///
  /// In en, this message translates to:
  /// **'No level keeps up at {fps} fps'**
  String levelsTooSlow(String fps);

  /// No description provided for @yes.
  ///
  /// In en, this message translates to:
  /// **'Keeps up'**
  String get yes;

  /// No description provided for @no.
  ///
  /// In en, this message translates to:
  /// **'Does not keep up'**
  String get no;

  /// No description provided for @unknown.
  ///
  /// In en, this message translates to:
  /// **'Unknown'**
  String get unknown;

  /// No description provided for @basicRates.
  ///
  /// In en, this message translates to:
  /// **'Measured'**
  String get basicRates;

  /// No description provided for @memoryRead.
  ///
  /// In en, this message translates to:
  /// **'Memory, read'**
  String get memoryRead;

  /// No description provided for @memoryWrite.
  ///
  /// In en, this message translates to:
  /// **'Memory, write'**
  String get memoryWrite;

  /// No description provided for @memoryCopy.
  ///
  /// In en, this message translates to:
  /// **'Memory, copy'**
  String get memoryCopy;

  /// No description provided for @arithmetic.
  ///
  /// In en, this message translates to:
  /// **'Arithmetic, {type}'**
  String arithmetic(String type);

  /// No description provided for @matrixArithmetic.
  ///
  /// In en, this message translates to:
  /// **'Matrix units, {type}'**
  String matrixArithmetic(String type);

  /// No description provided for @imageSamples.
  ///
  /// In en, this message translates to:
  /// **'Image samples'**
  String get imageSamples;

  /// No description provided for @kind.
  ///
  /// In en, this message translates to:
  /// **'Kind'**
  String get kind;

  /// No description provided for @memory.
  ///
  /// In en, this message translates to:
  /// **'Memory'**
  String get memory;

  /// No description provided for @shared.
  ///
  /// In en, this message translates to:
  /// **', shared'**
  String get shared;

  /// No description provided for @driver.
  ///
  /// In en, this message translates to:
  /// **'Driver'**
  String get driver;

  /// No description provided for @discrete.
  ///
  /// In en, this message translates to:
  /// **'Graphics card'**
  String get discrete;

  /// No description provided for @integrated.
  ///
  /// In en, this message translates to:
  /// **'In the processor'**
  String get integrated;

  /// No description provided for @virtualGpu.
  ///
  /// In en, this message translates to:
  /// **'Virtual'**
  String get virtualGpu;

  /// No description provided for @cpuKind.
  ///
  /// In en, this message translates to:
  /// **'Processor, no GPU'**
  String get cpuKind;

  /// No description provided for @whatIsUsed.
  ///
  /// In en, this message translates to:
  /// **'What the engine uses'**
  String get whatIsUsed;

  /// No description provided for @pathMatrix.
  ///
  /// In en, this message translates to:
  /// **'Computes on the matrix units ({shape}), the fastest way.'**
  String pathMatrix(String shape);

  /// No description provided for @pathNpu.
  ///
  /// In en, this message translates to:
  /// **'Computes on the GPU and the NPU together, the fastest way.'**
  String get pathNpu;

  /// No description provided for @pathWithoutNpu.
  ///
  /// In en, this message translates to:
  /// **'Computes on the GPU alone, without the NPU.'**
  String get pathWithoutNpu;

  /// No description provided for @pathPlainUnused.
  ///
  /// In en, this message translates to:
  /// **'Computes in plain arithmetic, which takes 1.2 to 1.5 times as long. The engine cannot use these matrix units yet.'**
  String get pathPlainUnused;

  /// No description provided for @pathPlain.
  ///
  /// In en, this message translates to:
  /// **'Computes in plain arithmetic, which takes 1.2 to 1.5 times as long as matrix units.'**
  String get pathPlain;

  /// No description provided for @pathFp32.
  ///
  /// In en, this message translates to:
  /// **'Computes in plain 32-bit arithmetic: this GPU has neither matrix units nor 16-bit arithmetic.'**
  String get pathFp32;

  /// No description provided for @featureFp16.
  ///
  /// In en, this message translates to:
  /// **'16-bit arithmetic'**
  String get featureFp16;

  /// No description provided for @featureFp16Storage.
  ///
  /// In en, this message translates to:
  /// **'16-bit values in memory'**
  String get featureFp16Storage;

  /// No description provided for @featureMatrix.
  ///
  /// In en, this message translates to:
  /// **'Matrix units'**
  String get featureMatrix;

  /// No description provided for @featureMatrixInt8.
  ///
  /// In en, this message translates to:
  /// **'8-bit matrix units'**
  String get featureMatrixInt8;

  /// No description provided for @featureCubic.
  ///
  /// In en, this message translates to:
  /// **'Cubic sampler'**
  String get featureCubic;

  /// No description provided for @featureOnChip.
  ///
  /// In en, this message translates to:
  /// **'On-chip memory'**
  String get featureOnChip;

  /// No description provided for @featureSubgroups.
  ///
  /// In en, this message translates to:
  /// **'SIMD width'**
  String get featureSubgroups;

  /// No description provided for @featureTimestamps.
  ///
  /// In en, this message translates to:
  /// **'GPU timer'**
  String get featureTimestamps;

  /// No description provided for @featureDsp.
  ///
  /// In en, this message translates to:
  /// **'NPU'**
  String get featureDsp;

  /// No description provided for @featureVectors.
  ///
  /// In en, this message translates to:
  /// **'256-bit vectors'**
  String get featureVectors;

  /// No description provided for @featureCores.
  ///
  /// In en, this message translates to:
  /// **'Cores'**
  String get featureCores;

  /// No description provided for @useYes.
  ///
  /// In en, this message translates to:
  /// **'Used'**
  String get useYes;

  /// No description provided for @useOnRequest.
  ///
  /// In en, this message translates to:
  /// **'Optional'**
  String get useOnRequest;

  /// No description provided for @useNo.
  ///
  /// In en, this message translates to:
  /// **'Not used'**
  String get useNo;

  /// No description provided for @useMissing.
  ///
  /// In en, this message translates to:
  /// **'Missing'**
  String get useMissing;

  /// No description provided for @useAbsent.
  ///
  /// In en, this message translates to:
  /// **'Not present'**
  String get useAbsent;

  /// No description provided for @off.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get off;

  /// No description provided for @on.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get on;

  /// No description provided for @onOff.
  ///
  /// In en, this message translates to:
  /// **'On and off'**
  String get onOff;

  /// No description provided for @reset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get reset;

  /// No description provided for @less.
  ///
  /// In en, this message translates to:
  /// **'Less: {name}'**
  String less(String name);

  /// No description provided for @more.
  ///
  /// In en, this message translates to:
  /// **'More: {name}'**
  String more(String name);

  /// No description provided for @position.
  ///
  /// In en, this message translates to:
  /// **'Position'**
  String get position;

  /// No description provided for @newFrames.
  ///
  /// In en, this message translates to:
  /// **'New frames'**
  String get newFrames;

  /// No description provided for @perSecond.
  ///
  /// In en, this message translates to:
  /// **'{count} per second'**
  String perSecond(String count);

  /// No description provided for @framesPerSecond.
  ///
  /// In en, this message translates to:
  /// **'fps'**
  String get framesPerSecond;

  /// No description provided for @ofMilliseconds.
  ///
  /// In en, this message translates to:
  /// **'{ms} of {allowed} ms'**
  String ofMilliseconds(String ms, String allowed);

  /// No description provided for @droppedFrames.
  ///
  /// In en, this message translates to:
  /// **'Dropped in total'**
  String get droppedFrames;

  /// No description provided for @video.
  ///
  /// In en, this message translates to:
  /// **'Video'**
  String get video;

  /// No description provided for @decoder.
  ///
  /// In en, this message translates to:
  /// **'Decoding'**
  String get decoder;

  /// No description provided for @cpuKindShort.
  ///
  /// In en, this message translates to:
  /// **'Processor'**
  String get cpuKindShort;

  /// No description provided for @subtitles.
  ///
  /// In en, this message translates to:
  /// **'Subtitles'**
  String get subtitles;

  /// No description provided for @playback.
  ///
  /// In en, this message translates to:
  /// **'Playback'**
  String get playback;

  /// No description provided for @chapters.
  ///
  /// In en, this message translates to:
  /// **'Chapters'**
  String get chapters;

  /// No description provided for @chapter.
  ///
  /// In en, this message translates to:
  /// **'Chapter {number}'**
  String chapter(int number);

  /// No description provided for @picture.
  ///
  /// In en, this message translates to:
  /// **'Picture'**
  String get picture;

  /// No description provided for @videos.
  ///
  /// In en, this message translates to:
  /// **'Videos'**
  String get videos;

  /// No description provided for @keys.
  ///
  /// In en, this message translates to:
  /// **'Keys'**
  String get keys;

  /// No description provided for @moreControls.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get moreControls;

  /// No description provided for @performance.
  ///
  /// In en, this message translates to:
  /// **'Performance'**
  String get performance;

  /// No description provided for @track.
  ///
  /// In en, this message translates to:
  /// **'Track {number}'**
  String track(int number);

  /// No description provided for @noSound.
  ///
  /// In en, this message translates to:
  /// **'The video has no sound'**
  String get noSound;

  /// No description provided for @addSound.
  ///
  /// In en, this message translates to:
  /// **'Add a sound file'**
  String get addSound;

  /// No description provided for @addSubtitles.
  ///
  /// In en, this message translates to:
  /// **'Add a subtitle file'**
  String get addSubtitles;

  /// No description provided for @volume.
  ///
  /// In en, this message translates to:
  /// **'Volume'**
  String get volume;

  /// No description provided for @mute.
  ///
  /// In en, this message translates to:
  /// **'Mute'**
  String get mute;

  /// No description provided for @muted.
  ///
  /// In en, this message translates to:
  /// **'Muted'**
  String get muted;

  /// No description provided for @soundOn.
  ///
  /// In en, this message translates to:
  /// **'Sound on'**
  String get soundOn;

  /// No description provided for @boost.
  ///
  /// In en, this message translates to:
  /// **'Volume beyond 100%'**
  String get boost;

  /// No description provided for @soundDelay.
  ///
  /// In en, this message translates to:
  /// **'Sound delay'**
  String get soundDelay;

  /// No description provided for @subtitleDelay.
  ///
  /// In en, this message translates to:
  /// **'Subtitle delay'**
  String get subtitleDelay;

  /// No description provided for @secondsText.
  ///
  /// In en, this message translates to:
  /// **'{seconds} s'**
  String secondsText(String seconds);

  /// No description provided for @size.
  ///
  /// In en, this message translates to:
  /// **'Size'**
  String get size;

  /// No description provided for @height.
  ///
  /// In en, this message translates to:
  /// **'Height'**
  String get height;

  /// No description provided for @speed.
  ///
  /// In en, this message translates to:
  /// **'Speed'**
  String get speed;

  /// No description provided for @oneFrame.
  ///
  /// In en, this message translates to:
  /// **'One frame'**
  String get oneFrame;

  /// No description provided for @repeat.
  ///
  /// In en, this message translates to:
  /// **'Repeat'**
  String get repeat;

  /// No description provided for @repeatVideo.
  ///
  /// In en, this message translates to:
  /// **'Repeat the video'**
  String get repeatVideo;

  /// No description provided for @repeatSection.
  ///
  /// In en, this message translates to:
  /// **'Repeat a section: start, end, off'**
  String get repeatSection;

  /// No description provided for @sectionFrom.
  ///
  /// In en, this message translates to:
  /// **'Repeat from here'**
  String get sectionFrom;

  /// No description provided for @sectionTo.
  ///
  /// In en, this message translates to:
  /// **'Repeat up to here'**
  String get sectionTo;

  /// No description provided for @sectionOff.
  ///
  /// In en, this message translates to:
  /// **'End the section'**
  String get sectionOff;

  /// No description provided for @aspect.
  ///
  /// In en, this message translates to:
  /// **'Aspect ratio'**
  String get aspect;

  /// No description provided for @cropBars.
  ///
  /// In en, this message translates to:
  /// **'Cut off black bars, picture in'**
  String get cropBars;

  /// No description provided for @fillWindow.
  ///
  /// In en, this message translates to:
  /// **'Fill the window'**
  String get fillWindow;

  /// No description provided for @rotation.
  ///
  /// In en, this message translates to:
  /// **'Rotation'**
  String get rotation;

  /// No description provided for @screenshot.
  ///
  /// In en, this message translates to:
  /// **'Screenshot'**
  String get screenshot;

  /// No description provided for @screenshotFilm.
  ///
  /// In en, this message translates to:
  /// **'Screenshot without subtitles'**
  String get screenshotFilm;

  /// No description provided for @withSubtitles.
  ///
  /// In en, this message translates to:
  /// **'With subtitles'**
  String get withSubtitles;

  /// No description provided for @filmOnly.
  ///
  /// In en, this message translates to:
  /// **'Without'**
  String get filmOnly;

  /// No description provided for @savedAs.
  ///
  /// In en, this message translates to:
  /// **'Saved in Pictures: {name}'**
  String savedAs(String name);

  /// No description provided for @notSaved.
  ///
  /// In en, this message translates to:
  /// **'The screenshot could not be saved'**
  String get notSaved;

  /// No description provided for @inFolder.
  ///
  /// In en, this message translates to:
  /// **'In this folder'**
  String get inFolder;

  /// No description provided for @recentlyOpened.
  ///
  /// In en, this message translates to:
  /// **'Recently opened'**
  String get recentlyOpened;

  /// No description provided for @previousVideo.
  ///
  /// In en, this message translates to:
  /// **'Previous video'**
  String get previousVideo;

  /// No description provided for @nextVideo.
  ///
  /// In en, this message translates to:
  /// **'Next video'**
  String get nextVideo;

  /// No description provided for @previousNextVideo.
  ///
  /// In en, this message translates to:
  /// **'Previous, next video'**
  String get previousNextVideo;

  /// No description provided for @playPause.
  ///
  /// In en, this message translates to:
  /// **'Play, pause'**
  String get playPause;

  /// No description provided for @jumpBy.
  ///
  /// In en, this message translates to:
  /// **'Jump {seconds} s'**
  String jumpBy(int seconds);

  /// No description provided for @speedTwofold.
  ///
  /// In en, this message translates to:
  /// **'Half, double speed'**
  String get speedTwofold;

  /// No description provided for @speedNormal.
  ///
  /// In en, this message translates to:
  /// **'Normal speed'**
  String get speedNormal;

  /// No description provided for @nextTrack.
  ///
  /// In en, this message translates to:
  /// **'Next track'**
  String get nextTrack;

  /// No description provided for @fullScreen.
  ///
  /// In en, this message translates to:
  /// **'Full screen'**
  String get fullScreen;

  /// No description provided for @leaveFullScreen.
  ///
  /// In en, this message translates to:
  /// **'Leave full screen'**
  String get leaveFullScreen;

  /// No description provided for @smallWindow.
  ///
  /// In en, this message translates to:
  /// **'Small window on top'**
  String get smallWindow;

  /// No description provided for @smallAtHome.
  ///
  /// In en, this message translates to:
  /// **'Go on in a small window on the home screen'**
  String get smallAtHome;

  /// No description provided for @normalWindow.
  ///
  /// In en, this message translates to:
  /// **'Normal window'**
  String get normalWindow;

  /// No description provided for @openCopied.
  ///
  /// In en, this message translates to:
  /// **'Open a copied link'**
  String get openCopied;

  /// No description provided for @closeVideo.
  ///
  /// In en, this message translates to:
  /// **'Close the video'**
  String get closeVideo;

  /// No description provided for @leave.
  ///
  /// In en, this message translates to:
  /// **'Close the panel, leave full screen'**
  String get leave;

  /// No description provided for @bottom.
  ///
  /// In en, this message translates to:
  /// **'Bottom'**
  String get bottom;

  /// No description provided for @top.
  ///
  /// In en, this message translates to:
  /// **'Top'**
  String get top;

  /// No description provided for @copyPicture.
  ///
  /// In en, this message translates to:
  /// **'Copy the picture'**
  String get copyPicture;

  /// No description provided for @pictureCopied.
  ///
  /// In en, this message translates to:
  /// **'Picture copied'**
  String get pictureCopied;

  /// No description provided for @notCopied.
  ///
  /// In en, this message translates to:
  /// **'The picture could not be copied'**
  String get notCopied;

  /// No description provided for @windowOnTop.
  ///
  /// In en, this message translates to:
  /// **'Window on top'**
  String get windowOnTop;

  /// No description provided for @showInFolder.
  ///
  /// In en, this message translates to:
  /// **'Show in folder'**
  String get showInFolder;

  /// No description provided for @fileDetails.
  ///
  /// In en, this message translates to:
  /// **'File details'**
  String get fileDetails;

  /// No description provided for @adjust.
  ///
  /// In en, this message translates to:
  /// **'Adjust…'**
  String get adjust;

  /// No description provided for @fileName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get fileName;

  /// No description provided for @folder.
  ///
  /// In en, this message translates to:
  /// **'Folder'**
  String get folder;

  /// No description provided for @length.
  ///
  /// In en, this message translates to:
  /// **'Length'**
  String get length;

  /// No description provided for @container.
  ///
  /// In en, this message translates to:
  /// **'Container'**
  String get container;

  /// No description provided for @bitrate.
  ///
  /// In en, this message translates to:
  /// **'Bit rate'**
  String get bitrate;

  /// No description provided for @channels.
  ///
  /// In en, this message translates to:
  /// **'{count} channels'**
  String channels(int count);

  /// No description provided for @opened.
  ///
  /// In en, this message translates to:
  /// **'Opened in this page'**
  String get opened;

  /// No description provided for @browser.
  ///
  /// In en, this message translates to:
  /// **'Browser'**
  String get browser;

  /// No description provided for @staysHere.
  ///
  /// In en, this message translates to:
  /// **'It plays on this device and is not uploaded'**
  String get staysHere;

  /// No description provided for @madeWithBrowser.
  ///
  /// In en, this message translates to:
  /// **'New frames by rife.cpp in your browser. Videos are not uploaded.'**
  String get madeWithBrowser;

  /// No description provided for @errorUnknownFormat.
  ///
  /// In en, this message translates to:
  /// **'This browser does not know the format of this file. MP4 with H.264 and WebM usually play; HEVC depends on browser and GPU. RIFE Kit for computers plays nearly everything.'**
  String get errorUnknownFormat;

  /// No description provided for @errorCodecUnknown.
  ///
  /// In en, this message translates to:
  /// **'This browser cannot decode this video. The program can.'**
  String get errorCodecUnknown;

  /// No description provided for @errorSoundUnknown.
  ///
  /// In en, this message translates to:
  /// **'This browser cannot take over the sound of this video. The program can.'**
  String get errorSoundUnknown;

  /// No description provided for @errorNoWebGpu.
  ///
  /// In en, this message translates to:
  /// **'This browser offers no WebGPU, which new frames need. Use a current browser and update the graphics driver.'**
  String get errorNoWebGpu;

  /// No description provided for @errorNotReadable.
  ///
  /// In en, this message translates to:
  /// **'The site does not let other pages read this video, playing without new frames'**
  String get errorNotReadable;

  /// No description provided for @pathBrowser.
  ///
  /// In en, this message translates to:
  /// **'Computes in plain arithmetic. Browsers cannot use the matrix units of a GPU; RIFE Kit for computers is faster.'**
  String get pathBrowser;

  /// No description provided for @featureSmallImages.
  ///
  /// In en, this message translates to:
  /// **'Writes 16-bit images'**
  String get featureSmallImages;

  /// No description provided for @featureGroupMemory.
  ///
  /// In en, this message translates to:
  /// **'Workgroup memory'**
  String get featureGroupMemory;

  /// No description provided for @featureSharedIn.
  ///
  /// In en, this message translates to:
  /// **'Values that a workgroup shares lie in'**
  String get featureSharedIn;

  /// No description provided for @gigabytes.
  ///
  /// In en, this message translates to:
  /// **'{size} GB'**
  String gigabytes(String size);

  /// No description provided for @tuning.
  ///
  /// In en, this message translates to:
  /// **'Tuning for this GPU'**
  String get tuning;

  /// No description provided for @tuningAbout.
  ///
  /// In en, this message translates to:
  /// **'Finds the fastest way for every layer of the network on this GPU. The picture stays the same, new frames come up to a few percent faster. Takes one to a few minutes; close games and videos first, and plug a laptop in.'**
  String get tuningAbout;

  /// No description provided for @tuningHint.
  ///
  /// In en, this message translates to:
  /// **'Tune once: up to a few percent faster'**
  String get tuningHint;

  /// No description provided for @tune.
  ///
  /// In en, this message translates to:
  /// **'Tune'**
  String get tune;

  /// No description provided for @tuneAgain.
  ///
  /// In en, this message translates to:
  /// **'Tune again'**
  String get tuneAgain;

  /// No description provided for @tuneReset.
  ///
  /// In en, this message translates to:
  /// **'Back to default'**
  String get tuneReset;

  /// No description provided for @tuningGain.
  ///
  /// In en, this message translates to:
  /// **'{size} {level}: {before} → {after} ms per new frame'**
  String tuningGain(String size, String level, String before, String after);

  /// No description provided for @tuningNothing.
  ///
  /// In en, this message translates to:
  /// **'Done: the default is the fastest here already.'**
  String get tuningNothing;

  /// No description provided for @tuningOld.
  ///
  /// In en, this message translates to:
  /// **'The driver or RIFE Kit has changed, so the earlier result is not used any more.'**
  String get tuningOld;

  /// No description provided for @errorDeviceBusy.
  ///
  /// In en, this message translates to:
  /// **'Other programs are using the GPU. Nothing has changed; close them and try again.'**
  String get errorDeviceBusy;

  /// No description provided for @speedQuestion.
  ///
  /// In en, this message translates to:
  /// **'Send these results to us, to help make it faster?'**
  String get speedQuestion;

  /// No description provided for @dontSend.
  ///
  /// In en, this message translates to:
  /// **'No thanks'**
  String get dontSend;

  /// No description provided for @sendAlways.
  ///
  /// In en, this message translates to:
  /// **'Send automatically from now on'**
  String get sendAlways;

  /// No description provided for @speedContent.
  ///
  /// In en, this message translates to:
  /// **'See what is sent'**
  String get speedContent;

  /// No description provided for @speedIsSent.
  ///
  /// In en, this message translates to:
  /// **'Only this is sent: no log, no names of files, no addresses.'**
  String get speedIsSent;

  /// No description provided for @sendSpeeds.
  ///
  /// In en, this message translates to:
  /// **'Send speed test results'**
  String get sendSpeeds;

  /// No description provided for @sendReport.
  ///
  /// In en, this message translates to:
  /// **'Send report'**
  String get sendReport;

  /// No description provided for @whatHappened.
  ///
  /// In en, this message translates to:
  /// **'What happened? (optional)'**
  String get whatHappened;

  /// No description provided for @whatIsSent.
  ///
  /// In en, this message translates to:
  /// **'This is sent. No names of files, no paths, no user name, no address or title of a video. Open a line to read it.'**
  String get whatIsSent;

  /// No description provided for @sitesAreSent.
  ///
  /// In en, this message translates to:
  /// **'Of videos on web pages the name of the site goes along, as in www.example.com.'**
  String get sitesAreSent;

  /// No description provided for @reportLog.
  ///
  /// In en, this message translates to:
  /// **'Log'**
  String get reportLog;

  /// No description provided for @reportTest.
  ///
  /// In en, this message translates to:
  /// **'Last speed test'**
  String get reportTest;

  /// No description provided for @reportVersions.
  ///
  /// In en, this message translates to:
  /// **'Versions'**
  String get reportVersions;

  /// No description provided for @whereItGoes.
  ///
  /// In en, this message translates to:
  /// **'It goes to the server of the developer of RIFE Kit and is deleted after 180 days.'**
  String get whereItGoes;

  /// No description provided for @send.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get send;

  /// No description provided for @sending.
  ///
  /// In en, this message translates to:
  /// **'Sending…'**
  String get sending;

  /// No description provided for @reportBusy.
  ///
  /// In en, this message translates to:
  /// **'Too many reports are arriving. Try again in an hour.'**
  String get reportBusy;

  /// No description provided for @reportRefused.
  ///
  /// In en, this message translates to:
  /// **'The server did not take the report.'**
  String get reportRefused;

  /// No description provided for @reportNoConnection.
  ///
  /// In en, this message translates to:
  /// **'Not sent: the server cannot be reached. Check the network and try again.'**
  String get reportNoConnection;

  /// No description provided for @reportSent.
  ///
  /// In en, this message translates to:
  /// **'Sent'**
  String get reportSent;

  /// No description provided for @copy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get copy;

  /// No description provided for @openIssue.
  ///
  /// In en, this message translates to:
  /// **'Open an issue'**
  String get openIssue;

  /// No description provided for @crashed.
  ///
  /// In en, this message translates to:
  /// **'RIFE Kit did not close properly last time.'**
  String get crashed;

  /// No description provided for @setUpPlayers.
  ///
  /// In en, this message translates to:
  /// **'Set up players'**
  String get setUpPlayers;

  /// No description provided for @setUpPlayersAbout.
  ///
  /// In en, this message translates to:
  /// **'New frames in the player that you have, such as mpv-lazy or PotPlayer'**
  String get setUpPlayersAbout;

  /// No description provided for @noPlayers.
  ///
  /// In en, this message translates to:
  /// **'No player was found.'**
  String get noPlayers;

  /// No description provided for @chooseFolder.
  ///
  /// In en, this message translates to:
  /// **'Choose a folder'**
  String get chooseFolder;

  /// No description provided for @chooseFolderAbout.
  ///
  /// In en, this message translates to:
  /// **'If your player is missing here'**
  String get chooseFolderAbout;

  /// No description provided for @noPlayerThere.
  ///
  /// In en, this message translates to:
  /// **'There is no player in this folder that RIFE Kit knows.'**
  String get noPlayerThere;

  /// No description provided for @setUp.
  ///
  /// In en, this message translates to:
  /// **'Set up'**
  String get setUp;

  /// No description provided for @setUpPlayer.
  ///
  /// In en, this message translates to:
  /// **'Set up {name}'**
  String setUpPlayer(String name);

  /// No description provided for @renew.
  ///
  /// In en, this message translates to:
  /// **'Update'**
  String get renew;

  /// No description provided for @change.
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get change;

  /// No description provided for @check.
  ///
  /// In en, this message translates to:
  /// **'Check'**
  String get check;

  /// No description provided for @restore.
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get restore;

  /// No description provided for @restorePlayer.
  ///
  /// In en, this message translates to:
  /// **'Restore {name}'**
  String restorePlayer(String name);

  /// No description provided for @apply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get apply;

  /// No description provided for @playerReady.
  ///
  /// In en, this message translates to:
  /// **'Found, can be set up'**
  String get playerReady;

  /// No description provided for @playerSetUp.
  ///
  /// In en, this message translates to:
  /// **'Set up'**
  String get playerSetUp;

  /// No description provided for @playerUpdate.
  ///
  /// In en, this message translates to:
  /// **'Set up; RIFE Kit has a newer version for it'**
  String get playerUpdate;

  /// No description provided for @playerUnfinished.
  ///
  /// In en, this message translates to:
  /// **'The setup was interrupted. Restore the player first.'**
  String get playerUnfinished;

  /// No description provided for @playerWorking.
  ///
  /// In en, this message translates to:
  /// **'Playing a short test clip. The first time takes up to a few minutes.'**
  String get playerWorking;

  /// No description provided for @playerWorks.
  ///
  /// In en, this message translates to:
  /// **'It works: the test clip had {count} new frames'**
  String playerWorks(int count);

  /// No description provided for @playerKey.
  ///
  /// In en, this message translates to:
  /// **'{key} turns new frames on and off'**
  String playerKey(String key);

  /// No description provided for @playerStatusKey.
  ///
  /// In en, this message translates to:
  /// **'{key} shows what they do'**
  String playerStatusKey(String key);

  /// No description provided for @otherScript.
  ///
  /// In en, this message translates to:
  /// **'{name} starts with every video. Only one script can make new frames at a time.'**
  String otherScript(String name);

  /// No description provided for @otherReplaced.
  ///
  /// In en, this message translates to:
  /// **'{name} makes way for it while RIFE runs; it stays in place.'**
  String otherReplaced(String name);

  /// No description provided for @otherStays.
  ///
  /// In en, this message translates to:
  /// **'{name} starts as before; the key switches to RIFE.'**
  String otherStays(String name);

  /// No description provided for @needsVapourSynth.
  ///
  /// In en, this message translates to:
  /// **'This version lacks VapourSynth. Of mpv-lazy take the package without \"noVS\" in its name.'**
  String get needsVapourSynth;

  /// No description provided for @needsPluginFolder.
  ///
  /// In en, this message translates to:
  /// **'It has no folder vs-plugins; its version is not supported.'**
  String get needsPluginFolder;

  /// No description provided for @needsSettings.
  ///
  /// In en, this message translates to:
  /// **'It has no folder portable_config beside it.'**
  String get needsSettings;

  /// No description provided for @needsRegistry.
  ///
  /// In en, this message translates to:
  /// **'It keeps its settings in an INI file, which is not supported yet. Turn that off in its preferences (\"Store settings into .ini file\") and look again.'**
  String get needsRegistry;

  /// No description provided for @needsScripts.
  ///
  /// In en, this message translates to:
  /// **'Scripts are turned off in its settings (load-scripts=no).'**
  String get needsScripts;

  /// No description provided for @setUpByNewer.
  ///
  /// In en, this message translates to:
  /// **'A newer RIFE Kit has set it up.'**
  String get setUpByNewer;

  /// No description provided for @noSafeWay.
  ///
  /// In en, this message translates to:
  /// **'RIFE Kit cannot set this player up yet.'**
  String get noSafeWay;

  /// No description provided for @speedOrQuality.
  ///
  /// In en, this message translates to:
  /// **'Speed or quality'**
  String get speedOrQuality;

  /// No description provided for @whenItRuns.
  ///
  /// In en, this message translates to:
  /// **'New frames'**
  String get whenItRuns;

  /// No description provided for @startAlways.
  ///
  /// In en, this message translates to:
  /// **'With every video'**
  String get startAlways;

  /// No description provided for @startWithKey.
  ///
  /// In en, this message translates to:
  /// **'After pressing the key'**
  String get startWithKey;

  /// No description provided for @startInMenu.
  ///
  /// In en, this message translates to:
  /// **'After turning it on in its menu'**
  String get startInMenu;

  /// No description provided for @playerMenu.
  ///
  /// In en, this message translates to:
  /// **'\"Enable VapourSynth processing\" in its menu turns new frames on and off'**
  String get playerMenu;

  /// No description provided for @filesAdded.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 new file} other{{count} new files}}'**
  String filesAdded(int count);

  /// No description provided for @filesChanged.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 file changed} other{{count} files changed}}'**
  String filesChanged(int count);

  /// No description provided for @filesRemoved.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 file removed} other{{count} files removed}}'**
  String filesRemoved(int count);

  /// No description provided for @filesRestored.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 file restored} other{{count} files restored}}'**
  String filesRestored(int count);

  /// No description provided for @settingsChanged.
  ///
  /// In en, this message translates to:
  /// **'its settings changed'**
  String get settingsChanged;

  /// No description provided for @canBeRestored.
  ///
  /// In en, this message translates to:
  /// **'can be restored'**
  String get canBeRestored;

  /// No description provided for @changesInAll.
  ///
  /// In en, this message translates to:
  /// **'{changes}'**
  String changesInAll(String changes);

  /// No description provided for @fileSettings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get fileSettings;

  /// No description provided for @nothingChanges.
  ///
  /// In en, this message translates to:
  /// **'Nothing'**
  String get nothingChanges;

  /// No description provided for @fileAdded.
  ///
  /// In en, this message translates to:
  /// **'New'**
  String get fileAdded;

  /// No description provided for @fileReplaced.
  ///
  /// In en, this message translates to:
  /// **'Replaced'**
  String get fileReplaced;

  /// No description provided for @fileEdited.
  ///
  /// In en, this message translates to:
  /// **'Edited'**
  String get fileEdited;

  /// No description provided for @fileRemoved.
  ///
  /// In en, this message translates to:
  /// **'Removed'**
  String get fileRemoved;

  /// No description provided for @fileRestored.
  ///
  /// In en, this message translates to:
  /// **'Restored'**
  String get fileRestored;

  /// No description provided for @changedSince.
  ///
  /// In en, this message translates to:
  /// **'Somebody has changed this file since. That will be lost.'**
  String get changedSince;

  /// No description provided for @browserExtension.
  ///
  /// In en, this message translates to:
  /// **'Browser extension'**
  String get browserExtension;

  /// No description provided for @browserExtensionAbout.
  ///
  /// In en, this message translates to:
  /// **'New frames for videos on web pages'**
  String get browserExtensionAbout;

  /// No description provided for @openStore.
  ///
  /// In en, this message translates to:
  /// **'Open the store'**
  String get openStore;

  /// No description provided for @noBrowsers.
  ///
  /// In en, this message translates to:
  /// **'Neither Chrome nor Microsoft Edge was found.'**
  String get noBrowsers;

  /// No description provided for @browserReady.
  ///
  /// In en, this message translates to:
  /// **'Found, can be installed'**
  String get browserReady;

  /// No description provided for @install.
  ///
  /// In en, this message translates to:
  /// **'Install'**
  String get install;

  /// No description provided for @installAgain.
  ///
  /// In en, this message translates to:
  /// **'Install again'**
  String get installAgain;

  /// No description provided for @extensionInstalled.
  ///
  /// In en, this message translates to:
  /// **'Installed. Its button in the browser\'s toolbar turns new frames on'**
  String get extensionInstalled;

  /// No description provided for @extensionOld.
  ///
  /// In en, this message translates to:
  /// **'This version of RIFE Kit has a newer extension.'**
  String get extensionOld;

  /// No description provided for @extensionRenewed.
  ///
  /// In en, this message translates to:
  /// **'The extension is updated. Restart the browser to use it.'**
  String get extensionRenewed;

  /// No description provided for @stepAddress.
  ///
  /// In en, this message translates to:
  /// **'In the new {browser} window, press Ctrl+V and Enter: the address is already copied'**
  String stepAddress(String browser);

  /// No description provided for @copyAddress.
  ///
  /// In en, this message translates to:
  /// **'Copy the address'**
  String get copyAddress;

  /// No description provided for @stepDeveloper.
  ///
  /// In en, this message translates to:
  /// **'Turn on \"Developer mode\"'**
  String stepDeveloper(String browser);

  /// No description provided for @stepLoad.
  ///
  /// In en, this message translates to:
  /// **'Press \"Load unpacked\"'**
  String stepLoad(String browser);

  /// No description provided for @stepFolder.
  ///
  /// In en, this message translates to:
  /// **'Copy the folder here, paste it into the window that has opened, and press \"Select Folder\"'**
  String get stepFolder;

  /// No description provided for @copyFolder.
  ///
  /// In en, this message translates to:
  /// **'Copy the folder'**
  String get copyFolder;

  /// No description provided for @waitingForBrowser.
  ///
  /// In en, this message translates to:
  /// **'Waiting for {browser}'**
  String waitingForBrowser(String browser);

  /// No description provided for @errorPlayerRunning.
  ///
  /// In en, this message translates to:
  /// **'The player is open. Close it and try again.'**
  String get errorPlayerRunning;

  /// No description provided for @errorPartsMissing.
  ///
  /// In en, this message translates to:
  /// **'Files for players are missing beside this program. Install RIFE Kit again.'**
  String get errorPartsMissing;

  /// No description provided for @errorSetupDamaged.
  ///
  /// In en, this message translates to:
  /// **'The notes about the setup are damaged, so RIFE Kit changes nothing there.'**
  String get errorSetupDamaged;

  /// No description provided for @errorNoNewFrames.
  ///
  /// In en, this message translates to:
  /// **'It is set up, but no new frames came in the test clip.'**
  String get errorNoNewFrames;

  /// No description provided for @errorPluginNotLoaded.
  ///
  /// In en, this message translates to:
  /// **'It is set up, but the player did not load the plugin. Security software may have blocked rifecpp.dll.'**
  String get errorPluginNotLoaded;

  /// No description provided for @webBrowser.
  ///
  /// In en, this message translates to:
  /// **'Browser'**
  String get webBrowser;

  /// No description provided for @addressOrSearch.
  ///
  /// In en, this message translates to:
  /// **'Address or search'**
  String get addressOrSearch;

  /// No description provided for @reload.
  ///
  /// In en, this message translates to:
  /// **'Reload'**
  String get reload;

  /// No description provided for @forward.
  ///
  /// In en, this message translates to:
  /// **'Forward'**
  String get forward;

  /// No description provided for @sitesPage.
  ///
  /// In en, this message translates to:
  /// **'Sites'**
  String get sitesPage;

  /// No description provided for @addNewFrames.
  ///
  /// In en, this message translates to:
  /// **'Add new frames'**
  String get addNewFrames;

  /// No description provided for @desktopPage.
  ///
  /// In en, this message translates to:
  /// **'Page for computers'**
  String get desktopPage;

  /// No description provided for @addToHomeScreen.
  ///
  /// In en, this message translates to:
  /// **'Add to home screen'**
  String get addToHomeScreen;

  /// No description provided for @webViewOld.
  ///
  /// In en, this message translates to:
  /// **'No new frames: update “Android System WebView” first'**
  String get webViewOld;

  /// No description provided for @webNoHttps.
  ///
  /// In en, this message translates to:
  /// **'This site does not work with https'**
  String get webNoHttps;

  /// No description provided for @tabs.
  ///
  /// In en, this message translates to:
  /// **'Tabs'**
  String get tabs;

  /// No description provided for @newTab.
  ///
  /// In en, this message translates to:
  /// **'New tab'**
  String get newTab;

  /// No description provided for @incognitoTab.
  ///
  /// In en, this message translates to:
  /// **'New incognito tab'**
  String get incognitoTab;

  /// No description provided for @incognito.
  ///
  /// In en, this message translates to:
  /// **'Incognito'**
  String get incognito;

  /// No description provided for @incognitoAbout.
  ///
  /// In en, this message translates to:
  /// **'Pages opened here stay out of the history. Their cookies are deleted when the last incognito tab is closed. Downloads and bookmarks are kept.'**
  String get incognitoAbout;

  /// No description provided for @bookmarks.
  ///
  /// In en, this message translates to:
  /// **'Bookmarks'**
  String get bookmarks;

  /// No description provided for @addBookmark.
  ///
  /// In en, this message translates to:
  /// **'Add bookmark'**
  String get addBookmark;

  /// No description provided for @removeBookmark.
  ///
  /// In en, this message translates to:
  /// **'Remove bookmark'**
  String get removeBookmark;

  /// No description provided for @noBookmarks.
  ///
  /// In en, this message translates to:
  /// **'No bookmarks yet'**
  String get noBookmarks;

  /// No description provided for @history.
  ///
  /// In en, this message translates to:
  /// **'History'**
  String get history;

  /// No description provided for @noHistory.
  ///
  /// In en, this message translates to:
  /// **'No pages yet'**
  String get noHistory;

  /// No description provided for @clearHistory.
  ///
  /// In en, this message translates to:
  /// **'Clear history'**
  String get clearHistory;

  /// No description provided for @clearHistoryQuestion.
  ///
  /// In en, this message translates to:
  /// **'Clear the whole history?'**
  String get clearHistoryQuestion;

  /// No description provided for @clear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get clear;

  /// No description provided for @webDownloads.
  ///
  /// In en, this message translates to:
  /// **'Downloads'**
  String get webDownloads;

  /// No description provided for @showMonitor.
  ///
  /// In en, this message translates to:
  /// **'Show performance monitor'**
  String get showMonitor;

  /// No description provided for @noDownloads.
  ///
  /// In en, this message translates to:
  /// **'No downloads yet'**
  String get noDownloads;

  /// No description provided for @downloadQuestion.
  ///
  /// In en, this message translates to:
  /// **'Download this file?'**
  String get downloadQuestion;

  /// No description provided for @downloadStarted.
  ///
  /// In en, this message translates to:
  /// **'Downloading {name}'**
  String downloadStarted(String name);

  /// No description provided for @downloadRefused.
  ///
  /// In en, this message translates to:
  /// **'This file cannot be downloaded'**
  String get downloadRefused;

  /// No description provided for @downloadFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get downloadFailed;

  /// No description provided for @downloadGone.
  ///
  /// In en, this message translates to:
  /// **'Deleted'**
  String get downloadGone;

  /// No description provided for @noAppForFile.
  ///
  /// In en, this message translates to:
  /// **'No app on this phone opens this file'**
  String get noAppForFile;

  /// No description provided for @today.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get today;

  /// No description provided for @yesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get yesterday;

  /// No description provided for @copyLink.
  ///
  /// In en, this message translates to:
  /// **'Copy link'**
  String get copyLink;

  /// No description provided for @openInNewTab.
  ///
  /// In en, this message translates to:
  /// **'Open in new tab'**
  String get openInNewTab;

  /// No description provided for @openInIncognito.
  ///
  /// In en, this message translates to:
  /// **'Open in incognito tab'**
  String get openInIncognito;

  /// No description provided for @menu.
  ///
  /// In en, this message translates to:
  /// **'Menu'**
  String get menu;

  /// No description provided for @webCertificate.
  ///
  /// In en, this message translates to:
  /// **'The certificate of this site is not valid'**
  String get webCertificate;

  /// No description provided for @closeTab.
  ///
  /// In en, this message translates to:
  /// **'Close tab'**
  String get closeTab;

  /// No description provided for @insertText.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get insertText;
}

class _L10nDelegate extends LocalizationsDelegate<L10n> {
  const _L10nDelegate();

  @override
  Future<L10n> load(Locale locale) {
    return SynchronousFuture<L10n>(lookupL10n(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_L10nDelegate old) => false;
}

L10n lookupL10n(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return L10nEn();
    case 'zh':
      return L10nZh();
  }

  throw FlutterError(
    'L10n.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
