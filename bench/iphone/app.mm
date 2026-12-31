// bench.cpp as an app for iPhones: one screen that runs it on the clips inside, shows what it says and hands that on. README.md
#include "app.h"

#import <Metal/Metal.h>
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <sys/utsname.h>
#include <unistd.h>

#include <cstdio>
#include <string>
#include <vector>

int bench(int argc, char** argv);  // its main

int console = -1;

NSString* log_file() {
  return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"log.txt"];
}

NSString* heat() {
  switch (NSProcessInfo.processInfo.thermalState) {
    case NSProcessInfoThermalStateNominal:
      return @"nominal";
    case NSProcessInfoThermalStateFair:
      return @"fair";
    case NSProcessInfoThermalStateSerious:
      return @"serious";
    case NSProcessInfoThermalStateCritical:
      return @"critical";
  }
  return @"unknown";
}

void print(NSDictionary* line) {
  NSData* const data = [NSJSONSerialization dataWithJSONObject:line options:NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes error:nil];
  std::printf("%.*s\n", static_cast<int>(data.length), static_cast<const char*>(data.bytes));
}

// Kernels with sums in fp16, as a file for --source
void write_fp16_kernels() {
  NSString* const kernels = [NSString stringWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"kernels" ofType:@"metal"]
                                                      encoding:NSUTF8StringEncoding
                                                         error:nil];
  [[@"#define SUM half\n" stringByAppendingString:kernels] writeToFile:@"fp16.metal" atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

// The options of bench, behind the lines of the network's picture, which are the name of the clip
int run(NSString* options) {
  NSMutableArray<NSString*>* const words = [[options componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet] mutableCopy];
  [words removeObject:@""];
  NSString* const clip = words.count ? [NSBundle.mainBundle pathForResource:words[0] ofType:@"bin"] : nil;
  print(@{@"run" : options, @"heat" : heat(), @"low_power_mode" : @(NSProcessInfo.processInfo.lowPowerModeEnabled)});
  int end = 1;
  if (clip) {
    std::vector<std::string> all = {"bench", [NSBundle.mainBundle pathForResource:@"model" ofType:@"gguf"].UTF8String, clip.UTF8String};
    for (NSUInteger i = 1; i < words.count; ++i) all.push_back(words[i].UTF8String);
    std::vector<char*> argv;
    for (std::string& w : all) argv.push_back(w.data());
    end = bench(static_cast<int>(argv.size()), argv.data());
  } else {
    std::printf("no such clip\n");
  }
  print(@{@"end" : @(end), @"heat" : heat()});
  return end;
}

namespace {

NSString* text(NSString* chinese, NSString* english) { return [NSLocale.preferredLanguages.firstObject hasPrefix:@"zh"] ? chinese : english; }

NSString* times(NSString* what, NSDictionary* t) {
  return [NSString stringWithFormat:@"  %@  %.2f / %.2f / %.2f / %.2f / %.2f ms\n", what, [t[@"mean_ms"] doubleValue], [t[@"p90_ms"] doubleValue],
                                    [t[@"p95_ms"] doubleValue], [t[@"p99_ms"] doubleValue], [t[@"max_ms"] doubleValue]];
}

NSString* heat_named(NSString* state) {
  NSDictionary* const names = @{
    @"nominal" : text(@"正常", @"normal"),
    @"fair" : text(@"偏热", @"warm"),
    @"serious" : text(@"很热，系统在降速", @"hot, the system slows down"),
    @"critical" : text(@"过热", @"too hot")
  };
  return names[state] ? names[state] : state;
}

// "720 --level 720-5 --end-to-end 200 --source fp16.metal" -> "720-5 --source fp16.metal"
NSString* title(NSString* options) {
  NSString* const s = [options stringByReplacingOccurrencesOfString:@" --(seconds|end-to-end) [0-9]+"
                                                         withString:@""
                                                            options:NSRegularExpressionSearch
                                                              range:NSMakeRange(0, options.length)];
  return [s stringByReplacingOccurrencesOfString:@"^[0-9]+ --level " withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, s.length)];
}

// The lines of the log that a person wants to read
NSString* summary(NSString* log) {
  NSMutableString* const s = [NSMutableString new];
  NSString* before = @"";
  for (NSString* line in [log componentsSeparatedByString:@"\n"]) {
    if (!line.length) continue;
    NSDictionary* const o = [NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if (![o isKindOfClass:NSDictionary.class])
      [s appendFormat:@"  %@\n", line];
    else if (o[@"app"])
      [s appendFormat:@"\n%@, iOS %@, %@\n", o[@"model"], o[@"system"], o[@"gpu"]];
    else if (o[@"run"])
      [s appendFormat:@"\n%@\n", title(o[@"run"])], before = heat_named(o[@"heat"]);
    else if (o[@"compiled_s"])
      [s appendFormat:text(@"  准备 %@ 个内核用时 %@ 秒\n", @"  %@ kernels ready after %@ s\n"), o[@"kernels"], o[@"compiled_s"]];
    else if (o[@"check"])
      [s appendFormat:text(@"  画面与 PyTorch 对比：亮度 %.1f dB\n", @"  Picture against PyTorch: luma %.1f dB\n"), [o[@"y_db"] doubleValue]];
    else if (o[@"end_to_end"])
      [s appendFormat:@"%@%@", times(@"GPU", o[@"gpu"]), times(text(@"总计", @"all"), o[@"end_to_end"])];
    else if (o[@"after_ms"])
      [s appendFormat:@"  %@  %@ -> %@ ms\n", o[@"level"], o[@"before_ms"], o[@"after_ms"]];
    else if (o[@"end"])
      [s appendFormat:text(@"  发热状态：%@ -> %@\n", @"  Thermal state: %@ -> %@\n"), before, heat_named(o[@"heat"])];
  }
  return s;
}

}  // namespace

@interface Screen : UIViewController <UIDocumentPickerDelegate>
- (void)open:(NSURL*)file;
@end

@implementation Screen {
  dispatch_queue_t _work;
  NSString* _log;  // the file that bench writes to
  UITextView* _shown;
  UILabel* _state;
  NSMutableArray<UIButton*>* _buttons;
  unsigned long long _read;  // bytes of the log that are shown
}

- (UIButton*)button:(NSString*)title does:(SEL)action {
  UIButtonConfiguration* const look = [UIButtonConfiguration tintedButtonConfiguration];
  look.title = title;
  UIButton* const b = [UIButton buttonWithConfiguration:look primaryAction:nil];
  [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
  [_buttons addObject:b];
  return b;
}

- (UIStackView*)row:(NSArray<UIView*>*)views {
  UIStackView* const row = [[UIStackView alloc] initWithArrangedSubviews:views];
  row.spacing = 8, row.distribution = UIStackViewDistributionFillEqually;
  return row;
}

- (UILabel*)small:(NSString*)words {
  UILabel* const l = [UILabel new];
  l.text = words, l.numberOfLines = 0, l.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote], l.textColor = UIColor.secondaryLabelColor;
  return l;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  _work = dispatch_queue_create("bench", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
  _buttons = [NSMutableArray new];
  _shown = [UITextView new];
  _shown.editable = NO, _shown.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
  _state = [self small:@""];
  UIStackView* const all = [[UIStackView alloc] initWithArrangedSubviews:@[
    [self row:@[ [self button:text(@"测速", @"Speed test") does:@selector(speed)], [self button:text(@"比较变体", @"Variants") does:@selector(variants)] ]],
    [self row:@[
      [self button:text(@"打开内核文件", @"Open kernels") does:@selector(pick)], [self button:text(@"粘贴内核", @"Paste kernels") does:@selector(paste)]
    ]],
    _state, _shown, [self row:@[
      [self button:text(@"分享", @"Share") does:@selector(share:)], [self button:text(@"复制", @"Copy") does:@selector(copyAll)],
      [self button:text(@"清空", @"Clear") does:@selector(clear)]
    ]],
    [self small:text(@"时间依次为平均、P90、P95、P99、最大值。画面：Tears of Steel，CC BY 3.0，(CC) Blender Foundation | mango.blender.org",
                     @"Times: mean, P90, P95, P99, maximum. Pictures: Tears of Steel, CC BY 3.0, (CC) Blender Foundation | mango.blender.org")]
  ]];
  all.axis = UILayoutConstraintAxisVertical, all.spacing = 10, all.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:all];
  UILayoutGuide* const safe = self.view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [all.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8], [all.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8],
    [all.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16], [all.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16]
  ]];

  // Everything goes to a file at once, so that it is still there if the app is ended
  _log = log_file();
  chdir(_log.stringByDeletingLastPathComponent.UTF8String);
  console = dup(STDERR_FILENO);
  std::freopen(_log.UTF8String, "a", stdout), std::freopen(_log.UTF8String, "a", stderr);
  setvbuf(stdout, nullptr, _IOLBF, 0), setvbuf(stderr, nullptr, _IONBF, 0);
  [NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(show) userInfo:nil repeats:YES];
  [self rest];
  NSString* const wanted = [NSUserDefaults.standardUserDefaults stringForKey:@"run"];  // "-run speed", "-run variants" or "-run <file>", for tests
  if ([wanted isEqual:@"speed"])
    [self speed];
  else if ([wanted isEqual:@"variants"])
    [self variants];
  else if (wanted)
    [self open:[NSURL fileURLWithPath:wanted]];
}

