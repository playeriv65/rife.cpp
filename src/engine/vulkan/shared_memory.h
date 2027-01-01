#pragma once
#include <vulkan/vulkan.h>

inline uint32_t shared_memory_types(const VkPhysicalDeviceMemoryProperties& mem, uint32_t external, uint32_t buffer) {
  uint32_t bits = 0;
  for (uint32_t i = 0; i < mem.memoryTypeCount; ++i)
    if (!(mem.memoryTypes[i].propertyFlags & (VK_MEMORY_PROPERTY_PROTECTED_BIT | VK_MEMORY_PROPERTY_LAZILY_ALLOCATED_BIT))) bits |= 1u << i;
  return bits & external & buffer;
}
