#include "network.h"

#include "action.h"

namespace {

rife* open(const std::string& model, int gpu, const rife_video& video, bool realtime) {
  const rife_options options{model.c_str(), gpu, 0, realtime, nullptr};
  if (rife* const r = rife_open(&options, &video)) return r;
  const int why = rife_error_code();
  throw Error(why == RIFE_BAD_MODEL   ? "model_missing"
              : why == RIFE_NO_DEVICE ? "no_device"
                                      : "device_failed",
              rife_error(), why == RIFE_FAILED ? kFailed : kNotRun);
}

}  // namespace

Network::Network(const std::string& model, int gpu, const rife_video& video, bool realtime) : r_(open(model, gpu, video, realtime)) {}

void Network::interpolate(const rife_frame& a, const rife_frame& b, double t, int level, rife_output& out) const {
  if (rife_interpolate(r_, &a, &b, static_cast<float>(t), level, &out)) throw Error("device_failed", rife_error());
}
