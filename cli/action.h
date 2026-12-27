// What the program can do is a table of actions (actions.cpp). Command line, panel and agents read the same table; the contract is docs/cli.md.
#pragma once
#include <functional>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

#include "json.h"

// Exit status of the program
enum Status { kDone = 0, kFailed = 1, kNotRun = 2 };

struct Error : std::runtime_error {
  Error(const char* code, const std::string& message, Status status = kFailed) : std::runtime_error(message), code(code), status(status) {}
  const char* code;  // stable between versions, see docs/cli.md
  Status status;
};

struct Parameter {
  enum Type { kString, kNumber, kInteger };
  std::string name;
  Type type;
  std::string description;
  Json standard;  // null: none
  bool required = false;
  std::vector<std::string> choices;  // the only values
  std::vector<std::string> examples;
  std::string values_from;  // the action that lists the values
  double minimum = 0;       // of a number
  double maximum = 1e9;
  bool advanced = false;  // for people who study the engine; the panel does not show it
};

// The values given for the parameters of an action, checked against its table entry
class Arguments {
 public:
  Arguments(const std::vector<Parameter>& parameters, const std::vector<std::string>& given);  // name=value; throws bad_argument
  bool has(const std::string& name) const { return values_.count(name) != 0; }
  bool given(const std::string& name) const { return given_.count(name) != 0; }
  const std::string& text(const std::string& name) const { return values_.at(name); }  // given or standard
  double number(const std::string& name) const;
  int integer(const std::string& name) const { return static_cast<int>(number(name)); }

 private:
  std::map<std::string, std::string> values_;
  std::set<std::string> given_;
};

struct Run {
  bool dry_run = false, replace = false;                                                        // --dry-run, --yes
  std::function<void(double done, double remaining_s)> progress;                                // done from 0 to 1; remaining_s negative: unknown
  std::function<void(const std::string&, const Json&)> tell = [](const auto&, const auto&) {};  // a field for the lines of the progress from now on
  std::function<void(const std::vector<std::string>&)> not_kept;  // told before the work begins, if there is anything. May be empty
  std::function<void(const std::string&)> finished;               // a picture: "first second time -> file". May be empty
};

struct Action {
  std::string id, description;
  bool writes;
  std::vector<Parameter> parameters;
  Json (*run)(const Arguments&, const Run&);  // returns the fields of the result
};

const std::vector<Action>& actions();
Json perform(const std::string& id, const std::vector<std::string>& values, const Run& run);  // an action; values: name=value

void tell_not_kept(const std::vector<std::string>& what);  // a line on stderr for people
bool cancelled();                                          // by Ctrl+C, SIGTERM or the end of standard input
