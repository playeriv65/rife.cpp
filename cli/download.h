// Files over https with the program curl, which Windows (since 10, 1803), macOS and nearly every Linux bring along: no library, and its certificates are those
// of the system.
#pragma once
#include <cstddef>
#include <functional>
#include <string>

// Hands over the pieces of the file as they arrive. Throws curl_missing or no_connection, also when the file ends too early and
// when nearly nothing arrives for `patience` seconds
void download(const std::string& address, int patience, const std::function<void(const char*, size_t)>& take);
