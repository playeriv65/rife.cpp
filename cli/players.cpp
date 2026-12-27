#include "players.h"

#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <mutex>
#include <regex>
#include <set>
#include <sstream>
#include <thread>

#include "../src/core/levels.h"
#include "benchmark.h"
#include "media.h"
#include "models.h"
#include "player_setup.h"
#include "process.h"
#include "rife.h"
#ifdef _WIN32
#include <windows.h>

#include <shlobj.h>
#include <tlhelp32.h>
#endif

namespace fs = std::filesystem;

namespace {

std::string text_of(const fs::path& file) {
  std::ifstream f(file, std::ios::binary);
  return {std::istreambuf_iterator<char>(f), {}};
}

// ------------------------------------------------------------------------------------------------------------ where players may be

#ifdef _WIN32

std::vector<fs::path> running_programs() {
  std::vector<fs::path> all;
  const HANDLE list = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (list == INVALID_HANDLE_VALUE) return all;
  PROCESSENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  for (BOOL more = Process32FirstW(list, &entry); more; more = Process32NextW(list, &entry)) {
    const HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, entry.th32ProcessID);
    if (!process) continue;
    std::wstring name(32768, 0);
    auto size = static_cast<DWORD>(name.size());
    if (QueryFullProcessImageNameW(process, 0, name.data(), &size)) all.emplace_back(name.substr(0, size));
    CloseHandle(process);
  }
  CloseHandle(list);
  return all;
}

std::wstring registry_text(HKEY key, const wchar_t* name) {
  DWORD bytes = 0;
  if (RegGetValueW(key, nullptr, name, RRF_RT_REG_SZ, nullptr, nullptr, &bytes) != ERROR_SUCCESS) return {};
  std::wstring text(bytes / sizeof(wchar_t), 0);
  if (RegGetValueW(key, nullptr, name, RRF_RT_REG_SZ, nullptr, text.data(), &bytes) != ERROR_SUCCESS) return {};
  text.resize(wcslen(text.c_str()));
  return text;
}

// Programs that were installed, by the entries for uninstalling them and for starting them by name
void registered(std::vector<fs::path>& folders) {
  const auto file = [&](std::wstring text) {  // "C:\a\b.exe",0
    if (!text.empty() && text[0] == L'"') text = text.substr(1, text.find(L'"', 1) - 1);
    if (const fs::path p(text); p.is_absolute()) folders.push_back(p.parent_path());
  };
  static const wchar_t* const kUninstall = L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall";
  static const wchar_t* const kPaths = L"Software\\Microsoft\\Windows\\CurrentVersion\\App Paths";
  for (const HKEY root : {HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE}) {
    for (const REGSAM view : {KEY_WOW64_64KEY, KEY_WOW64_32KEY}) {
      for (const wchar_t* const place : {kUninstall, kPaths}) {
        HKEY list = nullptr;
        if (RegOpenKeyExW(root, place, 0, KEY_READ | view, &list) != ERROR_SUCCESS) continue;
        wchar_t name[256];
        DWORD size = 256;
        for (DWORD i = 0; RegEnumKeyExW(list, i, name, &size, nullptr, nullptr, nullptr, nullptr) == ERROR_SUCCESS; ++i, size = 256) {
          HKEY entry = nullptr;
          if (RegOpenKeyExW(list, name, 0, KEY_READ | view, &entry) != ERROR_SUCCESS) continue;
          if (place == kPaths) {
            file(registry_text(entry, nullptr));
          } else {
            if (const std::wstring at = registry_text(entry, L"InstallLocation"); !at.empty()) folders.emplace_back(at);
            file(registry_text(entry, L"DisplayIcon"));
            file(registry_text(entry, L"UninstallString"));
          }
          RegCloseKey(entry);
        }
        RegCloseKey(list);
      }
    }
  }
}

fs::path known_folder(const KNOWNFOLDERID& id) {
  wchar_t* text = nullptr;
  const fs::path p = SHGetKnownFolderPath(id, KF_FLAG_DONT_VERIFY, nullptr, &text) == S_OK ? fs::path(text) : fs::path();
  CoTaskMemFree(text);
  return p;
}

