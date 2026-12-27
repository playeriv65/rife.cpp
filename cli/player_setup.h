// Sets a player of the user up for new frames, and takes that back. The files in the folder of the player, and the settings that PotPlayer keeps outside of it:
// what there is, what would change, the change, and the way back, byte for byte. Who asks and what runs on the computer is in players.cpp.
//
// What was changed is written down in rife-kit/setup.json (of mpv in portable_config) before anything changes, with the files of before in `backup` beside it:
// an interrupted setup can be taken back too. Whatever goes into a file of the user stands between two lines with our name.
#pragma once
#include <filesystem>
#include <functional>
#include <string>
#include <vector>

#include "json.h"

struct SetupOptions {
  std::string model;                                    // its id
  std::string level;                                    // as rife.lua takes it
  bool start = true;                                    // new frames with every video, or only after the key
  std::vector<std::pair<std::string, std::string>> of;  // what each preset is on this computer: {"balanced", "1080:720/3,2160:480/3"}
};

// What is brought along
struct Parts {
  std::filesystem::path plugin, script, keys, model;  // rifecpp.dll, MEMC_RIFE_VK.vpy, rife.lua, rife-<id>.gguf
  std::filesystem::path runtime;                      // a folder with VapourSynth and Python, for players without
  std::string version;
};

// The settings of PotPlayer: a whole number or a text; null: there is none of that name
struct Settings {
  std::string place;  // for people
  std::function<Json(const std::string& name)> get;
  std::function<void(const std::string& name, const Json& value)> set;
};

struct FoundPlayer {
  std::string kind;                 // mpv_lazy, mpv, potplayer, mpc_hc, mpc_be; empty: no player
  std::string name;                 // for people
  std::filesystem::path program;    // that a person starts
  std::string state;                // ready, set_up, unfinished, needs, impossible
  std::string reason;               // of the last two: vapoursynth, plugin_folder, settings, scripts_off, settings_in_file, no_safe_way
  std::vector<std::string> others;  // scripts for new frames that the settings of the player start with every video
  std::string version;              // that set it up
};

FoundPlayer look_at(const std::filesystem::path& folder, const Settings& settings);                 // whatever is in it
std::string recorded_model(const std::filesystem::path& folder);                                    // empty: it is not set up
bool renewable(const std::filesystem::path& folder, const Settings& settings, const Parts& parts);  // parts: with that model

struct Change {
  std::filesystem::path file;               // or Settings::place
  std::string what;                         // add, replace, edit, remove, restore, settings
  std::vector<std::string> added, removed;  // lines, of the last and of `edit`
  bool changed_since = false;               // by somebody else after we wrote it, which is lost
};

struct Plan {
  std::vector<Change> changes;
  std::string key, status_key;  // that turn new frames on and off, and show what they do; empty: all of ours are taken, the menu has it
};

Plan set_up(const std::filesystem::path& folder, const Settings& settings, const Parts& parts, const SetupOptions& options, bool dry_run);
Plan take_back(const std::filesystem::path& folder, const Settings& settings, bool dry_run);
Json options_of(const std::filesystem::path& folder);  // with which it was set up, and the keys
