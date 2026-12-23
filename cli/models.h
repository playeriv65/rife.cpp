// The networks on this computer, and those that can be downloaded.
#pragma once
#include <string>

#include "action.h"

// The file of a model: the later one of those beside the program and of the user for a name, or the path itself
std::string file_of_model(const std::string& model);

Json list_models(const Arguments& a, const Run& run);
Json download_model(const Arguments& a, const Run& run);
Json remove_model(const Arguments& a, const Run& run);
