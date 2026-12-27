#include "player_setup.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cstdio>
#include <fstream>
#include <functional>
#include <iterator>
#include <map>
#include <optional>
#include <set>
#include <sstream>
#include <thread>

#include "../src/core/sha256.h"
#include "action.h"

namespace fs = std::filesystem;

namespace {

constexpr int kFormat = 1;  // of setup.json
const char* const kConfig = "portable_config";
const char* const kPotPlayer = "PotPlayerMini64.exe";
const char* const kStatus = "portable_config/rife-status.json";  // rife.lua has it while a video plays
const char* const kPlugin = "vs-plugins/rifecpp.dll";
const char* const kKeys = "portable_config/scripts/rife.lua";
std::string model_path(const std::string& id) { return "vs-plugins/models/rife-" + id + ".gguf"; }  // the plugin looks beside itself
const char* const kBegin = "# >>> RIFE Kit";
const char* const kEnd = "# <<< RIFE Kit";

std::string lower(std::string s) {
  for (char& c : s)
    if (c >= 'A' && c <= 'Z') c = static_cast<char>(c + 32);
  return s;
}

std::string trimmed(const std::string& s) {
  const size_t from = s.find_first_not_of(" \t\r\n"), to = s.find_last_not_of(" \t\r\n");
  return from == std::string::npos ? "" : s.substr(from, to - from + 1);
}

bool is_file(const fs::path& p) {
  std::error_code none;
  return fs::is_regular_file(p, none);
}

bool is_folder(const fs::path& p) {
  std::error_code none;
  return fs::is_directory(p, none);
}

bool is_mpv(const fs::path& folder) { return is_file(folder / "mpv.exe"); }

// What belongs to nobody else; in the folder of the player, as all paths here
std::string own(const fs::path& folder) { return is_mpv(folder) ? "portable_config/rife-kit" : "rife-kit"; }
std::string record_path(const fs::path& folder) { return own(folder) + "/setup.json"; }
std::string script_path(const fs::path& folder) { return is_mpv(folder) ? "portable_config/vs/MEMC_RIFE_VK.vpy" : "rife-kit/MEMC_RIFE_VK.vpy"; }

[[noreturn]] void unwritable(const fs::path& p, const std::string& why = "") {
  throw Error("output_unwritable", "cannot write " + p.u8string() + (why.empty() ? "" : ": " + why));
}

std::string read(const fs::path& p) {
  std::ifstream f(p, std::ios::binary);
  std::string text{std::istreambuf_iterator<char>(f), {}};
  if (!f) throw Error("input_unreadable", "cannot read " + p.u8string());
  return text;
}

std::string sum_of(const std::string& text) {
  Sha256 sum;
  sum.add(text.data(), text.size());
  return sum.text();
}

std::string sum_of(const fs::path& p) { return is_file(p) ? sum_of(read(p)) : ""; }

// On Windows a scanner may hold a new file for a moment
void retried(const fs::path& p, const std::function<void(std::error_code&)>& work) {
  std::error_code wrong;
  for (int i = 0; i < 5; ++i) {
    if (i) std::this_thread::sleep_for(std::chrono::milliseconds(200));
    work(wrong);
    if (!wrong) return;
  }
  unwritable(p, wrong.message());
}

// Whole or not at all
void write(const fs::path& p, const std::string& text) {
  std::error_code wrong;
  fs::create_directories(p.parent_path(), wrong);
  if (wrong) unwritable(p.parent_path(), wrong.message());
  fs::path part = p;
  part += ".rife-kit.part";
  {
    std::ofstream f(part, std::ios::binary);
    if (!f) unwritable(p);
    f.write(text.data(), static_cast<std::streamsize>(text.size()));
    f.close();
    if (!f) {
      fs::remove(part, wrong);
      throw Error("disk_full", "writing " + p.u8string() + " failed");
    }
  }
  try {
    retried(p, [&](std::error_code& e) { fs::rename(part, p, e); });
  } catch (const Error&) {
    fs::remove(part, wrong);
    throw;
  }
}

void delete_file(const fs::path& p) {
  retried(p, [&](std::error_code& e) { fs::remove(p, e); });
}

std::vector<std::string> lines_of(const std::string& text) {
  std::vector<std::string> all;
  std::istringstream in(text);
  for (std::string line; std::getline(in, line);) {
    if (!line.empty() && line.back() == '\r') line.pop_back();
    all.push_back(line);
  }
  return all;
}

// ------------------------------------------------------------------------------------------------------------ settings of mpv

struct Setting {
  std::string name, value;
};

// "a = b" of mpv.conf and what it includes, in their order, without the profiles, which count only when somebody chooses them
void read_settings(const fs::path& folder, const fs::path& file, std::vector<Setting>& all, std::set<fs::path>& seen) {
  if (!is_file(file) || !seen.insert(file).second) return;
  bool counts = true;
  for (std::string line : lines_of(read(file))) {
    if (line.rfind("\xEF\xBB\xBF", 0) == 0) line.erase(0, 3);
    line = trimmed(line);
    if (line.empty() || line[0] == '#') continue;
    if (line[0] == '[') {
      counts = line.rfind("[default]", 0) == 0;
      continue;
    }
    if (!counts) continue;
    const size_t equals = line.find('=');
    std::string name = trimmed(line.substr(0, equals)), value = equals == std::string::npos ? "yes" : trimmed(line.substr(equals + 1));
    if (name.rfind("--", 0) == 0) name.erase(0, 2);
    if (!value.empty() && (value[0] == '"' || value[0] == '\'')) {
      value = value.substr(1, value.find(value[0], 1) - 1);
    } else if (const size_t comment = value.find(" #"); comment != std::string::npos) {
      value = trimmed(value.substr(0, comment));
    }
    all.push_back({name, value});
    if (name == "include" && value.rfind("~~/", 0) == 0) read_settings(folder, folder / kConfig / fs::u8path(value.substr(3)), all, seen);
  }
}

std::vector<Setting> settings_of(const fs::path& folder) {
  std::vector<Setting> all;
  std::set<fs::path> seen;
  read_settings(folder, folder / kConfig / "mpv.conf", all, seen);
  return all;
}

std::string last(const std::vector<Setting>& settings, const std::string& name) {
  std::string value;
  for (const Setting& s : settings)
    if (s.name == name) value = s.value;
  return value;
}

// The file with the keys: mpv reads one, the one that input-conf names, or else input.conf. Empty: it is somewhere else, and stays as it is
std::string keys_file(const std::vector<Setting>& settings) {
  const std::string given = last(settings, "input-conf");
  if (given.empty()) return std::string(kConfig) + "/input.conf";
  if (given.rfind("~~/", 0) != 0 || given.find("..") != std::string::npos) return "";
  return std::string(kConfig) + given.substr(2);
}

// Scripts for new frames that run with every video: vf=vapoursynth=... in the settings
std::vector<std::string> others_in(const std::vector<Setting>& settings) {
  std::vector<std::string> found;
  for (const Setting& s : settings) {
    if (s.name == "vf" || s.name == "vf-clr" || s.name == "vf-set") found.clear();
    const std::string value = lower(s.value);
    if (s.name.rfind("vf", 0) != 0 || value.find("vapoursynth") == std::string::npos) continue;
    const size_t end = value.find(".vpy");
    if (end == std::string::npos) continue;
    const size_t slash = s.value.find_last_of("/\\=\"'", end);
    const std::string file = s.value.substr(slash + 1, end + 4 - slash - 1), name = lower(file);
    // As rife.lua knows them
    if (name.rfind("memc", 0) == 0 || name.find("rife") != std::string::npos || name.find("drba") != std::string::npos || name.find("svp") != std::string::npos)
      found.push_back(file);
  }
  return found;
}

// ------------------------------------------------------------------------------------------------------------ our lines in the file with the keys

struct Block {
  size_t from = std::string::npos, to = 0;  // of the text
  explicit operator bool() const { return from != std::string::npos; }
};

Block block_in(const std::string& text) {
  Block b;
  for (size_t at = 0; at < text.size();) {
    const size_t end = std::min(text.find('\n', at), text.size() - 1) + 1;
    if (!b && text.compare(at, std::char_traits<char>::length(kBegin), kBegin) == 0) b.from = at;
    if (b && text.compare(at, std::char_traits<char>::length(kEnd), kEnd) == 0) {
      b.to = end;
      return b;
    }
    at = end;
  }
  return {};
}

// `joined`: we had to end its last line first
std::string without_block(const std::string& text, bool joined) {
  const Block b = block_in(text);
  if (!b) return text;
  size_t from = b.from;
  if (joined && b.to == text.size() && from && text[from - 1] == '\n') from -= from > 1 && text[from - 2] == '\r' ? 2 : 1;
  return text.substr(0, from) + text.substr(b.to);
}

std::string first_free(const std::string& text, const std::array<const char*, 3>& keys) {
  std::set<std::string> taken;
  for (const std::string& line : lines_of(text)) {
    const std::string t = trimmed(line);
    if (!t.empty() && t[0] != '#') taken.insert(lower(t.substr(0, t.find_first_of(" \t"))));
  }
  for (const char* const key : keys)
    if (!taken.count(lower(key))) return key;
  return "";
}

std::vector<std::string> key_lines(const std::string& key, const std::string& status_key) {
  // A line without a key is one of the menu, which some interfaces make of what stands behind #!
  const auto line = [](const std::string& k, const std::string& command, const std::string& menu) {
    std::string s = k.empty() ? "#" : k;
    s.resize(std::max<size_t>(s.size() + 1, 12), ' ');
    s += command;
    s.resize(std::max<size_t>(s.size() + 1, 56), ' ');
    return s + "#! VF 滤镜 > " + menu;
  };
  return {std::string(kBegin) + ": RIFE Kit puts these lines here and takes them away again",
          line(key, "script-binding rife/switch", "RIFE 补帧 开/关"),
          line(status_key, "script-binding rife/status", "RIFE 补帧 状态"),
          line("", "script-message-to rife level smooth", "RIFE 补帧 流畅"),
          line("", "script-message-to rife level balanced", "RIFE 补帧 平衡"),
          line("", "script-message-to rife level quality", "RIFE 补帧 画质"),
          kEnd};
}

// ------------------------------------------------------------------------------------------------------------ what was changed

struct Entry {
  std::string path;           // in the folder of the player, with slashes
  std::string before, after;  // SHA-256; before empty: there was no such file
  std::string backup;         // name in rife-kit/backup, if there is one
  bool edited = false, joined = false;
};

struct SettingEntry {
  std::string name;
  Json before, after;
};

struct Record {
  std::string version;
  bool finished = false;
  SetupOptions options;
  std::string key, status_key;
  std::vector<Entry> entries;
  std::vector<SettingEntry> settings;
  std::vector<std::string> folders;  // that were not there, the outer ones first
};

// It decides what is deleted, and a person may have copied it from elsewhere
void inside_only(const std::string& path) {
  const fs::path p = fs::u8path(path);
  if (path.empty() || p.is_absolute() || p.has_root_name() || path[0] == '/' || path[0] == '\\' || path.find("..") != std::string::npos)
    throw Error("setup_damaged", "the record of the setup names " + path + ", which is not in the folder of the player");
}

std::optional<Record> read_record(const fs::path& folder) {
  const fs::path file = folder / record_path(folder);
  if (!is_file(file)) return {};
  try {
    const Json j = Json::read(read(file));
    if (j["format"].integer() != kFormat) throw Error("program_too_old", "a newer version of this program has set the player up");
    Record r;
    r.version = j["version"].string();
    r.finished = j["finished"].text() == "true";
    r.options.model = j["model"].string(), r.options.level = j["level"].string(), r.options.start = j["start"].string() == "always";
    r.key = j["key"].string(), r.status_key = j["status_key"].string();
    for (const Json& f : j["files"].array()) {
      r.entries.push_back(
          {f["path"].string(), f["before"].string(), f["after"].string(), f["backup"].string(), f["edited"].text() == "true", f["joined"].text() == "true"});
      inside_only(r.entries.back().path);
      if (r.entries.back().backup.find_first_not_of("0123456789") != std::string::npos) inside_only("..");
    }
    if (j.has("settings"))
      for (const Json& e : j["settings"].array()) r.settings.push_back({e["name"].string(), e["before"], e["after"]});
    for (const Json& f : j["folders"].array()) {
      r.folders.push_back(f.string());
      inside_only(r.folders.back());
    }
    return r;
  } catch (const Error&) {
    throw;
  } catch (const std::exception& e) {
    throw Error("setup_damaged", file.u8string() + ": " + e.what());
  }
}

void write_record(const fs::path& folder, const Record& r) {
  Json::Array files, settings, folders;
  for (const Entry& e : r.entries)
    files.push_back(
        Json().add("path", e.path).add("before", e.before).add("after", e.after).add("backup", e.backup).add("edited", e.edited).add("joined", e.joined));
  for (const SettingEntry& e : r.settings) settings.push_back(Json().add("name", e.name).add("before", e.before).add("after", e.after));
  for (const std::string& f : r.folders) folders.emplace_back(f);
  const Json j = Json()
                     .add("format", kFormat)
                     .add("version", r.version)
                     .add("finished", r.finished)
                     .add("model", r.options.model)
                     .add("level", r.options.level)
                     .add("start", r.options.start ? "always" : "key")
                     .add("key", r.key)
                     .add("status_key", r.status_key)
                     .add("files", files)
                     .add("settings", settings)
                     .add("folders", folders);
  write(folder / record_path(folder), j.text() + '\n');
}

fs::path backup_of(const fs::path& folder, const Entry& e) { return folder / own(folder) / "backup" / e.backup; }

// ------------------------------------------------------------------------------------------------------------ the changes

// One file as it was before
Change revert(const fs::path& folder, const Entry& e, bool dry_run) {
  const fs::path file = folder / fs::u8path(e.path);
  Change c{file, "", {}, {}, false};
  const std::string now = sum_of(file);
  if (now == e.before) return c;
  if (e.edited && !now.empty()) {
    const std::string text = read(file), rest = without_block(text, e.joined);
    if (now != e.after) {  // somebody has written into it since: only our lines go
      if (rest == text) return c;
      c.what = "edit";
    } else {
      c.what = e.before.empty() ? "remove" : "edit";
    }
    if (const Block b = block_in(text); b && c.what == "edit") c.removed = lines_of(text.substr(b.from, b.to - b.from));
    if (dry_run) return c;
    if (now != e.after)
      write(file, rest);
    else if (e.before.empty())
      delete_file(file);
    else
      write(file, read(backup_of(folder, e)));
    return c;
  }
  if (e.edited && !e.before.empty()) return c;  // the user has deleted it
  c.changed_since = !now.empty() && now != e.after;
  c.what = e.before.empty() ? "remove" : "restore";
  if (dry_run) return c;
  if (e.before.empty())
    delete_file(file);
  else
    write(file, read(backup_of(folder, e)));
  return c;
}

void add(std::vector<Change>& all, Change c) {
  if (!c.what.empty()) all.push_back(std::move(c));
}

struct Target {
  std::string path, text;
  bool edited = false;
};

std::string script_options(const SetupOptions& o) {
  std::string s = "# Written by RIFE Kit: what rife.lua begins with\nstart=";
  s.append(o.start ? "yes" : "no").append("\nlevel=").append(o.level).append("\nmodel=").append(o.model).append("\n");
  for (const auto& [preset, levels] : o.of) s.append(preset).append("=").append(levels).append("\n");
  return s;
}

// ------------------------------------------------------------------------------------------------------------ the settings of PotPlayer

// It keeps the text of the script itself, not where it is
const char* const kUse = "VapoursynthUse";
const char* const kText = "VapoursynthScript";
const char* const kOtherUse = "AvisynthUse";
const char* const kMark = "# RIFE Kit:";

bool on(const Json& value) { return !value.is_null() && value.text() == "1"; }

bool has_ours(const Settings& s) {
  const Json text = s.get(kText);
  return !text.is_null() && text.text().find(kMark) != std::string::npos;
}

// "720/3", or by the lines of the film where the presets were timed: {"1080": "720/3", "2160": "480/3"}
Json level_of(const SetupOptions& o) {
  const auto known = std::find_if(o.of.begin(), o.of.end(), [&](const auto& p) { return p.first == o.level; });
  if (known == o.of.end()) return o.level;
  Json sizes;
  std::istringstream in(known->second);
  for (std::string one; std::getline(in, one, ',');) sizes.add(one.substr(0, one.find(':')), one.substr(one.find(':') + 1));
  return sizes;
}

// PotPlayer writes the time of a frame into the field for how long it lasts, so the rate has to come from container_fps. sys.prefix is the folder of the
// player: Python is in it
std::string potplayer_script(const SetupOptions& o) {
  return std::string(kMark) +
         " new frames. \"Restore\" in RIFE Kit takes this away again\r\n"
         "import sys\r\n"
         "from fractions import Fraction\r\n"
         "\r\n"
         "if container_fps > 0:\r\n"
         "    rate = Fraction(container_fps).limit_denominator(1001)\r\n"
         "    video_in = video_in.std.AssumeFPS(fpsnum=rate.numerator, fpsden=rate.denominator)\r\n"
         "    user_data = globals().get(\"user_data\") or '" +
         Json().add("Model", o.model).add("Level", level_of(o)).text() +
         "'\r\n"
         "    with open(sys.prefix + r\"\\rife-kit\\MEMC_RIFE_VK.vpy\", encoding=\"utf-8\") as script:\r\n"
         "        exec(compile(script.read(), script.name, \"exec\"))\r\n"
         "else:\r\n"
         "    video_in.set_output()\r\n";
}

void describe(std::vector<std::string>& lines, const std::string& name, const Json& value) {
  if (value.is_null()) return;
  if (name != kText) return lines.push_back(name + " = " + value.text());
  lines.push_back(name + " =");
  for (const std::string& line : lines_of(value.string())) lines.push_back("  " + line);
}

// `back`: to what was before
void change_settings(const Settings& s, const std::vector<SettingEntry>& entries, bool back, bool dry_run, std::vector<Change>& changes) {
  Change c{fs::u8path(s.place), "", {}, {}, false};
  for (const SettingEntry& e : entries) {
    const Json now = s.get(e.name), &then = back ? e.before : e.after;
    if (now.text() == then.text()) continue;
    c.what = "settings";
    describe(c.removed, e.name, now);
    describe(c.added, e.name, then);
    if (!dry_run) s.set(e.name, then);
  }
  if (!c.what.empty()) changes.push_back(std::move(c));
}

std::vector<SettingEntry> wanted_settings(const Settings& s, const std::optional<Record>& old, const SetupOptions& o) {
  std::vector<SettingEntry> all = {{kText, {}, potplayer_script(o)}, {kUse, {}, o.start ? 1 : 0}};
  if (on(s.get(kOtherUse)) || (old && old->settings.size() > all.size())) all.push_back({kOtherUse, {}, 0});  // it runs only one of the two
  const bool still = old && has_ours(s);  // else the user has chosen another script since, which is what comes back
  for (SettingEntry& e : all) {
    e.before = s.get(e.name);
    if (still)
      for (const SettingEntry& was : old->settings)
        if (was.name == e.name) e.before = was.before;
  }
  return all;
}

void take_back(const fs::path& folder, const Settings& settings, const Record& r, bool dry_run, std::vector<Change>& changes) {
  // Everything that is needed is there, before anything goes
  for (const Entry& e : r.entries)
    if (!e.backup.empty() && sum_of(backup_of(folder, e)) != e.before)
      throw Error("setup_damaged", "the copy of " + e.path + " in " + (folder / own(folder)).u8string() + " is not what it was");
  if (!r.settings.empty() && has_ours(settings)) change_settings(settings, r.settings, true, dry_run, changes);
  for (const Entry& e : r.entries) add(changes, revert(folder, e, dry_run));
  if (dry_run) return;
  std::error_code none;
  fs::remove(folder / kStatus, none);
  fs::remove_all(folder / own(folder) / "backup", none);
  delete_file(folder / record_path(folder));
  for (auto f = r.folders.rbegin(); f != r.folders.rend(); ++f) fs::remove(folder / fs::u8path(*f), none);  // only an empty one goes
}

}  // namespace

