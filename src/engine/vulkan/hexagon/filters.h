// The network's weights for the matrix unit of the DSP (dsp/net.c), one block of fp16 in the order in which it computes: encoder, then every block.
//
// A layer: [output tile][tap][input tile] tiles of 32 x 32 channels, a tile is [input channel pair: 16][output channel: 32][input channel of the pair: 2];
// behind it one vector of 128 bytes per output tile, every bias twice.
//
// Layers with 16 channels or fewer work on pairs of neighbouring pixels as 32 channels. Their input is stored as the pairs (x - 1, x) for even x, so that an
// output pair (x, x + 1) needs two tiles per row and not three. The full-resolution block starts behind entry.0, which the GPU computes with its input,
// and gives flow and mask on the grid of its ResConvs.
#pragma once
#include <cstdint>
#include <vector>

#include "../../../core/model.h"

std::vector<uint16_t> hexagon_filters(const Model& model);
