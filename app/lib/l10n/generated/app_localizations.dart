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

  /// No description provided for @interpolate.
  ///
  /// In en, this message translates to:
  /// **'Raise fps'**
  String get interpolate;

  /// No description provided for @slowMotion.
  ///
  /// In en, this message translates to:
  /// **'Slow motion'**
  String get slowMotion;

  /// No description provided for @compress.
  ///
  /// In en, this message translates to:
  /// **'Compress'**
  String get compress;

  /// No description provided for @cut.
  ///
  /// In en, this message translates to:
  /// **'Cut'**
  String get cut;

  /// No description provided for @compare.
  ///
  /// In en, this message translates to:
  /// **'Compare'**
  String get compare;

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

  /// No description provided for @fastest.
  ///
  /// In en, this message translates to:
  /// **'Fastest'**
  String get fastest;

  /// No description provided for @fast.
  ///
  /// In en, this message translates to:
  /// **'Fast'**
  String get fast;

  /// No description provided for @balanced.
  ///
  /// In en, this message translates to:
  /// **'Balanced'**
  String get balanced;

  /// No description provided for @high.
  ///
  /// In en, this message translates to:
  /// **'High quality'**
  String get high;

  /// No description provided for @best.
  ///
  /// In en, this message translates to:
  /// **'Best quality'**
  String get best;

  /// No description provided for @medium.
  ///
  /// In en, this message translates to:
  /// **'Medium quality'**
  String get medium;

  /// No description provided for @low.
  ///
  /// In en, this message translates to:
  /// **'Low quality'**
  String get low;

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

  /// No description provided for @codec.
  ///
  /// In en, this message translates to:
  /// **'Codec'**
  String get codec;

  /// No description provided for @sizeLimit.
  ///
  /// In en, this message translates to:
  /// **'Size limit'**
  String get sizeLimit;

  /// No description provided for @unlimited.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get unlimited;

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

  /// No description provided for @cutLossless.
  ///
  /// In en, this message translates to:
  /// **'Copied without loss'**
  String get cutLossless;

  /// No description provided for @cutEncodes.
  ///
  /// In en, this message translates to:
  /// **'{seconds} s will be encoded again'**
  String cutEncodes(String seconds);

  /// No description provided for @cutFromKeyFrame.
  ///
  /// In en, this message translates to:
  /// **'Start at {time} for a copy without loss'**
  String cutFromKeyFrame(String time);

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

  /// No description provided for @errorRateReached.
  ///
  /// In en, this message translates to:
  /// **'The video has this frame rate or a higher one already.'**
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
  /// **'Preparing new frames, the first time takes longer…'**
  String get preparing;

  /// No description provided for @automatic.
  ///
  /// In en, this message translates to:
  /// **'Automatic'**
  String get automatic;

  /// No description provided for @recommended.
  ///
  /// In en, this message translates to:
  /// **'Recommended'**
  String get recommended;

  /// No description provided for @loweredTo.
  ///
  /// In en, this message translates to:
  /// **'Now {quality}, to keep up'**
  String loweredTo(String quality);

  /// No description provided for @measuredOn.
  ///
  /// In en, this message translates to:
  /// **'Time per new frame on {gpu}'**
  String measuredOn(String gpu);

  /// No description provided for @heavy.
  ///
  /// In en, this message translates to:
  /// **'New frames keep the GPU busy for {percent}% of the time. A lower quality draws less power.'**
  String heavy(int percent);

  /// No description provided for @tooSlow.
  ///
  /// In en, this message translates to:
  /// **'Too slow'**
  String get tooSlow;

  /// No description provided for @suits.
  ///
  /// In en, this message translates to:
  /// **'Best for this computer: {hd} at 1080p, {uhd} at 4K'**
  String suits(String hd, String uhd);

  /// No description provided for @missedFrames.
  ///
  /// In en, this message translates to:
  /// **'Frames that came too late'**
  String get missedFrames;

  /// No description provided for @measuredBusy.
  ///
  /// In en, this message translates to:
  /// **'Time per new frame on {gpu}. The computer was busy, so this is measured again at the next start.'**
  String measuredBusy(String gpu);

  /// No description provided for @speedTest.
  ///
  /// In en, this message translates to:
  /// **'Finding the best quality for this computer: about 20 seconds, the fan may be heard'**
  String get speedTest;

  /// No description provided for @skip.
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get skip;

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

  /// No description provided for @halvesOn.
  ///
  /// In en, this message translates to:
  /// **'New frames on the left, original on the right'**
  String get halvesOn;

  /// No description provided for @halvesOff.
  ///
  /// In en, this message translates to:
  /// **'Split view off'**
  String get halvesOff;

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
  /// **'The demo is an excerpt of Tears of Steel, cropped, smaller and without sound.'**
  String get aboutDemo;

  /// No description provided for @memc.
  ///
  /// In en, this message translates to:
  /// **'MEMC (built from published papers)'**
  String get memc;

  /// No description provided for @computedBefore.
  ///
  /// In en, this message translates to:
  /// **'DIS and MEMC were computed before, for the demo only'**
  String get computedBefore;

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

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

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

  /// No description provided for @recommendedLevels.
  ///
  /// In en, this message translates to:
  /// **'Recommended: {hd} at 1080p, {uhd} at 4K'**
  String recommendedLevels(String hd, String uhd);

  /// No description provided for @measuring.
  ///
  /// In en, this message translates to:
  /// **'Measuring, about 20 seconds'**
  String get measuring;

  /// No description provided for @measure.
  ///
  /// In en, this message translates to:
  /// **'Measure'**
  String get measure;

  /// No description provided for @measureAgain.
  ///
  /// In en, this message translates to:
  /// **'Measure again'**
  String get measureAgain;

  /// No description provided for @busyWhenMeasured.
  ///
  /// In en, this message translates to:
  /// **'The computer was busy while it was measured.'**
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

  /// No description provided for @meanMs.
  ///
  /// In en, this message translates to:
  /// **'Mean ms'**
  String get meanMs;

  /// No description provided for @newFramesPerSecond.
  ///
  /// In en, this message translates to:
  /// **'New fps'**
  String get newFramesPerSecond;

  /// No description provided for @yes.
  ///
  /// In en, this message translates to:
  /// **'Yes'**
  String get yes;

  /// No description provided for @no.
  ///
  /// In en, this message translates to:
  /// **'No'**
  String get no;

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

  /// No description provided for @pathPlainUnused.
  ///
  /// In en, this message translates to:
  /// **'Computes in plain arithmetic, 1.4 to 2 times slower. The engine cannot use these matrix units yet.'**
  String get pathPlainUnused;

  /// No description provided for @pathPlain.
  ///
  /// In en, this message translates to:
  /// **'Computes in plain arithmetic, 1.4 to 2 times slower than with matrix units.'**
  String get pathPlain;

  /// No description provided for @featureFp16.
  ///
  /// In en, this message translates to:
  /// **'16-bit arithmetic'**
  String get featureFp16;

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
  /// **'DSP with matrix units'**
  String get featureDsp;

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
