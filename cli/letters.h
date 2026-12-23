// The short form of the command line, `rife -i clip.mp4 -o out.mp4`, with the letters of rife-ncnn-vulkan, so that programs which start that one can start this
// one instead. docs/cli.md
#pragma once
#include <string>
#include <vector>

int run_letters(const std::vector<std::string>& given);  // returns the exit status