namespace {

// Whether it is set up already, by what we have written down
void add_record(const fs::path& folder, FoundPlayer& p) {
  p.state = "ready";
  try {
    if (const std::optional<Record> r = read_record(folder)) p.state = r->finished ? "set_up" : "unfinished", p.version = r->version;
  } catch (const Error& e) {
    p.state = "needs", p.reason = e.code;
  }
}

FoundPlayer look_at_potplayer(const fs::path& folder, const Settings& settings) {
  FoundPlayer p{"potplayer", "PotPlayer", folder / kPotPlayer, "", "", {}, ""};
  if (on(settings.get("UseIni")) || is_file(folder / "PotPlayerMini64.ini")) {
    p.state = "needs", p.reason = "settings_in_file";
    return p;
  }
  if (on(settings.get(kUse)) && !has_ours(settings)) p.others.emplace_back("VapourSynth");
  if (on(settings.get(kOtherUse))) p.others.emplace_back("AviSynth");
  add_record(folder, p);
  return p;
}

}  // namespace

FoundPlayer look_at(const fs::path& folder, const Settings& settings) {
  struct Known {
    const char *program, *kind, *name;
  };
  static constexpr std::array<Known, 6> kOthers = {{{"PotPlayerMini.exe", "potplayer", "PotPlayer"},
                                                    {"PotPlayer64.exe", "potplayer", "PotPlayer"},
                                                    {"mpc-hc64.exe", "mpc_hc", "MPC-HC"},
                                                    {"mpc-hc.exe", "mpc_hc", "MPC-HC"},
                                                    {"mpc-be64.exe", "mpc_be", "MPC-BE"},
                                                    {"mpc-be.exe", "mpc_be", "MPC-BE"}}};
  FoundPlayer p;
  if (!is_mpv(folder)) {
    if (is_file(folder / kPotPlayer)) return look_at_potplayer(folder, settings);
    for (const Known& k : kOthers)
      if (is_file(folder / k.program)) return {k.kind, k.name, folder / k.program, "impossible", "no_safe_way", {}, ""};
    return p;
  }
  const bool lazy = is_file(folder / kConfig / "input_uosc.conf") || is_folder(folder / "Lib/site-packages/k7sfunc");
  p.kind = lazy ? "mpv_lazy" : "mpv", p.name = lazy ? "mpv-lazy" : "mpv", p.program = folder / "mpv.exe";
  const auto needs = [&](const char* reason) {
    p.state = "needs", p.reason = reason;
    return p;
  };
  if (!is_file(folder / "VSScript.dll")) return needs("vapoursynth");
  if (!is_folder(folder / "vs-plugins")) return needs("plugin_folder");
  if (!is_folder(folder / kConfig)) return needs("settings");
  const std::vector<Setting> configured = settings_of(folder);
  if (last(configured, "load-scripts") == "no") return needs("scripts_off");
  p.others = others_in(configured);
  add_record(folder, p);
  return p;
}

