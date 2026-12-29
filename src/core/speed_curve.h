// A speed that changes along a video: which time of the source the result shows at every moment, and how long it is.
#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <map>
#include <sstream>
#include <string>
#include <vector>

#include "failure.h"

struct SpeedPoint {
  double time, speed;  // s in the source; 2: twice as fast
};

// Between the points the logarithm of the speed is a monotone cubic (Fritsch and Carlson): 1 to 1/4 looks like 1 to 4 upside down, and the speed never leaves
// the range between two neighbours. Before the first point and after the last one it stays
class SpeedCurve {
 public:
  explicit SpeedCurve(double speed) : SpeedCurve(std::vector<SpeedPoint>{{0, speed}}) {}
  explicit SpeedCurve(const std::vector<SpeedPoint>& points) {
    if (points.empty()) throw Failure(RIFE_BAD_ARGUMENT, "a speed curve needs a point");
    for (const SpeedPoint& p : points) {
      if (!(p.speed > 0) || !std::isfinite(p.speed) || !std::isfinite(p.time)) throw Failure(RIFE_BAD_ARGUMENT, "the speeds of a curve are greater than 0");
      if (p.time < 0 || (!knots_.empty() && p.time <= knots_.back().time)) throw Failure(RIFE_BAD_ARGUMENT, "the times of a speed curve rise from 0 on");
      if (knots_.empty() && p.time > 0) knots_.push_back({0, std::log(p.speed), 0});
      knots_.push_back({p.time, std::log(p.speed), 0});
    }
    for (size_t i = 1; i + 1 < knots_.size(); ++i) {
      const double before = knots_[i].time - knots_[i - 1].time, after = knots_[i + 1].time - knots_[i].time;
      const double rise = (knots_[i].log - knots_[i - 1].log) / before, next = (knots_[i + 1].log - knots_[i].log) / after;
      if (rise * next > 0) knots_[i].slope = 3 * (before + after) / ((2 * after + before) / rise + (after + 2 * before) / next);
    }
    for (size_t i = 0; i + 1 < knots_.size(); ++i)
      for (int k = 0; k < kPieces; ++k) add(knots_[i].time + (knots_[i + 1].time - knots_[i].time) * k / kPieces);
    add(knots_.back().time);
  }

  bool varies() const { return knots_.size() > 1; }
  double speed(double source) const {
    const auto next = std::upper_bound(knots_.begin(), knots_.end(), source, [](double s, const Knot& k) { return s < k.time; });
    if (next == knots_.begin() || next == knots_.end()) return std::exp(next == knots_.end() ? knots_.back().log : knots_.front().log);
    const Knot &a = *(next - 1), &b = *next;
    const double h = b.time - a.time, x = (source - a.time) / h, y = 1 - x;
    return std::exp(y * y * ((1 + 2 * x) * a.log + x * h * a.slope) + x * x * ((1 + 2 * y) * b.log - y * h * b.slope));
  }

  // When the result shows this time of the source: the integral of 1 / speed. Both in seconds from the beginning
  double output(double source) const {
    if (source <= 0) return source / speed(0);
    const size_t i = std::upper_bound(source_.begin(), source_.end(), source) - source_.begin() - 1;
    return output_[i] + (i + 1 == source_.size() ? (source - source_[i]) / speed(source) : integral(source_[i], source));
  }
  // The other way round
  double source(double output) const {
    if (output <= 0) return output * speed(0);
    const size_t i = std::upper_bound(output_.begin(), output_.end(), output) - output_.begin() - 1;
    const double from = source_[i], left = output - output_[i];
    if (i + 1 == source_.size()) return from + left * speed(from);
    double s = from + (source_[i + 1] - from) * left / (output_[i + 1] - output_[i]);
    for (int k = 0; k < 8; ++k) {  // Newton: the speed hardly changes within a piece
      const double step = (left - integral(from, s)) * speed(s);
      s = std::clamp(s + step, from, source_[i + 1]);
      if (std::abs(step) < 1e-13 * source_[i + 1]) break;
    }
    return s;
  }

 private:
  static constexpr int kPieces = 32;  // between two points: the rule below then is exact but for the rounding of the numbers
  struct Knot {
    double time, log, slope;
  };
  // Gauss and Legendre, five places
  double integral(double from, double to) const {
    constexpr std::array<double, 3> kAt = {0, 0.538469310105683091, 0.906179845938663993},
                                    kWeight = {0.568888888888888889, 0.478628670499366468, 0.236926885056189088};
    const double middle = (from + to) / 2, half = (to - from) / 2;
    double sum = kWeight[0] / speed(middle);
    for (int i = 1; i < 3; ++i) sum += kWeight[i] * (1 / speed(middle - half * kAt[i]) + 1 / speed(middle + half * kAt[i]));
    return half * sum;
  }
  void add(double source) {
    output_.push_back(source_.empty() ? 0 : output_.back() + integral(source_.back(), source));
    source_.push_back(source);
  }
  std::vector<Knot> knots_;
  std::vector<double> source_, output_;  // the same moments in both
};

// Shapes by name
inline const std::map<std::string, std::string>& speed_shapes() {
  static const std::map<std::string, std::string> all = {
      {"hero", "30%:1 42%:0.25 58%:0.25 70%:1"},  // into slow motion and back
      {"bullet", "25%:3 42%:0.25 58%:0.25 75%:3"}, {"jump", "40%:1 50%:6 60%:1"}, {"ease_in", "0%:0.25 50%:1"}, {"ease_out", "50%:1 100%:0.25"},
  };
  return all;
}

// "0:1 2.5:0.25 100%:1", time and speed of every point, or the name of a shape. seconds: how long the source is, for times in percent
inline std::vector<SpeedPoint> speed_points(const std::string& text, double seconds) {
  constexpr double kSlowest = 0.05, kFastest = 20;
  const auto shape = speed_shapes().find(text);
  std::istringstream words(shape == speed_shapes().end() ? text : shape->second);
  std::vector<SpeedPoint> points;
  for (std::string word; words >> word;) {
    const char* const colon = std::strchr(word.c_str(), ':');
    char *time_end = nullptr, *speed_end = nullptr;
    double time = std::strtod(word.c_str(), &time_end);
    const double speed = colon ? std::strtod(colon + 1, &speed_end) : 0;
    if (time_end != word.c_str() && *time_end == '%') time *= seconds / 100, ++time_end;
    if (!colon || time_end == word.c_str() || time_end != colon || speed_end == colon + 1 || *speed_end)
      throw Failure(RIFE_BAD_ARGUMENT, word + " is neither the name of a speed curve nor time:speed, such as 2:0.25 or 50%:0.25");
    if (!(speed >= kSlowest && speed <= kFastest)) throw Failure(RIFE_BAD_ARGUMENT, word + ": the speed goes from 0.05 to 20");
    points.push_back({time, speed});
  }
  return points;
}