- (void)rest {
  _state.text = text(@"测试时请把 App 留在屏幕上，不要充电，关闭低电量模式。",
                     @"Keep the app on the screen during a test, unplug the charger and turn Low Power Mode off.");
}

- (void)show {
  const unsigned long long size = [NSFileManager.defaultManager attributesOfItemAtPath:_log error:nil].fileSize;
  if (size == _read) return;
  _read = size;
  _shown.text = summary([self log]);
  [_shown scrollRangeToVisible:NSMakeRange(_shown.text.length, 0)];
}

- (NSString*)log {
  NSString* const s = [NSString stringWithContentsOfFile:_log encoding:NSUTF8StringEncoding error:nil];
  return s ? s : @"";
}

- (void)start:(NSArray<NSString*>*)runs {
  for (UIButton* b in _buttons) b.enabled = NO;
  UIApplication.sharedApplication.idleTimerDisabled = YES;
  dispatch_async(_work, ^{
    NSUserDefaults* const kept = NSUserDefaults.standardUserDefaults;
    NSString* const build = NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"];
    // How many tests this build has run: before the first one the system has compiled no kernels
    const NSInteger number = ([[kept stringForKey:@"build"] isEqual:build] ? [kept integerForKey:@"tests"] : 0) + 1;
    [kept setObject:build forKey:@"build"], [kept setInteger:number forKey:@"tests"];
    utsname about;
    uname(&about);
    NSString* const gpu = MTLCreateSystemDefaultDevice().name;
    print(@{
      @"app" : build,
      @"test" : @(number),
      @"model" : @(about.machine),
      @"system" : NSProcessInfo.processInfo.operatingSystemVersionString,
      @"gpu" : gpu ? gpu : @"-",
      @"date" : [NSISO8601DateFormatter stringFromDate:NSDate.date timeZone:NSTimeZone.localTimeZone formatOptions:NSISO8601DateFormatWithInternetDateTime]
    });
    for (NSUInteger i = 0; i < runs.count; ++i) {
      dispatch_async(dispatch_get_main_queue(), ^{
        self->_state.text = [NSString stringWithFormat:text(@"正在测试，%lu / %lu", @"Testing, %lu of %lu"), i + 1, runs.count];
      });
      @autoreleasepool {
        run(runs[i]);
      }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      UIApplication.sharedApplication.idleTimerDisabled = NO;
      for (UIButton* b in self->_buttons) b.enabled = YES;
      [self rest];
      print(@{@"done" : @(runs.count)});
    });
  });
}

