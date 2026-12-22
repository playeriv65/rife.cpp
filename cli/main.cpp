// The program `rife`: arguments in, one JSON object out. docs/cli.md
#include <atomic>
#include <chrono>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <thread>

#include "action.h"
#include "process.h"
#include "rife.h"
#ifdef _WIN32
#include <windows.h>

#include <fcntl.h>
#include <io.h>
#include <shellapi.h>
#else
#include <unistd.h>
#endif

namespace {

std::atomic<bool> stopped{false};

void cancel() {
  stopped = true;
  Process::stop_all();
}

void on_signal(int) { cancel(); }

Json schema(const Action& a) {
  Json properties = Json::Object();
  Json::Array names;
  for (const Parameter& p : a.parameters) {
    static const char* const kTypes[] = {"string", "number", "integer"};
    Json v;
    v.add("type", kTypes[p.type]).add("description", p.description);
    if (!p.standard.is_null()) v.add("default", p.standard);
    if (!p.choices.empty()) v.add("enum", Json::Array(p.choices.begin(), p.choices.end()));
    if (!p.examples.empty()) {
      Json::Array examples;
      for (const std::string& e : p.examples) examples.push_back(p.type == Parameter::kString ? Json(e) : Json(std::atof(e.c_str())));
      v.add("examples", examples);
    }
    if (!p.values_from.empty()) v.add("values_from", p.values_from);
    if (p.type != Parameter::kString) v.add("minimum", p.minimum).add("maximum", p.maximum);
    properties.add(p.name, v);
    if (p.required) names.emplace_back(p.name);
  }
  return Json().add("type", "object").add("required", names).add("properties", properties);
}

Json list() {
  Json::Array all;
  for (const Action& a : actions()) {
    all.push_back(Json().add("id", a.id).add("description", a.description).add("risk", a.writes ? "write" : "read").add("parameters", schema(a)));
  }
  return Json().add("ok", true).add("version", rife_version()).add("actions", all);
}

std::string guide() {
  std::string s =
      "# rife " + std::string(rife_version()) +
      "\n\nInterpolates, slows down, compresses and cuts videos. Call `rife <action> name=value ...`.\n\n"
      "- The result is one JSON object on stdout: `{\"ok\": true, ...}` or `{\"ok\": false, \"error\": {\"code\": ..., \"message\": ...}}`. Codes are stable.\n"
      "- Exit status: 0 done, 1 the action failed, 2 not run (wrong arguments; a program, model or device is missing).\n"
      "- `--dry-run` returns the plan and writes nothing. An existing file is replaced only with `--yes`. No question is ever asked.\n"
      "- `--progress` writes `{\"progress\": 0.42, \"remaining_s\": 12.5}` lines to stderr. `--watch-stdin` cancels when standard input ends.\n"
      "- Values of a parameter that names a list action are the `id`s of its items.\n";
  for (const Action& a : actions()) {
    s += "\n## " + a.id + (a.writes ? " (writes a file)" : "") + "\n\n" + a.description + "\n";
    if (!a.parameters.empty()) s += '\n';
    for (const Parameter& p : a.parameters) {
      s += "- `" + p.name + "`: " + p.description;
      if (!p.choices.empty()) {
        s += ". One of";
        for (const std::string& c : p.choices) s += " `" + c + "`";
      }
      if (!p.examples.empty()) {
        s += ". Examples:";
        for (const std::string& e : p.examples) s += " `" + e + "`";
      }
      if (!p.values_from.empty()) s += ". Values from `" + p.values_from + "`";
      s += p.required ? ". Required\n" : p.standard.is_null() ? "\n" : ". Default " + p.standard.text() + "\n";
    }
  }
  return s;
}

// Lines with the progress, at most ten per second
class Progress {
 public:
  void operator()(double done, double remaining) {
    const auto now = std::chrono::steady_clock::now();
    if (now < next_ && done < 1) return;
    next_ = now + std::chrono::milliseconds(100);
    Json line = Json().add("progress", done);
    if (remaining >= 0) line.add("remaining_s", remaining);
    std::fprintf(stderr, "%s\n", line.text().c_str());
    std::fflush(stderr);
  }

