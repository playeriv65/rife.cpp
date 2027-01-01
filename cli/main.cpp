// The program `rife`: arguments in, one JSON object out. docs/cli.md
#include <algorithm>
#include <atomic>
#include <chrono>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <map>
#include <thread>

#include "action.h"
#include "letters.h"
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
    if (p.advanced) v.add("advanced", true);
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
      "\n\nInterpolates videos and changes their speed; interpolates pictures. Call `rife <action> name=value ...`.\n\n"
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
  static void not_kept(const std::vector<std::string>& what) {
    std::fprintf(stderr, "%s\n", Json().add("progress", 0).add("not_kept", Json::Array(what.begin(), what.end())).text().c_str());
    std::fflush(stderr);
  }
  void operator()(double done, double remaining) {
    done_ = done, remaining_ = remaining;
    const auto now = std::chrono::steady_clock::now();
    if (now < next_ && done < 1) return;
    next_ = now + std::chrono::milliseconds(100);
    Json line = Json().add("progress", done);
    if (remaining >= 0) line.add("remaining_s", Json::hundredths(remaining));
    for (const auto& [name, value] : fields_) line.add(name, value);
    std::fprintf(stderr, "%s\n", line.text().c_str());
    std::fflush(stderr);
  }
  void tell(const std::string& name, const Json& value) {
    fields_[name] = value;
    (*this)(done_, remaining_);
  }

 private:
  double done_ = 0, remaining_ = -1;
  std::map<std::string, Json> fields_;
  std::chrono::steady_clock::time_point next_;
};

int finish(const Json& result, Status status, FILE* to) {
  std::fprintf(to, "%s\n", result.text().c_str());
  std::fflush(to);
  return status;
}

int run_action(const std::vector<std::string>& given) {
  Progress lines;
  Run run;
  std::vector<std::string> values;
  bool watch = false, pictures_on_stdout = false;
  try {
    for (size_t i = 1; i < given.size(); ++i) {
      const std::string& o = given[i];
      if (o == "--progress")
        run.progress = [&](double done, double remaining) { lines(done, remaining); },
        run.tell = [&](const std::string& name, const Json& value) { lines.tell(name, value); }, run.not_kept = Progress::not_kept;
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
    if (!run.progress) run.progress = [](double, double) {}, run.not_kept = tell_not_kept;
    if (given[0] == "actions") return finish(list(), kDone, stdout);
    if (given[0] == "guide") {
      std::fputs(guide().c_str(), stdout);
      std::fflush(stdout);
      return kDone;
    }
    pictures_on_stdout = std::find(values.begin(), values.end(), "output=-") != values.end();
    if (watch) {
      std::thread([] {
        while (std::fgetc(stdin) != EOF) {
        }
        cancel();
      }).detach();
    }
    Json result = Json().add("ok", true);
    const Json fields = perform(given[0], values, run);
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

void tell_not_kept(const std::vector<std::string>& what) {
  std::string line = "not kept: ";
  for (const std::string& w : what) line += (&w == what.data() ? "" : ", ") + w;
  std::fprintf(stderr, "%s\n", line.c_str());
  std::fflush(stderr);
}

int main(int argc, char** argv) {
  std::signal(SIGINT, on_signal);
  std::signal(SIGTERM, on_signal);
  std::vector<std::string> given;
#ifdef _WIN32
  (void)argc, (void)argv;
  SetDllDirectoryW(L"");  // no DLL from the folder that it was started in, which is often that of a film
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
  std::_Exit(given.empty() || given[0][0] == '-' ? run_letters(given) : run_action(given));
}
