// How the channels of a convolution are cut into steps of the matrix units, C[M][N] += A[M][K] B[K][N]: M pixels, K input channels, N output channels
#pragma once
#include <algorithm>
#include <vector>

struct MatrixStep {
  int M, N, K;
  bool fp32;  // its sums, else fp16
};

struct MatrixSteps {
  int M = 0, N = 0;           // of all of them
  std::vector<int> K = {16};  // the largest first
  bool fp32_sums = false;

  // The steps for so many input channels: the largest first, smaller ones for the rest, and nothing padded but the last of the smallest. Output channels are
  // cut into N, the smallest that the driver has: on NVIDIA, where there is a choice, both were the fastest for every width (docs/vulkan.md)
  std::vector<int> cut(int channels) const {
    std::vector<int> all;
    for (int left = (channels + K.back() - 1) / K.back() * K.back(); left > 0; left -= all.back())
      all.push_back(*std::find_if(K.begin(), K.end(), [&](int k) { return k <= left; }));
    return all;
  }
};

// Of the steps on fp16 that a driver lists, those that the kernels are written for (kernels.txt): the most pixels, then the fewest outputs, and fp32 sums where
// it has them. M is 0 if there are none
inline MatrixSteps choose(const std::vector<MatrixStep>& listed) {
  const auto has = [&](int M, int N, int K, bool fp32) {
    return std::any_of(listed.begin(), listed.end(), [&](const MatrixStep& s) { return s.M == M && s.N == N && s.K == K && s.fp32 == fp32; });
  };
  static constexpr struct {
    int M, N;
  } kKernels[] = {{64, 64}, {16, 8}, {16, 16}, {8, 8}, {8, 16}};
  for (const auto& [M, N] : kKernels)
    for (const bool fp32 : {true, false}) {
      if (!has(M, N, 16, fp32)) continue;
      if (M != 16 || N != 8) return {M, N, {16}, fp32};
      if (has(16, 8, 8, fp32) && has(16, 16, 16, fp32)) return {M, N, {16, 8}, fp32};  // the encoder takes 16 x 16 x 16
    }
  return {};
}