 private:
  std::chrono::steady_clock::time_point next_;
};

int finish(const Json& result, Status status, FILE* to) {
  std::fprintf(to, "%s\n", result.text().c_str());
  std::fflush(to);
  return status;
}

int perform(const std::vector<std::string>& given) {
  Run run;
  std::vector<std::string> values;
  bool watch = false, pictures_on_stdout = false;
  try {
    if (given.empty()) throw Error("bad_argument", "no action; `rife guide` explains the program", kNotRun);
    for (size_t i = 1; i < given.size(); ++i) {
      const std::string& o = given[i];
      if (o == "--progress")
        run.progress = Progress();
      else if (o == "--dry-run")
        run.dry_run = true;
      else if (o == "--yes")
        run.replace = true;
      else if (o == "--watch-stdin")
        watch = true;
      else if (o.rfind("--", 0) == 0)
        throw Error("bad_argument", "unknown option " + o, kNotRun);
      else
        values.push_back(o);
    }
    if (!run.progress) run.progress = [](double, double) {};
    if (given[0] == "actions") return finish(list(), kDone, stdout);
    if (given[0] == "guide") {
      std::fputs(guide().c_str(), stdout);
      std::fflush(stdout);
      return kDone;
    }
    const Action* action = nullptr;
    for (const Action& a : actions())
      if (a.id == given[0]) action = &a;
    if (!action) throw Error("bad_argument", "there is no action " + given[0] + "; `rife actions` lists them", kNotRun);
    const Arguments arguments(action->parameters, values);
    pictures_on_stdout = arguments.has("output") && arguments.text("output") == "-";
    if (watch) {
      std::thread([] {
        while (std::fgetc(stdin) != EOF) {
        }
        cancel();
      }).detach();
    }
    Json result = Json().add("ok", true);
    const Json fields = action->run(arguments, run);
    if (cancelled()) throw Error("cancelled", "cancelled");
    for (const auto& [key, value] : fields.object()) result.add(key, value);
    return finish(result, kDone, pictures_on_stdout ? stderr : stdout);
  } catch (const std::exception& e) {
    const Error* known = dynamic_cast<const Error*>(&e);
    const char* code = cancelled() ? "cancelled" : known ? known->code : "internal";
    const Json error = Json().add("code", code).add("message", cancelled() ? "cancelled" : e.what());
    return finish(Json().add("ok", false).add("error", error), known ? known->status : kFailed, pictures_on_stdout ? stderr : stdout);
  }
}

}  // namespace

bool cancelled() { return stopped; }

int main(int argc, char** argv) {
  std::signal(SIGINT, on_signal);
  std::signal(SIGTERM, on_signal);
  std::vector<std::string> given;
#ifdef _WIN32
  (void)argc, (void)argv;
  _setmode(_fileno(stdout), _O_BINARY);
  int n = 0;
  wchar_t** wide = CommandLineToArgvW(GetCommandLineW(), &n);
  for (int i = 1; i < n; ++i) {
    std::string s(WideCharToMultiByte(CP_UTF8, 0, wide[i], -1, nullptr, 0, nullptr, nullptr) - 1, 0);
    WideCharToMultiByte(CP_UTF8, 0, wide[i], -1, s.data(), static_cast<int>(s.size()) + 1, nullptr, nullptr);
    given.push_back(s);
  }
#else
  std::signal(SIGPIPE, SIG_IGN);  // a reader that closes is noticed when writing
  given.assign(argv + 1, argv + argc);
#endif
  // The thread that watches standard input may still wait, and holds the lock of `stdin`: nothing may flush or close all streams
  std::_Exit(perform(given));
}
