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
  /// **'Interpolate'**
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
  /// **'High'**
  String get high;

  /// No description provided for @best.
  ///
  /// In en, this message translates to:
  /// **'Best'**
  String get best;

  /// No description provided for @medium.
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get medium;

  /// No description provided for @low.
  ///
  /// In en, this message translates to:
  /// **'Low'**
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
