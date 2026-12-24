// The mpv of the app as a program, for test/android/links_test.dart: arguments are name, value, name, value ...
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

char *kit_mpv_start(const char *const *options, int count, void (*ended)(int unused));

static void over(int unused) {
  (void)unused;
  exit(0);
}

int main(int count, char **arguments) {
  char *wrong = kit_mpv_start((const char *const *)arguments + 1, count - 1, over);
  if (wrong) return fprintf(stderr, "%s\n", wrong), 1;
  while (1) pause();
}