std::vector<fs::path> usual_places() {
  std::vector<fs::path> all;
  for (const KNOWNFOLDERID& id : {FOLDERID_Desktop, FOLDERID_Downloads, FOLDERID_UserProgramFiles, FOLDERID_ProgramFilesX64, FOLDERID_ProgramFilesX86})
    all.push_back(known_folder(id));
  all.push_back(known_folder(FOLDERID_Profile) / "scoop" / "apps");
  const DWORD drives = GetLogicalDrives();
  for (int d = 0; d < 26; ++d) {
    const std::wstring root = {static_cast<wchar_t>(L'A' + d), L':', L'\\'};
    if (drives >> d & 1 && GetDriveTypeW(root.c_str()) == DRIVE_FIXED) all.emplace_back(root);
  }
  return all;
}

// Folders that hold no players, and folders of the system that are links to elsewhere
bool skipped(const fs::directory_entry& e) {
  const DWORD a = GetFileAttributesW(e.path().c_str());
  return a == INVALID_FILE_ATTRIBUTES || a & (FILE_ATTRIBUTE_HIDDEN | FILE_ATTRIBUTE_SYSTEM | FILE_ATTRIBUTE_REPARSE_POINT) ||
         _wcsicmp(e.path().filename().c_str(), L"Windows") == 0;
}

// The compiled kernels go where the player will look for them: RIFE Kit as a portable folder gives the programs that it starts folders of its own (models.cpp)
void folders_of_the_user() {
  std::error_code none;
  if (fs::is_directory(fs::u8path(own_folder()).parent_path() / "user", none)) _wputenv_s(L"LOCALAPPDATA", known_folder(FOLDERID_LocalAppData).c_str());
}

const wchar_t* const kPotPlayerKey = L"Software\\DAUM\\PotPlayerMini64\\Settings";

Settings registry_settings() {
  const auto wide = [](const std::string& s) { return fs::u8path(s).wstring(); };
  return {"HKEY_CURRENT_USER\\Software\\DAUM\\PotPlayerMini64\\Settings",
          [=](const std::string& name) -> Json {
            HKEY key = nullptr;
            if (RegOpenKeyExW(HKEY_CURRENT_USER, kPotPlayerKey, 0, KEY_READ, &key) != ERROR_SUCCESS) return {};
            const std::wstring n = wide(name);
            DWORD type = 0, number = 0, size = sizeof(number);
            Json value;
            if (RegQueryValueExW(key, n.c_str(), nullptr, &type, nullptr, nullptr) == ERROR_SUCCESS) {
              if (type == REG_SZ)
                value = fs::path(registry_text(key, n.c_str())).u8string();
              else if (type == REG_DWORD && RegQueryValueExW(key, n.c_str(), nullptr, nullptr, reinterpret_cast<BYTE*>(&number), &size) == ERROR_SUCCESS)
                value = static_cast<int64_t>(number);
            }
            RegCloseKey(key);
            return value;
          },
          [=](const std::string& name, const Json& value) {
            HKEY key = nullptr;
            const std::wstring n = wide(name);
            LSTATUS done = RegCreateKeyExW(HKEY_CURRENT_USER, kPotPlayerKey, 0, nullptr, 0, KEY_WRITE, nullptr, &key, nullptr);
            if (done == ERROR_SUCCESS) {
              if (value.is_null()) {
                done = RegDeleteValueW(key, n.c_str());
                if (done == ERROR_FILE_NOT_FOUND) done = ERROR_SUCCESS;
              } else if (value.is_text()) {
                const std::wstring text = wide(value.string());
                done = RegSetValueExW(key, n.c_str(), 0, REG_SZ, reinterpret_cast<const BYTE*>(text.c_str()),
                                      static_cast<DWORD>((text.size() + 1) * sizeof(wchar_t)));
              } else {
                const auto number = static_cast<DWORD>(value.integer());
                done = RegSetValueExW(key, n.c_str(), 0, REG_DWORD, reinterpret_cast<const BYTE*>(&number), sizeof(number));
              }
              RegCloseKey(key);
            }
            if (done != ERROR_SUCCESS) throw Error("output_unwritable", "Windows refuses to write the setting " + name + " of PotPlayer");
          }};
}

#else

