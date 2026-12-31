#include "tune.h"

#include <chrono>
#include <cmath>
#include <cstring>
#include <map>
#include <memory>
#include <utility>

#include "../../core/failure.h"
#include "../../core/tuning.h"
#include "../../core/warm_up.h"
#include "measure.h"
#include "network.h"

namespace {

using Clock = std::chrono::steady_clock;
double seconds_since(Clock::time_point t) { return std::chrono::duration<double>(Clock::now() - t).count(); }

struct Shown {  // a level
  rife_video video;
  int lines, block;
  Frames* frames;
  Network* network;
};

class Tuner {
 public:
  Tuner(Vulkan& vulkan, const Model& model, const std::vector<rife_video>& videos, const std::function<bool(double)>& progress)
      : vk(vulkan), weights(vulkan, model), progress(progress) {
    for (const rife_video& v : videos) {
      frames.push_back(std::make_unique<Frames>(vk, v, model.filter));
      Frames& f = *frames.back();
      show(f);
      const size_t first = networks.size();
      std::vector<Size> sizes;
      for (const Level& l : model.levels_for(v.width, v.height)) {
        const Size size = picture_size(v, l.lines, 0, model.padding());
        const auto n = static_cast<size_t>(std::find(sizes.begin(), sizes.end(), size) - sizes.begin());
        if (n == sizes.size()) {
          sizes.push_back(size), networks.push_back(std::make_unique<Network>(vk, weights, f, size, 0));
          vk.run(networks.back()->encode(0, false, 0));
        }
        levels.push_back({v, l.lines, l.block, &f, networks[first + n].get()});
      }
    }
  }

  Tuning run() {
    for (const Shown& l : levels) {
      if (!vk.d.in_order || (vk.d.generation && weights.model.rgb)) choose(l, true);
      choose(l, false), done();
    }
    return confirm();
  }

 private:
  void done() { ++steps, go_on(); }
  void go_on() const {
    if (!progress(static_cast<double>(steps) / static_cast<double>(2 * levels.size() + 1))) throw Failure(RIFE_FAILED, "cancelled");
  }

  // Two frames of a pattern that moves: how long a convolution takes does not depend on what it reads
  void show(Frames& f) {
    const Buf host = vk.buffer(f.bytes, true);
    for (int i = 0; i < 2; ++i) {
      size_t at = 0;
      for (const Frames::Plane& p : f.plane)
        for (int y = 0; y < p.given.h; ++y)
          for (int x = 0; x < p.given.w; ++x)
            host.host[at++] = static_cast<char>(120 + 60 * std::sin(static_cast<float>(x - 7 * i) / 23.f) * std::cos(static_cast<float>(y - 4 * i) / 17.f));
      vk.run([&](VkCommandBuffer c) {
        size_t from = 0;
        for (int p = 0; p < 3; ++p) vk.copy(c, host, from, f.slot[i].plane[p]), from += static_cast<size_t>(f.plane[p].given.w) * f.plane[p].given.h;
      });
      vk.run(f.prepare(i));
    }
  }

  // A new frame and the one before it, `cuts` as they shall be
  Program frame(const Shown& l, const Cuts& cuts, bool layouts = false) {
    vk.d.cuts = cuts, l.network->cut_again(layouts);
    Program p = l.frames->prepare(1);
    for (const Program& q : {l.network->encode(1, false, 0), l.network->flow_at(0, 1, Network::kMiddle, l.block),
                             l.network->output(0, 1, Network::kMiddle, Network::kMiddle, l.block, 0)})
      p.insert(p.end(), q.begin(), q.end());
    return p;
  }

  void warm(Stamped& work) {  // the same each time
    keep_busy(warm_up, [&] { return std::vector<double>{total(work.run())}; });
    if (!warm_up.settled()) busy();
  }
  static double total(const std::vector<double>& ms) { return std::accumulate(ms.begin(), ms.end(), 0.); }
  [[noreturn]] static void busy() { throw Failure(RIFE_BUSY, "other programs use the GPU, or its clock does not settle; nothing is changed"); }