- (void)speed {
  [self start:@[  // the last one: how long the kernels take when the system has them
    @"720 --level 720-5 --seconds 0", @"720 --level 720-5 --end-to-end 300", @"720 --level 720-4 --seconds 0", @"720 --level 720-4 --end-to-end 300", @"480 --level 480-4 --seconds 0", @"480 --level 480-4 --end-to-end 300",
    @"360 --level 360-4 --seconds 0", @"360 --level 360-4 --end-to-end 300", @"720 --level 720-5 --seconds 0"
  ]];
}

- (void)variants {
  write_fp16_kernels();
  NSMutableArray<NSString*>* const runs = [NSMutableArray new];
  for (NSString* level in @[ @"720 --level 720-5", @"360 --level 360-4" ])
    for (NSString* kernels in @[
           @"--seconds 0 --kernels", @"--seconds 0 --kernels --source fp16.metal", @"--end-to-end 200", @"--end-to-end 200 --source fp16.metal",
           @"--end-to-end 200 --source fp16.metal", @"--end-to-end 200"
         ])  // there and back, as the clock drifts
      [runs addObject:[NSString stringWithFormat:@"%@ %@", level, kernels]];
  for (NSString* way in @[ @"4,1,4", @"4,4,4", @"2,1,4", @"2,4,4", @"4,1,2", @"2,2,2" ])  // also where the times are not steady enough for --tune
    [runs addObject:[NSString stringWithFormat:@"720 --level 720-5 --end-to-end 100 --cut %@", way]];
  [runs addObject:@"720 --level 720-5 --seconds 0 --tune"];
  [self start:runs];
}

