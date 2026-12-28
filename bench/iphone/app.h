// What the app offers to the tests that Xcode runs in it (tests.mm)
#pragma once
#import <Foundation/Foundation.h>

extern int console;    // where stderr went before the app turned it into the log
NSString* log_file();  // everything that bench writes, at once
NSString* heat();      // as the system names it
void print(NSDictionary* line);
void write_fp16_kernels();   // fp16.metal, for --source
int run(NSString* options);  // of bench, behind the name of the clip; 0: all right