Settings registry_settings() {
  return {"", [](const std::string&) { return Json(); },
          [](const std::string& name, const Json&) { throw Error("output_unwritable", name + ": there is no registry"); }};
}

std::vector<fs::path> running_programs() {
  std::vector<fs::path> all;
  std::error_code none;
  for (const fs::directory_entry& e : fs::directory_iterator("/proc", none))
    if (const fs::path p = fs::read_symlink(e.path() / "exe", none); !p.empty()) all.push_back(p);
  return all;
}
void registered(std::vector<fs::path>&) {}
std::vector<fs::path> usual_places() { return {}; }
bool skipped(const fs::directory_entry& e) { return e.is_symlink(); }
void folders_of_the_user() {}

#endif

// `folder`, what is in it, and what is in that: players that need no installation are often in a folder of the name of their archive
void collect(const fs::path& folder, int depth, std::vector<fs::path>& all) {
  all.push_back(folder);
  if (!depth) return;
  std::error_code none;
  for (const fs::directory_entry& e : fs::directory_iterator(folder, fs::directory_options::skip_permission_denied, none))
    if (e.is_directory(none) && !skipped(e)) collect(e.path(), depth - 1, all);
}

std::vector<fs::path> candidates() {
  std::vector<fs::path> all;
  const char* const given = std::getenv("RIFE_PLAYER_PLACES");  // a folder to look into, instead of the computer
  for (const fs::path& place : given ? std::vector<fs::path>{fs::u8path(given)} : usual_places())
    if (!place.empty()) collect(place, 2, all);
  if (given) return all;
  registered(all);
  for (const fs::path& p : running_programs()) all.push_back(p.parent_path());
  return all;
}

// A program of the player that runs: Windows keeps its files, and players write their settings when they end; every PotPlayer has the same ones
fs::path runs_in(const fs::path& folder, const FoundPlayer& player) {
  std::error_code none;
  const fs::path here = fs::canonical(folder, none);
  for (const fs::path& p : running_programs())
    if (fs::equivalent(p.parent_path(), here, none) || (player.kind == "potplayer" && p.filename() == player.program.filename())) return p;
  return {};
}

// Of PotPlayer. RIFE_PLAYER_SETTINGS: a file that is used instead of the registry
Settings settings() {
  const char* const given = std::getenv("RIFE_PLAYER_SETTINGS");
  if (!given) return registry_settings();
  const fs::path file = fs::u8path(given);
  const auto all = [file] {
    std::error_code none;
    return fs::is_regular_file(file, none) ? Json::read(text_of(file)) : Json(Json::Object());
  };
  return {file.u8string(),
          [all](const std::string& name) {
            const Json now = all();
            return now.has(name.c_str()) ? now[name.c_str()] : Json();
          },
          [all, file](const std::string& name, const Json& value) {
            Json::Object now = all().object();
            now.erase(std::remove_if(now.begin(), now.end(), [&](const auto& s) { return s.first == name; }), now.end());
            if (!value.is_null()) now.emplace_back(name, value);
            std::ofstream(file, std::ios::binary) << Json(now).text();
          }};
}

// ------------------------------------------------------------------------------------------------------------ what we bring

Parts parts_for(const std::string& model) {
  const char* const given = std::getenv("RIFE_PLAYER_PARTS");
  const fs::path from = given ? fs::u8path(given) : fs::u8path(own_folder()) / "players";
  return {from / "rifecpp.dll", from / "MEMC_RIFE_VK.vpy", from / "rife.lua", fs::u8path(file_of_model(model)), from / "potplayer", rife_version()};
}

FoundPlayer player_at(const std::string& folder) {
  FoundPlayer p = look_at(fs::u8path(folder), settings());
  if (p.kind.empty()) throw Error("player_missing", "there is no player that this program knows in " + folder, kNotRun);
  return p;
}

Json item(const fs::path& folder, const FoundPlayer& p) {
  Json j = Json().add("id", folder.u8string()).add("name", p.name).add("kind", p.kind);
  const bool ours = p.state == "set_up" || p.state == "unfinished";
  j.add("state", p.state == "set_up" && renewable(folder, settings(), parts_for(recorded_model(folder))) ? "update" : p.state);
  if (!p.reason.empty()) j.add("reason", p.reason);
  j.add("running", !runs_in(folder, p).empty()).add("others", Json::Array(p.others.begin(), p.others.end()));
  if (ours) j.add("version", p.version).add("setup", options_of(folder));
  return j;
}

