#include "network.h"

#include "action.h"

rife* Network::open(const Computing& c, const rife_video& video, bool realtime) {
  const auto given = [](const std::string& s) { return s.empty() ? nullptr : s.c_str(); };
  const rife_options options{c.model.c_str(), c.gpu, 0, realtime, nullptr, c.gpu_mhz, c.off, given(c.output_filter), given(c.arithmetic)};
  if (rife* const r = rife_open(&options, &video)) return r;
  const int why = rife_error_code();
  throw Error(why == RIFE_BAD_ARGUMENT ? "bad_argument"
              : why == RIFE_BAD_MODEL  ? "model_missing"
              : why == RIFE_NO_DEVICE  ? "no_device"
                                       : "device_failed",
              rife_error(), why == RIFE_FAILED ? kFailed : kNotRun);
}

void Network::interpolate(const rife_frame& a, const rife_frame& b, double t, int level, rife_output& out) const {
  if (rife_interpolate(r_, &a, &b, static_cast<float>(t), level, &out)) throw Error("device_failed", rife_error());
}