namespace {

// The files that go into a player as they are: their places, and where we have them
std::map<std::string, fs::path> files_for(const fs::path& folder, const Parts& parts, const std::string& model) {
  std::map<std::string, fs::path> all = {{kPlugin, parts.plugin}, {model_path(model), parts.model}, {script_path(folder), parts.script}};
  if (is_mpv(folder)) {
    all.emplace(kKeys, parts.keys);
  } else {
    std::error_code none;
    for (const fs::directory_entry& e : fs::recursive_directory_iterator(parts.runtime, none))
      if (e.is_regular_file()) all.emplace(e.path().lexically_relative(parts.runtime).generic_u8string(), e.path());
  }
  return all;
}

std::vector<Target> targets(const fs::path& folder, const Parts& parts, const SetupOptions& options) {
  std::vector<Target> all;
  for (const auto& [path, file] : files_for(folder, parts, options.model)) all.push_back({path, read(file)});
  if (is_mpv(folder)) all.push_back({"portable_config/script-opts/rife.conf", script_options(options)});
  return all;
}

}  // namespace

std::string recorded_model(const fs::path& folder) {
  const std::optional<Record> r = read_record(folder);
  return r ? r->options.model : "";
}

bool renewable(const fs::path& folder, const Settings& settings, const Parts& parts) {
  const std::optional<Record> r = read_record(folder);
  if (!r) return false;
  std::array<int, 3> ours{}, theirs{};
  std::sscanf(parts.version.c_str(), "%d.%d.%d", ours.data(), &ours[1], &ours[2]);
  std::sscanf(r->version.c_str(), "%d.%d.%d", theirs.data(), &theirs[1], &theirs[2]);
  if (theirs > ours) return false;
  if (!r->settings.empty() && !has_ours(settings)) return true;  // PotPlayer has lost its settings
  const std::map<std::string, fs::path> files = files_for(folder, parts, r->options.model);
  return std::any_of(r->entries.begin(), r->entries.end(), [&](const Entry& e) {
    const auto f = files.find(e.path);
    return f != files.end() && is_file(f->second) && e.after != sum_of(f->second);
  });
}

