#include "json.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <stdexcept>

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

class Reader {
 public:
  explicit Reader(const std::string& text) : at_(text.c_str()), end_(at_ + text.size()) {}

  Json whole() {
    Json v = value(0);
    space();
    if (at_ != end_) wrong();
    return v;
  }

 private:
  [[noreturn]] static void wrong() { throw std::runtime_error("this is not JSON"); }
  void space() {
    while (at_ != end_ && (*at_ == ' ' || *at_ == '\n' || *at_ == '\r' || *at_ == '\t')) ++at_;
  }
  bool next(char c) {
    space();
    if (at_ == end_ || *at_ != c) return false;
    ++at_;
    return true;
  }
  bool word(const char* w) {
    const size_t n = std::char_traits<char>::length(w);
    if (static_cast<size_t>(end_ - at_) < n || std::char_traits<char>::compare(at_, w, n) != 0) return false;
    at_ += n;
    return true;
  }

  Json value(int depth) {
    if (depth > 32) wrong();
    if (next('{')) {
      Json::Object o;
      if (next('}')) return o;
      do {
        if (!next('"')) wrong();
        std::string key = string();
        if (!next(':')) wrong();
        o.emplace_back(std::move(key), value(depth + 1));
      } while (next(','));
      if (!next('}')) wrong();
      return o;
    }
    if (next('[')) {
      Json::Array a;
      if (next(']')) return a;
      do a.push_back(value(depth + 1));
      while (next(','));
      if (!next(']')) wrong();
      return a;
    }
    if (next('"')) return string();
    if (word("true")) return true;
    if (word("false")) return false;
    if (word("null")) return {};
    return number();
  }

  Json number() {
    if (at_ == end_ || (*at_ != '-' && (*at_ < '0' || *at_ > '9'))) wrong();
    char *whole = nullptr, *real = nullptr;
    const long long n = std::strtoll(at_, &whole, 10);
    const double d = std::strtod(at_, &real);
    at_ = real;
    return whole == real ? Json(static_cast<int64_t>(n)) : Json(d);
  }

  unsigned code() {
    if (end_ - at_ < 4) wrong();
    unsigned c = 0;
    for (int i = 0; i < 4; ++i, ++at_) {
      const char h = *at_;
      if (h >= '0' && h <= '9')
        c = c * 16 + (h - '0');
      else if ((h | 32) >= 'a' && (h | 32) <= 'f')
        c = c * 16 + ((h | 32) - 'a' + 10);
      else
        wrong();
    }
    return c;
  }

  std::string string() {  // behind its first quote
    std::string s;
    for (;;) {
      if (at_ == end_) wrong();
      const char c = *at_++;
      if (c == '"') return s;
      if (c != '\\') {
        s += c;
        continue;
      }
      if (at_ == end_) wrong();
      const char e = *at_++;
      static const std::string kFrom = "\"\\/bfnrt", kTo = "\"\\/\b\f\n\r\t";
      if (const size_t i = kFrom.find(e); i != std::string::npos) {
        s += kTo[i];
      } else if (e == 'u') {
        unsigned u = code();
        if (u >= 0xD800 && u < 0xDC00) {  // half of a pair
          if (!word("\\u")) wrong();
          u = 0x10000 + ((u - 0xD800) << 10) + ((code() - 0xDC00) & 0x3FF);
        }
        const auto put = [&](unsigned v) { s += static_cast<char>(v); };
        if (u < 0x80) {
          put(u);
        } else if (u < 0x800) {
          put(0xC0 | u >> 6), put(0x80 | (u & 63));
        } else if (u < 0x10000) {
          put(0xE0 | u >> 12), put(0x80 | (u >> 6 & 63)), put(0x80 | (u & 63));
        } else {
          put(0xF0 | u >> 18), put(0x80 | (u >> 12 & 63)), put(0x80 | (u >> 6 & 63)), put(0x80 | (u & 63));
        }
      } else {
        wrong();
      }
    }
  }

  const char *at_, *end_;
};

}  // namespace

Json Json::read(const std::string& text) { return Reader(text).whole(); }

bool Json::has(const char* key) const {
  return std::any_of(object().begin(), object().end(), [&](const auto& field) { return field.first == key; });
}

const Json& Json::operator[](const char* key) const {
  for (const auto& [name, v] : object())
    if (name == key) return v;
  throw std::runtime_error(std::string("there is no ") + key);
}

std::string Json::text() const { return std::visit(Writer(), value_); }