  std::vector<Cuts::Cut> ways(const std::string& layer, bool layouts) const {
    const Device& d = vk.d;
    if (layouts) {
      if (layer == Cuts::kOutput) return {{-1}, {64}, {256}};
      const bool large = layer == Cuts::kEncoder || layer == Cuts::kFull;
      std::vector<Cuts::Cut> all;
      if ((large || d.plain) && d.map_images) {
        all.push_back({Cuts::BUFFERS});
        if (d.plain) all.push_back({Cuts::TEXELS});
        if (large) {
          all.push_back({Cuts::PLANE_MAPS});
          all.push_back({Cuts::PLANE_MAPS, 32, 16});
          all.push_back({Cuts::PLANE_MAPS, 256, 256});
        }
      }
      if (!large && d.chip_memory && !d.plain) all.insert(all.end(), {{Cuts::BUFFERS}, {Cuts::ON_CHIP}});
      if (weights.model.rgb && (d.rows() || d.generation) && layer != Cuts::kEncoder) all.insert(all.end(), {{Cuts::FUSED}, {Cuts::SEPARATE}});
      return all;
    }
#ifdef RIFE_METAL
    return {{4, 1, 4}, {4, 2, 4}, {4, 4, 4}, {4, 8, 4}, {2, 1, 4}, {2, 4, 4}, {4, 1, 2}, {4, 4, 2}, {2, 1, 2}, {2, 2, 2}, {2, 8, 2}, {3, 1, 4}, {3, 2, 4}};
#endif
    if (d.interleaved)
      return {{1, 8, 1}, {2, 8, 1}, {1, 4, 2}, {2, 4, 2}, {1, 2, 2}, {2, 2, 2}, {3, 2, 2}, {4, 2, 2}, {1, 1, 2}, {2, 1, 2}, {3, 1, 2}, {4, 1, 2}};
    if (!d.plain && layer.rfind("plain ", 0) != 0) {
      if (d.lane_is_row()) return {{1}, {24}, {96}};
      return {{1, 8, 1}, {2, 8, 1}, {2, 4, 2}, {2, 1, 4}, {4, 1, 4}, {8, 1, 1}, {3, 1, 2}, {4, 1, 2}, {3, 3, 2}, {4, 2, 2}, {2, 3, 2}};
    }
    std::vector<Cuts::Cut> all = {{8, 32}, {16, 4}, {8, 8}, {32, 1}, {16, 8}, {16, 16}, {32, 8}, {32, 2}, {8, 16}};
    if (d.addresses) all.push_back({0, 0, d.pointers ? 1 : 2});
    if (d.sets_lanes && !d.matrix)
      for (int lanes = std::max(4, d.least_lanes); lanes <= d.most_lanes; lanes *= 2) all.push_back({0, 0, lanes});
    return all;
  }

  // For the layers of a level that no other one had: every way in turn, inside of whole frames
  void choose(const Shown& l, bool layouts) {
    using Layer = std::pair<std::string, int>;
    std::map<Layer, std::vector<Cuts::Cut>> choices;
    const Program present = frame(l, cuts, layouts);
    size_t count = 0;
    for (const Launch& x : present) {
      const Layer key{x.layer, x.places};
      if (x.layer.empty() || choices.count(key) || cuts.layers[x.layer].count(x.places)) continue;
      auto& list = choices[key];
      list = ways(x.layer, layouts);
      count = std::max(count, list.size());
    }
    if (!count) return;
    std::vector<Program> programs = {present};
    for (size_t i = 0; i < count; ++i) {
      Cuts all = cuts;
      for (const auto& [key, list] : choices)
        if (i < list.size()) all.layers[key.first][key.second] = list[i];
      programs.push_back(frame(l, all, layouts));
    }
    std::vector<std::unique_ptr<Stamped>> timed;
    for (const Program& p : programs) go_on(), timed.push_back(std::make_unique<Stamped>(vk, Timed::repeated(p, 2)));  // the first frame wakes the caches
    warm(*timed[0]);

    std::map<Layer, std::vector<std::vector<double>>> times;
    std::vector<double> whole;
    const Clock::time_point begin = Clock::now();
    for (size_t r = 0; r < 12 || (r < 40 && seconds_since(begin) < 1); ++r) {
      go_on();
      for (const auto& [key, list] : choices) times[key].emplace_back(list.size() + 1, 0.);
      for (size_t i = 0; i <= timed.size(); ++i) {  // there and back, the present way at both ends
        const size_t way = (r & 1 ? timed.size() - i : i) % timed.size();
        const Program& p = programs[way];
        const std::vector<double> ms = timed[way]->run();
        if (!way) whole.push_back(total(ms));
        for (size_t n = 0; n < p.size(); ++n)
          if (const auto it = times.find({p[n].layer, p[n].places}); it != times.end() && way < it->second.back().size())
            it->second.back()[way] += ms[p.size() + n] / (way ? 1 : 2);
      }
    }
    if (!steady(whole)) busy();
    for (const auto& [layer, rounds] : times) {
      const size_t best = fastest_way(rounds);
      cuts.layers[layer.first][layer.second] = best ? choices.at(layer)[best - 1] : Cuts::Cut{};
    }
  }

