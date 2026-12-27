#include <algorithm>
#include <cstdlib>

#include "action.h"

namespace {

[[noreturn]] void refuse(const std::string& message) { throw Error("bad_argument", message, kNotRun); }

std::string joined(const std::vector<std::string>& v) {
  std::string s;
  for (const std::string& x : v) s += (s.empty() ? "" : ", ") + x;
  return s;
}

void check(const Parameter& p, const std::string& value) {
  if (p.type != Parameter::kString) {
    char* end = nullptr;
    const double v = std::strtod(value.c_str(), &end);
    if (value.empty() || *end) refuse(p.name + "=" + value + " is not a number");
    if (p.type == Parameter::kInteger && v != static_cast<int64_t>(v)) refuse(p.name + "=" + value + " is not a whole number");
    if (!(v >= p.minimum && v <= p.maximum)) refuse(p.name + "=" + value + " is outside " + Json(p.minimum).text() + " to " + Json(p.maximum).text());
  }
  if (!p.choices.empty() && std::find(p.choices.begin(), p.choices.end(), value) == p.choices.end())
    refuse(p.name + "=" + value + " is none of " + joined(p.choices));
}

}  // namespace

Arguments::Arguments(const std::vector<Parameter>& parameters, const std::vector<std::string>& given) {
  for (const std::string& argument : given) {
    const size_t equals = argument.find('=');
    if (equals == std::string::npos) refuse(argument + " is not of the form name=value");
    const std::string name = argument.substr(0, equals), value = argument.substr(equals + 1);
    const auto p = std::find_if(parameters.begin(), parameters.end(), [&](const Parameter& x) { return x.name == name; });
    if (p == parameters.end()) {
      std::vector<std::string> names;
      names.reserve(parameters.size());
      for (const Parameter& x : parameters) names.push_back(x.name);
      refuse("there is no parameter " + name + (names.empty() ? "" : "; there are " + joined(names)));
    }
    check(*p, value);
    if (!values_.emplace(name, value).second) refuse(name + " is given twice");
    given_.insert(name);
  }
  for (const Parameter& p : parameters) {
    if (values_.count(p.name)) continue;
    if (p.required) refuse(p.name + " is missing: " + p.description);
    if (p.standard.is_null()) continue;
    values_[p.name] = p.type == Parameter::kString ? p.standard.string() : p.standard.text();
  }
}

double Arguments::number(const std::string& name) const { return std::atof(values_.at(name).c_str()); }
