// bench on an iPhone in a device farm, as tests that Xcode runs inside of the app, in the order of their names: what must be known first comes first.
// Every line of bench goes to a file at once, and from there to the output of the test, the system's log and the attachments. A case that crashes or exceeds
// its limit ends the app; Xcode starts it again for the next one. The whole ends by itself after RIFE_MINUTES. README.md
#import <Metal/Metal.h>
#import <UIKit/UIKit.h>
#import <XCTest/XCTest.h>
#include <mach/mach.h>
#include <os/log.h>
#include <os/proc.h>
#include <sys/utsname.h>
#include <unistd.h>

#include <cstdlib>
#include <mutex>

#include "app.h"

namespace {

double minutes() {
  const char* const s = std::getenv("RIFE_MINUTES");
  return s ? std::atof(s) : 40;
}

// Seconds since the first case began, also if the app was started again since
double elapsed() {
  static const double start = [] {
    NSString* const file = [log_file().stringByDeletingLastPathComponent stringByAppendingPathComponent:@"start.txt"];
    if (NSString* const kept = [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:nil]) return kept.doubleValue;
    const double now = NSDate.date.timeIntervalSince1970;
    [[NSString stringWithFormat:@"%.3f", now] writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
    return now;
  }();
  return NSDate.date.timeIntervalSince1970 - start;
}
int left() { return static_cast<int>(minutes() * 60 - elapsed()); }

NSDictionary* memory() {
  task_vm_info_data_t t{};
  mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
  task_info(mach_task_self(), TASK_VM_INFO, reinterpret_cast<task_info_t>(&t), &n);
  return
      @{@"footprint_mb" : @(t.phys_footprint >> 20),
        @"most_mb" : @(t.ledger_phys_footprint_peak >> 20),
        @"allowed_mb" : @(os_proc_available_memory() >> 20)};
}

// The lines of the log that nobody has seen yet, those of a start that crashed included
NSString* news() {
  static NSString* const place = [log_file().stringByDeletingLastPathComponent stringByAppendingPathComponent:@"seen.txt"];
  static std::mutex one;
  const std::lock_guard<std::mutex> lock(one);
  NSData* const all = [NSData dataWithContentsOfFile:log_file()];
  const auto seen = static_cast<NSUInteger>([NSString stringWithContentsOfFile:place encoding:NSUTF8StringEncoding error:nil].longLongValue);
  if (all.length <= seen) return @"";
  NSUInteger end = all.length;
  while (end > seen && static_cast<const char*>(all.bytes)[end - 1] != '\n') --end;
  NSString* const s = [[NSString alloc] initWithData:[all subdataWithRange:NSMakeRange(seen, end - seen)] encoding:NSUTF8StringEncoding];
  [[NSString stringWithFormat:@"%lu", static_cast<unsigned long>(end)] writeToFile:place atomically:YES encoding:NSUTF8StringEncoding error:nil];
  NSMutableString* const fresh = [NSMutableString new];
  for (NSString* line in [s componentsSeparatedByString:@"\n"]) {
    if (!line.length || [line containsString:@"RIFE "]) continue;  // Xcode has the system's log repeated on stderr, which is the file
    dprintf(console, "RIFE %s\n", line.UTF8String);
    os_log(OS_LOG_DEFAULT, "RIFE %{public}s", line.UTF8String);
    [fresh appendFormat:@"%@\n", line];
  }
  return fresh;
}

NSString *const kCorrected = @"", *const kUncorrected = @"-uncorrected";

NSString* level(NSString* name, NSString* clip) {  // "720-5" -> "720-uncorrected --off correction --level 720-5"
  NSString* const lines = [name componentsSeparatedByString:@"-"][0];
  return [NSString stringWithFormat:@"%@%@ %@ --level %@", lines, clip, clip.length ? @"--off correction" : @"", name];
}

}  // namespace

@interface Tests : XCTestCase
@end

@implementation Tests

- (void)attach:(NSString*)text as:(NSString*)name {
  if (!text.length) return;
  XCTAttachment* const a = [XCTAttachment attachmentWithString:text];
  a.name = name, a.lifetime = XCTAttachmentLifetimeKeepAlways;
  [self addAttachment:a];
}

// `work` beside the main thread, for at most so many seconds. Too little time left: the case is left out
- (void)within:(int)seconds do:(int (^)())work {
  NSString* const name = [self.name componentsSeparatedByString:@" "].lastObject;
  [self attach:news() as:@"before"];
  if (left() < seconds) {
    print(@{@"case" : name, @"left_out" : @"no time", @"s" : @(static_cast<int>(elapsed()))});
    [self attach:news() as:@"log"];
    XCTSkip(@"no time");
  }
  print(@{@"case" : name, @"s" : @(static_cast<int>(elapsed())), @"limit_s" : @(seconds), @"heat" : heat(), @"memory" : memory()});
  news();
  UIApplication.sharedApplication.idleTimerDisabled = YES;
  __block int failed = 0;
  const dispatch_semaphore_t done = dispatch_semaphore_create(0);
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    @autoreleasepool {
      failed = work();
    }
    dispatch_semaphore_signal(done);
  });
  const double start = elapsed();
  for (double next = start + 10; dispatch_semaphore_wait(done, DISPATCH_TIME_NOW);
       [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]]) {
    if (elapsed() > start + seconds) {
      print(@{@"case" : name, @"stopped" : @"over its limit"}), news();
      sleep(1);
      _exit(3);  // bench cannot be interrupted
    }
    if (elapsed() < next) continue;
    next += 10;  // a line every 10 s, so that the log ends where the app does
    print(@{@"at_s" : @(static_cast<int>(elapsed())), @"heat" : heat(), @"memory" : memory()}), news();
  }
  print(@{@"case" : name, @"failed" : @(failed), @"s" : @(static_cast<int>(elapsed())), @"heat" : heat(), @"memory" : memory()});
  [self attach:news() as:@"log"];
  XCTAssertEqual(failed, 0);
}