Plan set_up(const fs::path& folder, const Settings& settings, const Parts& parts, const SetupOptions& options, bool dry_run) {
  const std::optional<Record> old = read_record(folder);
  const auto known = [&](const std::string& path) -> const Entry* {
    if (!old) return nullptr;
    const auto e = std::find_if(old->entries.begin(), old->entries.end(), [&](const Entry& x) { return x.path == path; });
    return e == old->entries.end() ? nullptr : &*e;
  };
  std::vector<Target> all = targets(folder, parts, options);

  Record r;
  r.version = parts.version, r.options = options;
  Plan plan;
  if (const std::string path = is_mpv(folder) ? keys_file(settings_of(folder)) : ""; !path.empty()) {
    const fs::path file = folder / fs::u8path(path);
    const Entry* const e = known(path);
    const std::string text = is_file(file) ? without_block(read(file), e && e->joined) : "";
    if (text.find("script-binding rife/switch") == std::string::npos) {  // else the user has given it a key
      r.key = first_free(text, {"TAB", "F7", "F6"}), r.status_key = first_free(text, {"Shift+TAB", "Shift+F7", "Shift+F6"});
      const std::string end = text.find("\r\n") != std::string::npos ? "\r\n" : "\n";
      std::string now = text;
      if (!now.empty() && now.back() != '\n') now += end;
      for (const std::string& line : key_lines(r.key, r.status_key)) now += line + end;
      all.push_back({path, now, true});
    }
  }
  plan.key = r.key, plan.status_key = r.status_key;

  struct Copy {
    std::string name, text;
  };
  std::vector<Copy> copies;
  std::vector<const Target*> writes;
  size_t bytes = 0;
  int next = 0;
  if (old)
    for (const Entry& e : old->entries)
      if (!e.backup.empty()) next = std::max(next, std::stoi(e.backup) + 1);
  for (const Target& t : all) {
    const fs::path file = folder / fs::u8path(t.path);
    const bool there = is_file(file);
    const std::string text = there ? read(file) : "", now = there ? sum_of(text) : "";
    const Entry* const was = known(t.path);
    Entry e{t.path, "", sum_of(t.text), "", t.edited, false};
    // The file as it is without us, if it has to be kept
    std::optional<std::string> before;
    if (t.edited) {
      const std::string plain = without_block(text, was && was->joined);
      if (there && !(was && was->before.empty() && plain.empty())) before = plain;
      e.joined = !plain.empty() && plain.back() != '\n';
    } else if (was && was->before != was->after) {
      e.before = was->before, e.backup = was->backup;
    } else if (there) {
      before = text;
    }
    if (before) {
      e.before = sum_of(*before);
      if (was && !was->backup.empty() && was->before == e.before) {
        e.backup = was->backup;
      } else if (e.before != e.after) {
        e.backup = std::to_string(next++);
        copies.push_back({e.backup, *before});
        bytes += before->size();
      }
    }
    if (now != e.after) {
      Change c{file, !there ? "add" : t.edited ? "edit" : "replace", {}, {}, false};
      c.changed_since = was && !t.edited && there && now != was->after && now != was->before;
      if (t.edited) {
        const Block b = block_in(t.text), mine = block_in(text);
        c.added = lines_of(t.text.substr(b.from, b.to - b.from));
        if (mine) c.removed = lines_of(text.substr(mine.from, mine.to - mine.from));
      }
      add(plan.changes, c);
      writes.push_back(&t);
      bytes += t.text.size();
    }
    r.entries.push_back(e);
  }
  // What an earlier setup needed and this one does not, such as another model
  std::vector<Entry> leftover;
  if (old)
    for (const Entry& e : old->entries)
      if (std::none_of(all.begin(), all.end(), [&](const Target& t) { return t.path == e.path; })) leftover.push_back(e);
  for (const Entry& e : leftover) add(plan.changes, revert(folder, e, true));
  if (!is_mpv(folder)) r.settings = wanted_settings(settings, old, options);
  change_settings(settings, r.settings, false, true, plan.changes);
  if (dry_run) return plan;

  std::error_code none;
  if (const fs::space_info space = fs::space(folder, none); !none && space.available < bytes + (8U << 20))
    throw Error("disk_full", "there is no room in " + folder.u8string());

  if (old) r.folders = old->folders;
  std::vector<std::string> needed = {own(folder) + "/backup/x"};
  for (const Target& t : all) needed.push_back(t.path);
  for (const std::string& path : needed) {
    for (size_t slash = path.find('/'); slash != std::string::npos; slash = path.find('/', slash + 1)) {
      const std::string f = path.substr(0, slash);
      if (!is_folder(folder / fs::u8path(f)) && std::find(r.folders.begin(), r.folders.end(), f) == r.folders.end()) r.folders.push_back(f);
    }
  }
  // Until the end the record knows both: what was before this time is found by its sum
  Record under_way = r;
  under_way.entries.insert(under_way.entries.end(), leftover.begin(), leftover.end());
  try {
    for (const Copy& c : copies) write(folder / own(folder) / "backup" / c.name, c.text);
    write_record(folder, under_way);
  } catch (const Error&) {  // nothing of the player has changed
    for (const Copy& c : copies) fs::remove(folder / own(folder) / "backup" / c.name, none);
    if (!old)
      for (auto f = r.folders.rbegin(); f != r.folders.rend(); ++f) fs::remove(folder / fs::u8path(*f), none);
    throw;
  }
  try {
    for (const Target* const t : writes) write(folder / fs::u8path(t->path), t->text);
    for (const Entry& e : leftover) revert(folder, e, false);
    std::vector<Change> done;
    change_settings(settings, r.settings, false, false, done);
  } catch (const Error&) {
    std::vector<Change> back;
    take_back(folder, settings, under_way, false, back);
    throw;
  }
  r.finished = true;
  write_record(folder, r);
  // Copies that nothing needs any more
  if (old)
    for (const Entry& e : old->entries)
      if (!e.backup.empty() && std::none_of(r.entries.begin(), r.entries.end(), [&](const Entry& x) { return x.backup == e.backup; }))
        fs::remove(backup_of(folder, e), none);
  return plan;
}

Plan take_back(const fs::path& folder, const Settings& settings, bool dry_run) {
  const std::optional<Record> r = read_record(folder);
  if (!r) throw Error("not_set_up", "this program has changed nothing in " + folder.u8string());
  Plan plan;
  take_back(folder, settings, *r, dry_run, plan.changes);
  return plan;
}

Json options_of(const fs::path& folder) {
  const std::optional<Record> r = read_record(folder);
  if (!r) return {};
  return Json()
      .add("model", r->options.model)
      .add("level", r->options.level)
      .add("start", r->options.start ? "always" : "key")
      .add("key", r->key)
      .add("status_key", r->status_key);
}
