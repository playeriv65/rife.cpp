// The fastest cuts for the layers of a network on this very GPU, found by timing whole frames (docs/vulkan.md)
#pragma once
#include <functional>
#include <vector>

#include "../engine.h"
#include "vulkan.h"

// For all levels of these kinds of video. Leaves `vk.d.cuts` with what it returns. progress: 0 to 1, returns whether to go on. Throws RIFE_BUSY
Tuning tune(Vulkan& vk, const Model& model, const std::vector<rife_video>& videos, const std::function<bool(double)>& progress);
