// The network's weights in the order of the kernels.
#pragma once
#include <array>
#include <cstdint>
#include <string>
#include <vector>

#include "../../core/model.h"

// Of a model in 8 bit the maps hold codes. Its layers compute sum * scale + bias (+ residual * code of the same channel) -> code, with filters of codes too. In
// fp16: all layers of the encoder, which take and give values except for the features; of what a block reads, everything but the features
struct Layer {  // [output channel][tap][input channel], bias [output channel]
  int n, taps, k;
  std::vector<uint16_t> w;
  std::vector<float> b, scale, residual;  // the latter two of a model in 8 bit
  // A 3x3 or 1x1 convolution of the model file. The transposed ones (encoder.3, block.K.last) become four convolutions with 2 x 2 taps, one per parity of the
  // output pixel; their output channels are [parity][channel], and [parity][pixel of the 2 x 2 of PixelShuffle][the first `values` of flow, mask, features]
  Layer(const Model& m, const std::string& name, int values = 0);
  uint16_t at(int row, int tap, int in) const { return row < 0 || row >= n || in >= k ? 0 : w[(static_cast<size_t>(row) * taps + tap) * k + in]; }
  // The same filter with 3 x 3 taps: those of a transposed convolution lie at another place of them for every parity
  uint16_t at3x3(int row, int tap, int in) const {
    if (taps != 4) return at(row, tap, in);
    const int parity = row * 4 / n, y = tap / 3 - (parity >> 1), x = tap % 3 - (parity & 1);
    return y >= 0 && y < 2 && x >= 0 && x < 2 ? at(row, y * 2 + x, in) : 0;
  }
  float bias(int row) const { return row < 0 || row >= n ? 0 : b[row]; }

 private:
  template <class Put, class Add>
  void walk(const Tensor& weight, int values, const std::vector<int>& inputs, const Put& put, const Add& add);
  void integers(const Model& m, const std::string& name, int values);
};
inline int tiles(int n, int size) { return (n + size - 1) / size; }

// The output channels that a kernel computes, as rows of the layer; -1: zero
using Rows = std::vector<int>;
Rows rows(int first, int n);
// lastconv of a block that others follow: [parity][pixel of the 2 x 2] 16 values: flow 0-3, mask 4, three unused, features 8-15
Rows level_rows();
// The same without the features: [parity][row of the 2 x 2][two pixels] 8 values: flow, mask, three unused. `values`: per pixel in the layer
Rows flow_rows(int values);
// Those rows as conv_shared.slang computes them: [parity] the flow of the four pixels, their masks, four unused
Rows close_rows(const Rows& flow);
// lastconv of the full-resolution block, one parity: the flow of the four pixels, then their masks
Rows frame_rows(int parity);
// The same block's last layer as a plain convolution: flow, mask, three unused
Rows cell_rows();

// Matrix kernels: [N output channels][tap][step of 16][output channel][input channel] fp16, then [tap][step of 8]... steps: the input channels of each
// (MatrixSteps::cut), without them 16 for all. rows: FILTER_ROWS in matrix.slang
std::vector<uint16_t> fragments(const Layer& l, const Rows& r, int N, std::vector<int> steps = {}, bool rows = false);
// conv_shared.slang: [8 output channels][round][lane][step of 16][half of the inputs][output channel] fp16. A round is 32 inputs: 8 channels of a tap from each
// of four lanes; first all taps of 32 channels, then of the next ones; at the end the channels left over. `eights`: of input channels in the map
std::vector<uint16_t> shared_filter(const Layer& l, const Rows& r, int eights, const std::array<int, 128>& places);
std::vector<int8_t> fragments8(const Layer& l, const Rows& r, int N);  // of filters with 8 bit
std::vector<float> scales(const Layer& l, const Rows& r, int N);       // [output channel] scale, bias, residual, 0
// Plain arithmetic, the filter in a storage buffer: [CO output channels][tap][4 input channels, whole chunks of 16][4 output channels][input channel][output
// channel] fp16. For half products the filter is four times as large.
std::vector<uint16_t> plain_filter(const Layer& l, const Rows& r, int CO, bool half_products);
// The three convolutions of the fused Encoder: [layer][tap of 3 x 3][output channel][input channel] fp16; the transposed one has 2 x 2 taps per parity
std::vector<uint16_t> encoder_filters(const Layer& conv1, const Layer& conv2, const Layer& conv3);
std::vector<float> biases(const Layer& l, const Rows& r, int N);  // padded to a multiple of N
// Plain arithmetic, the filter in a uniform buffer: [tap][4 input channels][4 output channels][input channel][output channel] fp32, one value per tap for a
// single input channel
void uniform_filter(std::vector<float>& f, const Layer& l, const Rows& r);
std::vector<float> uniform(const Layer& l, const Rows& r);  // the bias behind the filter
std::vector<float> uniform_transposed(const Layer& l);      // the Encoder's last layer: the filters of the four parities, one bias

std::vector<uint16_t> halves(const std::vector<float>& v);  // fp32 to fp16, to nearest, ties to even
float half_to_float(uint16_t h);
