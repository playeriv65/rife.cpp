// Write two different pictures alternately, 40 per submission. A read of only the
// last output would miss the fault halfway through the eleventh submission.
#include "../bench/samples.h"

int main() {
  Vulkan vk(0, ".", true);
  const Frames frames(vk, {8, 8, 8, 1, 1, 0}, Model::BSPLINE);
  for (const bool persistent : {false, true}) {
    PictureSamples checks(vk, frames, persistent);
    for (int base = 0; base < 1000; base += 40) {
      Program p;
      for (int i = 1; i <= 40; ++i) {
        const int n = base + i;
        const bool wrong = persistent ? n >= 417 : n == 417;
        const unsigned delta = wrong ? 9 : persistent && n % 3 == 0 ? 1 : 0;
        // The first word is sampled in an 8x8 picture.
        Launch fill;
        fill.word = frames.output;
        fill.value = (i % 2 ? 100 : 200) + delta;
        p.push_back(fill);
        checks.append_to(p);
      }
      vk.run(p);
      checks.read({3, 0, 0.4f}, 20, 2);
    }
    checks.report();
  }
}