Json result_of(const Plan& plan) {
  Json::Array changes;
  for (const Change& c : plan.changes) {
    Json j = Json().add("file", fs::path(c.file).make_preferred().u8string()).add("change", c.what);
    if (!c.added.empty()) j.add("added", Json::Array(c.added.begin(), c.added.end()));
    if (!c.removed.empty()) j.add("removed", Json::Array(c.removed.begin(), c.removed.end()));
    if (c.changed_since) j.add("changed_since", true);
    changes.push_back(j);
  }
  return Json().add("changes", changes);
}

void must_be_closed(const fs::path& folder, const FoundPlayer& player) {
  if (const fs::path p = runs_in(folder, player); !p.empty()) throw Error("player_running", p.filename().u8string() + " runs; close it first");
}

// What each preset is on this computer, for films shown with 60 frames per second: "1080:720/3,2160:480/3"
std::vector<std::pair<std::string, std::string>> measured(const Arguments& a) {
  std::vector<std::pair<std::string, std::string>> all;
  if (!a.has("known")) return all;
  try {
    const Json found = presets_of(file_of_model(a.text("model")), a.text("known"));
    for (const char* const preset : kPresets) {
      std::string levels;
      for (const Json& size : found["sizes"].array())
        for (const Json& one : size["presets"].array())
          if (one["fps"].integer() == 60) levels += (levels.empty() ? "" : ",") + std::to_string(size["lines"].integer()) + ':' + one[preset].string();
      if (!levels.empty()) all.emplace_back(preset, levels);
    }
  } catch (const Error&) {
    throw;
  } catch (const std::exception& e) {
    throw Error("bad_argument", std::string("known is not the sizes of a result: ") + e.what(), kNotRun);
  }
  return all;
}

// ------------------------------------------------------------------------------------------------------------ does it work

constexpr int kWidth = 640, kHeight = 360, kFrames = 12;

// A pattern that moves a few pixels per frame
void write_clip(const fs::path& file) {
  std::ofstream f(file, std::ios::binary);
  f << "YUV4MPEG2 W" << kWidth << " H" << kHeight << " F24:1 Ip A1:1 C420jpeg\n";
  std::string luma(static_cast<size_t>(kWidth) * kHeight, 0);
  const std::string chroma(luma.size() / 2, static_cast<char>(128));
  for (int n = 0; n < kFrames; ++n) {
    for (int y = 0; y < kHeight; ++y)
      for (int x = 0; x < kWidth; ++x) {
        const int u = x + 4 * n, v = y + 2 * n;
        luma[static_cast<size_t>(y) * kWidth + x] = static_cast<char>(48 + (u / 32 + v / 32) % 2 * 96 + (u * 3 + v * 5) % 64);
      }
    f << "FRAME\n" << luma << chroma;
  }
  f.close();
  if (!f) throw Error("disk_full", "writing " + file.u8string() + " failed");
}

// A folder that goes with it
struct Scratch {
  fs::path path;
  Scratch() : path(fs::temp_directory_path() / ("rife-kit-" + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()))) {
    std::error_code wrong;
    if (!fs::create_directories(path, wrong)) throw Error("output_unwritable", "cannot make the folder " + path.u8string());
  }
  ~Scratch() {
    std::error_code none;
    for (int i = 0; i < 5; ++i) {  // a program that was stopped lets its files go a moment later
      if (fs::remove_all(path, none); !none) return;
      std::this_thread::sleep_for(std::chrono::milliseconds(200));
    }
  }
  Scratch(const Scratch&) = delete;
  Scratch& operator=(const Scratch&) = delete;
};

// JSON has the same escapes as a text in Python, and the file is UTF-8
std::string python_text(const std::string& s) { return Json(s).text(); }