- (void)bench:(NSArray<NSString*>*)runs within:(int)seconds {
  [self within:seconds
            do:^{
              int failed = 0;
              for (NSString* r in runs) @autoreleasepool {
                  failed += run(r) != 0;
                }
              return failed;
            }];
}

- (void)test010_device {
  [self within:20
            do:^{
              const id<MTLDevice> gpu = MTLCreateSystemDefaultDevice();
              utsname about;
              uname(&about);
              NSMutableArray* const families = [NSMutableArray new];
              for (int f = MTLGPUFamilyApple1; f < MTLGPUFamilyApple1 + 12; ++f)
                if ([gpu supportsFamily:static_cast<MTLGPUFamily>(f)]) [families addObject:@(f - MTLGPUFamilyApple1 + 1)];
              NSMutableArray* const set = [NSMutableArray new];  // what would slow Metal down
              for (NSString* name in NSProcessInfo.processInfo.environment)
                if ([name hasPrefix:@"MTL"] || [name hasPrefix:@"METAL"] || [name hasPrefix:@"DYLD"]) [set addObject:name];
              print(@{
                @"app" : NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"],
                @"model" : @(about.machine),
                @"system" : NSProcessInfo.processInfo.operatingSystemVersionString,
                @"gpu" : gpu ? gpu.name : @"-",
                @"apple_families" : families,
                @"working_set_mb" : @(gpu.recommendedMaxWorkingSetSize >> 20),
                @"largest_buffer_mb" : @(gpu.maxBufferLength >> 20),
                @"group_memory" : @(gpu.maxThreadgroupMemoryLength),
                @"memory_mb" : @(NSProcessInfo.processInfo.physicalMemory >> 20),
                @"processors" : @(NSProcessInfo.processInfo.processorCount),
                @"low_power_mode" : @(NSProcessInfo.processInfo.lowPowerModeEnabled),
                @"environment" : set
              });
              return gpu ? 0 : 1;
            }];
}

// The pictures. The first case is the one in which the system has none of the kernels
- (void)test020_picture_360_4 {
  [self bench:@[ [level(@"360-4", kCorrected) stringByAppendingString:@" --seconds 0"] ] within:120];
}
- (void)test021_picture_720_4 {
  [self bench:@[ [level(@"720-4", kCorrected) stringByAppendingString:@" --seconds 0"] ] within:120];
}
- (void)test022_picture_720_5 {
  [self bench:@[ [level(@"720-5", kCorrected) stringByAppendingString:@" --seconds 0"] ] within:120];
}
- (void)test023_picture_480_4 {
  [self bench:@[ [level(@"480-4", kCorrected) stringByAppendingString:@" --seconds 0"] ] within:120];
}
- (void)test025_uncorrected_360_4 {
  [self bench:@[ [level(@"360-4", kUncorrected) stringByAppendingString:@" --seconds 0"] ] within:120];
}
- (void)test026_uncorrected_720_4 {
  [self bench:@[ [level(@"720-4", kUncorrected) stringByAppendingString:@" --seconds 0"] ] within:120];
}
- (void)test027_uncorrected_720_5 {
  [self bench:@[ [level(@"720-5", kUncorrected) stringByAppendingString:@" --seconds 0"] ] within:120];
}

