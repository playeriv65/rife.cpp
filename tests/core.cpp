// For tests/test_timeline.py, which goes through two hours of frames, tests/test_choice.py and tests/test_compiler.py: what needs no GPU
#include <map>
#include <stdexcept>
#include <string>

#include "../src/core/choice.h"
#include "../src/core/timeline.h"
#include "../src/engine/vulkan/compiler.h"

#ifdef _WIN32
#define EXPORT extern "C" __declspec(dllexport)
#else
#define EXPORT extern "C" __attribute__((visibility("default")))
#endif

static LevelChoice::Time at(double seconds) {
  return LevelChoice::Time(std::chrono::duration_cast<LevelChoice::Time::duration>(std::chrono::duration<double>(seconds)));
}

// Positions of the output frames 0, 1, ... that the durations of the source frames reach; returns how many
EXPORT int64_t by_time(const int64_t* num, const int64_t* den, int64_t frames, int64_t step_num, int64_t step_den, int keep, int64_t* frame, double* t) {
  Starts starts;
  for (int64_t k = 0; k < frames; ++k) starts.add(k, unrounded({num[k], den[k]}));
  int64_t n = 0;
  for (;; ++n) {
    const std::optional<Position> p = keep ? starts.at_keeping(n, {step_num, step_den}) : starts.at(n, {step_num, step_den});
    if (!p) return n;
    frame[n] = p->frame, t[n] = p->t;
  }
}

// The same for a clip of constant rate; `count` output frames
EXPORT void by_step(int64_t num, int64_t den, int keep, int64_t count, int64_t* frame, double* t) {
  const Step step(num, den);
  for (int64_t n = 0; n < count; ++n) {
    const Position p = keep ? step.at_keeping(n) : step.at(n);
    frame[n] = p.frame, t[n] = p.t;
  }
}

EXPORT void unround(int64_t* num, int64_t* den, int64_t frames) {
  for (int64_t k = 0; k < frames; ++k) {
    const Duration d = unrounded({num[k], den[k]});
    num[k] = d.num, den[k] = d.den;
  }
}

EXPORT LevelChoice* choice_new(const double* alone, int levels) { return new LevelChoice(std::vector<double>(alone, alone + levels)); }
EXPORT void choice_delete(LevelChoice* c) { delete c; }
EXPORT int choice_pick(LevelChoice* c, double most, int best, double seconds) { return c->pick(most, best, at(seconds)); }
EXPORT void choice_add(LevelChoice* c, int level, uint64_t pair, double ms, double seconds) { c->add(level, pair, pair + 1, ms, at(seconds)); }

// `work` is called with the number of a kernel, `rest` when the cache should be saved
EXPORT Compiler* compiler_new(int threads, void (*rest)()) { return new Compiler(threads, rest); }
EXPORT void compiler_delete(Compiler* c) { delete c; }
struct Asked {
  std::map<int, Compiler::Ticket> tickets;
};
EXPORT Asked* asked_new() { return new Asked; }
EXPORT void asked_delete(Asked* a) { delete a; }
EXPORT void compiler_add(Compiler* c, Asked* a, int number, int soon, int (*work)(int)) {
  a->tickets[number] = c->add(
      [=] {
        if (!work(number)) throw std::runtime_error("kernel " + std::to_string(number));
      },
      soon != 0);
}
EXPORT void compiler_hurry(Compiler* c, Asked* a, int number) { c->hurry(a->tickets.at(number)); }
EXPORT int compiler_wait(Compiler* c, Asked* a, int number) {  // 0: it failed
  try {
    c->wait(a->tickets.at(number));
    return 1;
  } catch (const std::exception&) {
    return 0;
  }
}
EXPORT int compiler_stop(Compiler* c) { return c->stop(); }

EXPORT LevelChoice* choice_unready(int levels) { return new LevelChoice(levels); }
EXPORT void choice_ready(LevelChoice* c, int level, double alone) { c->ready(level, alone); }
EXPORT double choice_milliseconds(LevelChoice* c, int level) { return c->milliseconds(level); }