// A text with kernels. Its lines "// bench 720 --source text.metal --level 720-5 --end-to-end 200" say what to run; without any, it is compared with the kernels
// inside
- (void)take:(NSString*)kernels {
  if (![kernels writeToFile:@"text.metal" atomically:YES encoding:NSUTF8StringEncoding error:nil]) return;
  NSMutableArray<NSString*>* const runs = [NSMutableArray new];
  for (NSString* line in [kernels componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet])
    if ([line hasPrefix:@"// bench "]) [runs addObject:[line substringFromIndex:9]];
  if (!runs.count) {
    [runs addObject:@"720 --seconds 0 --source text.metal"];  // the pictures
    for (NSString* level in @[ @"720 --level 720-5", @"720 --level 720-4", @"480 --level 480-4", @"360 --level 360-4" ])
      for (NSString* source in @[ @"", @"--source text.metal", @"--source text.metal", @"" ])
        [runs addObject:[NSString stringWithFormat:@"%@ --end-to-end 200 %@", level, source]];
  }
  [self start:runs];
}

- (void)open:(NSURL*)file {
  if (!_buttons.firstObject.enabled) return;
  const BOOL scoped = [file startAccessingSecurityScopedResource];
  NSString* const kernels = [NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nil];
  if (scoped) [file stopAccessingSecurityScopedResource];
  if (kernels)
    [self take:kernels];
  else
    _state.text = text(@"这个文件不是文本。", @"This file is not a text.");
}

- (void)pick {
  UIDocumentPickerViewController* const files = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ UTTypeItem ] asCopy:YES];
  files.delegate = self;
  [self presentViewController:files animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController*)picker didPickDocumentsAtURLs:(NSArray<NSURL*>*)files {
  if (files.firstObject) [self open:files.firstObject];
}

- (void)paste {
  NSString* const kernels = UIPasteboard.generalPasteboard.string;
  if ([kernels containsString:@"kernel void"])
    [self take:kernels];
  else
    _state.text = text(@"剪贴板里没有 Metal 内核。", @"There are no Metal kernels on the clipboard.");
}

- (NSString*)all {
  NSString* const log = [self log];
  return [NSString stringWithFormat:@"%@\n\n%@", summary(log), log];
}
- (void)copyAll {
  UIPasteboard.generalPasteboard.string = [self all];
}
- (void)share:(UIView*)from {
  NSURL* const file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"rife-test.txt"]];
  [[self all] writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
  UIActivityViewController* const sheet = [[UIActivityViewController alloc] initWithActivityItems:@[ file ] applicationActivities:nil];
  sheet.popoverPresentationController.sourceView = from;
  [self presentViewController:sheet animated:YES completion:nil];
}
- (void)clear {
  truncate(_log.UTF8String, 0);
}

@end

@interface Scene : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow* window;
@end
@implementation Scene
- (void)scene:(UIScene*)scene willConnectToSession:(UISceneSession*)session options:(UISceneConnectionOptions*)options {
  self.window = [[UIWindow alloc] initWithWindowScene:static_cast<UIWindowScene*>(scene)];
  self.window.rootViewController = [Screen new];
  [self.window makeKeyAndVisible];
  [self scene:scene openURLContexts:options.URLContexts];
}
- (void)scene:(UIScene*)scene openURLContexts:(NSSet<UIOpenURLContext*>*)files {
  if (files.anyObject) [static_cast<Screen*>(self.window.rootViewController) open:files.anyObject.URL];
}
@end

@interface App : UIResponder <UIApplicationDelegate>
@end
@implementation App
@end

int main(int argc, char** argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass(App.class));
  }
}