// The times, from the submission of a new frame to the end of the wait, after a warm-up
- (void)time:(NSString*)name {
  [self bench:@[
    [level(name, kCorrected) stringByAppendingString:@" --end-to-end 1000"], [level(name, kUncorrected) stringByAppendingString:@" --end-to-end 500"]
  ]
       within:180];
}
- (void)test030_time_360_4 {
  [self time:@"360-4"];
}
- (void)test031_time_720_4 {
  [self time:@"720-4"];
}
- (void)test032_time_720_5 {
  [self time:@"720-5"];
}
- (void)test033_time_480_4 {
  [self bench:@[ [level(@"480-4", kCorrected) stringByAppendingString:@" --end-to-end 1000"] ] within:120];
}
- (void)test034_time_1080_5 {
  [self bench:@[ @"720 --level 1080-5 --end-to-end 300" ] within:120];
}
- (void)test035_two_new_frames {
  [self bench:@[ @"720 --seconds 5" ] within:120];
}

// The variants. There and back, as the clock drifts
- (void)test040_sums_in_fp16 {
  write_fp16_kernels();
  NSMutableArray* const runs = [NSMutableArray new];
  for (NSString* name in @[ @"720-5", @"360-4" ]) {
    NSString* const l = level(name, kCorrected);
    [runs addObject:[l stringByAppendingString:@" --seconds 0 --source fp16.metal"]];
    for (NSString* source in @[ @"", @" --source fp16.metal", @" --source fp16.metal", @"" ])
      [runs addObject:[NSString stringWithFormat:@"%@ --end-to-end 300%@", l, source]];
  }
  [self bench:runs within:240];
}
- (void)cut:(NSString*)way {
  [self bench:@[
    [NSString stringWithFormat:@"720 --level 720-5 --seconds 0 --cut %@", way], [NSString stringWithFormat:@"720 --level 720-5 --end-to-end 200 --cut %@", way],
    [NSString stringWithFormat:@"360 --level 360-4 --end-to-end 200 --cut %@", way]
  ]
       within:120];
}
- (void)test041_cut_4_1_4 {
  [self cut:@"4,1,4"];
}
- (void)test042_cut_4_4_4 {
  [self cut:@"4,4,4"];
}
- (void)test043_cut_2_1_4 {
  [self cut:@"2,1,4"];
}
- (void)test044_cut_2_4_4 {
  [self cut:@"2,4,4"];
}
- (void)test045_cut_4_1_2 {
  [self cut:@"4,1,2"];
}
- (void)test046_cut_2_2_2 {
  [self cut:@"2,2,2"];
}
- (void)test050_layers {
  [self bench:@[ @"720 --level 720-5 --seconds 0 --kernels", @"360 --level 360-4 --seconds 0 --kernels" ] within:180];
}
- (void)test051_tune {
  [self bench:@[ @"720 --level 720-5 --seconds 0 --tune" ] within:300];
}

// Only where RIFE_FAULTS is set: that a crash and a case without an end cost nothing but themselves
- (void)test060_crash {
  XCTSkipUnless(std::getenv("RIFE_FAULTS"));
  [self within:20
            do:^{
              std::abort();
              return 0;
            }];
}
- (void)test061_no_end {
  XCTSkipUnless(std::getenv("RIFE_FAULTS"));
  [self within:20
            do:^{
              sleep(1000);
              return 0;
            }];
}

// The long ones, which heat the phone: playback of 24 frames per second at 60 for a quarter of what is left, then frame after frame until the end
- (void)test070_playback {
  const int seconds = left() / 4;
  [self bench:@[ [NSString stringWithFormat:@"720 --level 720-5 --play 24 --seconds %d", seconds] ] within:seconds + 60];
}
- (void)test080_steady {
  const int seconds = left() - 75;
  [self bench:@[ [NSString stringWithFormat:@"720 --level 720-5 --seconds 0 --sustained %d", seconds] ] within:seconds + 60];
}
- (void)test090_end {  // hands on what the last case has written, if that crashed
  [self attach:news() as:@"before"];
  [self attach:[NSString stringWithContentsOfFile:log_file() encoding:NSUTF8StringEncoding error:nil] as:@"whole log"];
}

@end
