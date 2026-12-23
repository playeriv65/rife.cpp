// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class L10nEn extends L10n {
  L10nEn([String locale = 'en']) : super(locale);

  @override
  String get interpolate => 'Interpolate';

  @override
  String get slowMotion => 'Slow motion';

  @override
  String get compress => 'Compress';

  @override
  String get cut => 'Cut';

  @override
  String get compare => 'Compare';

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
  String get fastest => 'Fastest';

  @override
  String get fast => 'Fast';

  @override
  String get balanced => 'Balanced';

  @override
  String get high => 'High';

  @override
  String get best => 'Best';

  @override
  String get medium => 'Medium';

  @override
  String get low => 'Low';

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
  String get codec => 'Codec';

  @override
  String get sizeLimit => 'Size limit';

  @override
  String get unlimited => 'None';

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
  String get replace => 'Replace';

  @override
  String get cancel => 'Cancel';

  @override
  String get remove => 'Remove';

  @override
  String get cutLossless => 'Copied without loss';

  @override
  String cutEncodes(String seconds) {
    return '$seconds s will be encoded again';
  }

  @override
  String cutFromKeyFrame(String time) {
    return 'Start at $time for a copy without loss';
  }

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
  String get errorRateReached => 'The video has this frame rate or a higher one already.';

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
}