// PotPlayer cannot play without its window, so its script runs in the Python that PotPlayer would load, on the same pictures. What goes wrong is written as mpv
// writes it
void write_check(const fs::path& folder, const std::string& options, const std::string& script, const fs::path& log) {
  std::ofstream(folder / "script.vpy", std::ios::binary) << script;
  std::ofstream f(folder / "check.py", std::ios::binary);
  f << "width, height, count = " << kWidth << ", " << kHeight << ", " << kFrames << "\nuser_data = " << python_text(options)
    << "\nlog = " << python_text(log.u8string()) << R"(
import os
try:
    import vapoursynth as vs
    core = vs.core
    square = core.std.BlankClip(width=32, height=32, format=vs.YUV420P8, length=count, fpsnum=24, fpsden=1, color=[60, 128, 128])
    rows = [core.std.StackHorizontal([square, square.std.Levels(max_out=120, min_out=120, planes=0)][::order] * 12) for order in (1, -1)]
    wall = core.std.StackVertical(rows * 8)
    video_in = core.std.Splice([wall.std.CropAbs(width, height, 4 * n, 2 * n)[n] for n in range(count)])
    container_fps, display_fps = 24.0, 60.0
    with open(os.path.join(os.path.dirname(__file__), "script.vpy"), encoding="utf-8", newline="") as text:
        exec(compile(text.read(), "script", "exec"))
    for frame in vs.get_output(0).clip.frames(close=True):
        pass
    vs.clear_outputs()
except Exception as error:
    with open(log, "w", encoding="utf-8") as text:
        text.write("[0][e][python] Python exception: " + " ".join(str(error).split()))
    raise SystemExit(1)
)";
  f.close();
  if (!f) throw Error("disk_full", "writing " + folder.u8string() + " failed");
}

// mpv reads as many bytes as this says, whatever they are
std::string quoted(const std::string& s) { return '%' + std::to_string(s.size()) + '%' + s; }

// What went wrong, of mpv's log: the reason that Python gives, else the first line with an error
std::string error_in(const std::string& log) {
  static const char* const kPython = "Python exception: ";
  std::istringstream in(log);
  std::string first;
  for (std::string line; std::getline(in, line);) {
    if (line.find("][e][") == std::string::npos && line.find("][f][") == std::string::npos) continue;
    if (line.back() == '\r') line.pop_back();
    if (const size_t at = line.find(kPython); at != std::string::npos) return line.substr(at + std::char_traits<char>::length(kPython));
    if (first.empty()) first = line.substr(line.find("] ", line.find("][")) + 2);
  }
  return first;
}

}  // namespace

Json list_players(const Arguments& a, const Run&) {
  std::vector<fs::path> folders = a.has("folder") ? std::vector<fs::path>() : candidates();
  if (a.has("folder")) collect(fs::u8path(a.text("folder")), 2, folders);
  Json::Array items, impossible;
  std::set<std::string> seen;
  for (const fs::path& f : folders) {
    std::error_code none;
    const fs::path folder = fs::canonical(f, none);
    if (none || !seen.insert(folder.u8string()).second) continue;
    const FoundPlayer p = look_at(folder, settings());
    // Our own player has its settings elsewhere, and new frames already
    if (p.kind.empty() || fs::exists(folder / "rife.dll", none)) continue;
    (p.state == "impossible" ? impossible : items).push_back(item(folder, p));
  }
  items.insert(items.end(), impossible.begin(), impossible.end());
  return Json().add("items", items);
}

Json set_up_player(const Arguments& a, const Run& run) {
  const fs::path folder = fs::u8path(a.text("player"));
  const FoundPlayer p = player_at(a.text("player"));
  if (p.state == "impossible" || p.state == "needs") throw Error("player_unsuitable", p.name + ": " + p.reason, kNotRun);
  const SetupOptions options{a.text("model"), a.text("level"), a.text("start") == "always", measured(a)};
  const Parts parts = parts_for(options.model);
  std::error_code none;
  for (const fs::path& file : {parts.plugin, parts.script, parts.keys})
    if (!fs::is_regular_file(file, none)) throw Error("parts_missing", "there is no " + file.u8string(), kNotRun);
  if (p.kind == "potplayer" && !fs::is_regular_file(parts.runtime / "VSScript.dll", none))
    throw Error("parts_missing", "there is no VapourSynth in " + parts.runtime.u8string(), kNotRun);
  if (!fs::is_regular_file(parts.model, none)) throw Error("model_missing", "there is no model " + options.model, kNotRun);
  if (!run.dry_run) must_be_closed(folder, p);
  const Plan plan = set_up(folder, settings(), parts, options, run.dry_run);
  return result_of(plan).add("key", plan.key).add("status_key", plan.status_key).add("others", Json::Array(p.others.begin(), p.others.end()));
}

