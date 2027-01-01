// A JSON value.
#pragma once
#include <cstdint>
#include <string>
#include <utility>
#include <variant>
#include <vector>

class Json {
 public:
  using Array = std::vector<Json>;
  using Object = std::vector<std::pair<std::string, Json>>;  // keeps its order

  Json() = default;  // null
  Json(bool v) : value_(v) {}
  Json(int v) : value_(static_cast<int64_t>(v)) {}
  Json(int64_t v) : value_(v) {}
  Json(double v) : value_(v) {}
  Json(const char* v) : value_(std::string(v)) {}
  Json(std::string v) : value_(std::move(v)) {}
  Json(Array v) : value_(std::move(v)) {}
  Json(Object v) : value_(std::move(v)) {}

  static Json hundredths(double v) {
    Json value(v);
    value.hundredths_ = true;
    return value;
  }

  Json& add(std::string key, Json v) {  // to an object
    if (is_null()) value_ = Object();
    std::get<Object>(value_).emplace_back(std::move(key), std::move(v));
    return *this;
  }
  bool is_null() const { return std::holds_alternative<std::monostate>(value_); }
  bool is_text() const { return std::holds_alternative<std::string>(value_); }
  const Object& object() const { return std::get<Object>(value_); }
  const Array& array() const { return std::get<Array>(value_); }
  const std::string& string() const { return std::get<std::string>(value_); }

  std::string text() const;  // one line

  static Json read(const std::string& text);      // throws, as all of these do when the value is something else
  const Json& operator[](const char* key) const;  // of an object
  bool has(const char* key) const;
  double number() const { return std::holds_alternative<int64_t>(value_) ? static_cast<double>(integer()) : std::get<double>(value_); }
  int64_t integer() const { return std::get<int64_t>(value_); }

 private:
  bool hundredths_ = false;
  std::variant<std::monostate, bool, int64_t, double, std::string, Array, Object> value_;
};