  // Whole frames of both kinds in turn. Cuts of a level that is slower with them, or shows another picture, go, and then the other levels are timed again
  Tuning confirm() {
    Tuning t;
    bool gains = false;
    for (bool again = true; again;) {
      again = gains = false, t.gains.clear(), steps = static_cast<int>(levels.size());
      for (const Shown& l : levels) {
        const Program before = frame(l, {}), after = frame(l, cuts);
        const auto [ms, shares] = compare(before, after);
        const double middle = at_share(shares, 0.5);
        const bool same = shares.size() == 1, right = same || same_picture(l, before, after), won = right && faster(shares, 0.01);
        t.gains.push_back({l.video.width, l.video.height, l.lines, l.block + 1, ms, won ? ms * middle : ms});
        gains |= won;
        if (!same && (!right || middle > 1)) {
          for (const Program& p : {after, frame(l, cuts, true)})
            for (const Launch& x : p)
              if (!x.layer.empty()) cuts.layers[x.layer][x.places] = {};
          again = true;
          break;
        }
        done();
      }
    }
    if (!gains) cuts = {};
    vk.d.cuts = t.cuts = cuts;
    return t;
  }

  // ms of a frame as it was, and what the other one takes of that in every round; {1} if they are the same
  std::pair<double, std::vector<double>> compare(const Program& before, const Program& after) {
    const bool same = std::equal(before.begin(), before.end(), after.begin(), after.end(), [](const Launch& a, const Launch& b) {
      return a.kernel.key() == b.kernel.key() && std::equal(std::begin(a.groups), std::end(a.groups), std::begin(b.groups));
    });
    constexpr int kTogether = 3;
    const auto timed = [&](const Program& p) {
      std::vector<char> ends(kTogether * p.size(), 0);
      for (int i = 1; i <= kTogether; ++i) ends[i * p.size() - 1] = 1;
      return Stamped(vk, Timed::repeated(p, kTogether), ends);
    };
    Stamped a = timed(before), b = timed(after);
    const auto run = [](Stamped& s) {
      const std::vector<double> ms = s.run();
      return (total(ms) - ms[ms.size() / kTogether - 1]) / (kTogether - 1);  // the first one finds the caches of the other kind
    };
    warm(a);
    std::vector<double> ms, shares;
    const Clock::time_point begin = Clock::now();
    for (int r = 0; r < 10 || (r < 60 && seconds_since(begin) < 1); ++r) {
      const double first = run(a), second = run(b), third = run(b), last = run(a);
      ms.push_back((first + last) / 2), shares.push_back((second + third) / (first + last));
    }
    if (!steady(ms)) busy();
    return {mean(ms), same ? std::vector<double>{1} : shares};
  }

  bool same_picture(const Shown& l, const Program& before, const Program& after) {
    const Frames& f = *l.frames;
    std::vector<uint8_t> made[2];
    // Slot 0 stays encoded between measurements. For the picture both frames must use the same encoder.
    for (const int i : {1, 0}) {
      vk.d.cuts = i ? cuts : Cuts{};
      l.network->cut_again();
      vk.run(l.network->encode(0, false, 0));
      vk.run(i ? after : before);
      made[i].resize(f.words * 4);
      vk.download(f.output, made[i].data(), made[i].size());
    }
    double sum = 0;
    for (size_t i = 0; i < made[0].size(); ++i) sum += std::pow(made[0][i] - made[1][i], 2);
    return sum <= 0.065 * static_cast<double>(made[0].size());  // 60 dB
  }

  Vulkan& vk;
  PackedWeights weights;
  const std::function<bool(double)>& progress;
  std::vector<std::unique_ptr<Frames>> frames;
  std::vector<std::unique_ptr<Network>> networks;
  std::vector<Shown> levels;
  Cuts cuts;
  int steps = 0;
  WarmUp warm_up;
};

}  // namespace

Tuning tune(Vulkan& vk, const Model& model, const std::vector<rife_video>& videos, const std::function<bool(double)>& progress) {
  return Tuner(vk, model, videos, progress).run();
}

Tuning Engine::tune(const Model& model, const rife_options& options, const std::string& kernels, const std::vector<rife_video>& videos,
                    const std::function<bool(double)>& progress) {
  Vulkan vk(options.gpu, options.cache ? options.cache : "", false, kernels);
  vk.keep_no_kernels();
  return ::tune(vk, model, videos, progress);
}
