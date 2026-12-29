// Sound at a speed that changes, with its pitch kept.
#pragma once
#include <functional>
#include <string>
#include <vector>

// Writes sound stream `stream` of `input` to `output`, a file of its own. source: which time of the input, s, is heard at a time of the output; it ends at
// `to`. codec: options of ffmpeg
void retime_sound(const std::string& input, int stream, int channels, const std::function<double(double)>& source, double to,
                  const std::vector<std::string>& codec, const std::string& output);