Json restore_player(const Arguments& a, const Run& run) {
  const fs::path folder = fs::u8path(a.text("player"));
  const Settings s = settings();
  if (!run.dry_run) must_be_closed(folder, look_at(folder, s));
  return result_of(take_back(folder, s, run.dry_run));
}

Json check_player(const Arguments& a, const Run& run) {
  const fs::path folder = fs::u8path(a.text("player"));
  const FoundPlayer p = player_at(a.text("player"));
  if (p.state != "set_up") throw Error("not_set_up", p.name + " is not set up", kNotRun);
  if (run.dry_run) return Json::Object();
  folders_of_the_user();
  const Scratch scratch;
  const fs::path clip = scratch.path / "clip.y4m", times = scratch.path / "times.txt", log = scratch.path / "log.txt";
  write_clip(clip);
  // One new frame between every two; Load 0: each of them is waited for, as long as the driver compiles
  const std::string options =
      Json().add("Fps_Out", "2x").add("Load", 0).add("Level", "smooth").add("Model", recorded_model(folder)).add("Log", times.u8string()).text();
  const bool potplayer = p.kind == "potplayer";
  if (potplayer) write_check(scratch.path, options, settings().get("VapoursynthScript").string(), log);
  const std::string script = (folder / "portable_config/vs/MEMC_RIFE_VK.vpy").u8string();
  const std::vector<std::string> command =
      potplayer ? std::vector<std::string>{(folder / "python.exe").u8string(), "-B", (scratch.path / "check.py").u8string()}
                : std::vector<std::string>{p.program.u8string(),
                                           "--no-config",
                                           "--load-scripts=no",
                                           "--no-audio",
                                           "--no-sub",
                                           "--vo=null",
                                           "--untimed",
                                           "--idle=no",
                                           "--keep-open=no",
                                           "--force-window=no",
                                           "--ytdl=no",
                                           "--osc=no",
                                           "--input-terminal=no",
                                           "--log-file=" + log.u8string(),
                                           "--vf=vapoursynth=file=" + quoted(script) + ":concurrent-frames=2:user-data=" + quoted(options),
                                           clip.u8string()};
  bool ended = false, late = false;
  std::mutex mutex;
  std::condition_variable changed;
  try {
    Process mpv(command, Process::kClosed, Process::kClosed, Process::kClosed);
    std::thread watch([&, most = a.number("seconds")] {
      std::unique_lock<std::mutex> lock(mutex);
      late = !changed.wait_for(lock, std::chrono::duration<double>(most), [&] { return ended; });
      if (late) Process::stop_all();
    });
    mpv.wait();
    {
      const std::lock_guard<std::mutex> lock(mutex);
      ended = true;
    }
    changed.notify_one();
    watch.join();
  } catch (const std::exception& e) {
    throw Error("player_failed", e.what());
  }
  if (cancelled()) throw Error("cancelled", "cancelled");
  // The plugin's own line: "640x360: 11 new frames, GPU ms per frame: mean 3.21, ..."
  const std::string seen = text_of(times), said = error_in(text_of(log));
  std::smatch m;
  if (std::regex_search(seen, m, std::regex(": (\\d+) new frames, GPU ms per frame: mean ([\\d.]+)")) && std::stoi(m[1]) >= kFrames / 2)
    return Json().add("new_frames", std::stoi(m[1])).add("mean_ms", std::atof(m[2].str().c_str()));
  if (late) throw Error("no_new_frames", p.name + " made no new frames within " + a.text("seconds") + " seconds");
  if (said.find("no Vulkan") != std::string::npos) throw Error("no_device", said, kNotRun);
  if (said.find("name rifecpp") != std::string::npos) throw Error("plugin_not_loaded", said);
  throw Error("no_new_frames", said.empty() ? p.name + " played the clip without new frames" : said);
}
