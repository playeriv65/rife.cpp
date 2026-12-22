#include "json.h"

#include <cmath>
#include <cstdio>

namespace {

std::string quoted(const std::string& s) {
  std::string out = "\"";
  for (const char c : s) {
    if (c == '"' || c == '\\') {
      out += '\\';
      out += c;
    } else if (static_cast<unsigned char>(c) < 0x20) {
      char code[8];
      std::snprintf(code, sizeof(code), "\\u%04x", c);
      out += code;
    } else {
      out += c;
    }
  }
  return out + '"';
}

struct Writer {
  std::string operator()(std::monostate) const { return "null"; }
  std::string operator()(bool v) const { return v ? "true" : "false"; }
  std::string operator()(int64_t v) const { return std::to_string(v); }
  std::string operator()(double v) const {
    if (!std::isfinite(v)) return "null";
    char number[32];
    std::snprintf(number, sizeof(number), "%.6g", v);
    return number;
  }
  std::string operator()(const std::string& v) const { return quoted(v); }
  std::string operator()(const Json::Array& v) const {
    std::string s;
    for (const Json& item : v) s += (s.empty() ? "" : ", ") + item.text();
    return '[' + s + ']';
  }
  std::string operator()(const Json::Object& v) const {
    std::string s;
    for (const auto& [key, item] : v) s += (s.empty() ? "" : ", ") + quoted(key) + ": " + item.text();
    return '{' + s + '}';
  }
};

}  // namespace

std::string Json::text() const { return std::visit(Writer(), value_); }
