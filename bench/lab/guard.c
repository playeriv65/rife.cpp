// Loaded into every program of the lab (LD_PRELOAD). A crash then ends the program with its call stack in its own output and the status that a shell would
// show. Left to the system it is written to the log as a crash of the app, and Test Lab ends the whole run.
#include <dlfcn.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <unwind.h>

static void say(const char* s) { (void)!write(STDOUT_FILENO, s, strlen(s)); }

static _Unwind_Reason_Code frame(struct _Unwind_Context* c, void* count) {
  const uintptr_t pc = _Unwind_GetIP(c);
  Dl_info in = {0};
  char line[512];
  dladdr((void*)pc, &in);
  snprintf(line, sizeof(line), "#%02d %s+0x%lx (%s)\n", (*(int*)count)++, in.dli_fname ? in.dli_fname : "?", (unsigned long)(pc - (uintptr_t)in.dli_fbase),
           in.dli_sname ? in.dli_sname : "");
  say(line);
  return *(int*)count < 40 ? _URC_NO_REASON : _URC_END_OF_STACK;
}

static void crashed(int number, siginfo_t* info, void* context) {
  (void)context;
  signal(SIGALRM, SIG_DFL), alarm(5);  // should the walk itself get stuck
  char line[128];
  snprintf(line, sizeof(line), "\ncrashed: signal %d, code %d, address %p, thread %d\n", number, info->si_code, info->si_addr, gettid());
  say(line);
  int count = 0;
  _Unwind_Backtrace(frame, &count);
  _exit(128 + number);
}

__attribute__((constructor)) static void begin(void) {
  static char stack[1 << 16];
  const stack_t own = {.ss_sp = stack, .ss_size = sizeof(stack)};
  sigaltstack(&own, NULL);
  struct sigaction a = {.sa_sigaction = crashed, .sa_flags = SA_SIGINFO | SA_ONSTACK | SA_RESETHAND};
  const int all[] = {SIGSEGV, SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGTRAP, SIGSYS};
  for (unsigned i = 0; i < sizeof(all) / sizeof(*all); ++i) sigaction(all[i], &a, NULL);
}
