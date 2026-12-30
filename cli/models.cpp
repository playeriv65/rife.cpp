#include "models.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <map>
#include <optional>
#include <sstream>
#include <thread>

#include "../src/core/files.h"
#include "../src/core/levels.h"
#include "../src/core/model.h"
#include "../src/core/model_name.h"
#include "../src/core/sha256.h"
#include "download.h"
#include "media.h"
#include "rife.h"

namespace fs = std::filesystem;

extern const char* const kCatalog;  // models/models.json as it was when this program was built

namespace {

// Catalogs, asked in turn: the site, then the main branch. Programs that are installed see the models that came later. The entries name files of releases on
// GitHub; the site has copies of them beside its catalog, in folders named like the releases (site/build.mjs)
const char* const kAddresses = "https://rifecpp.playeriv65.com/files/models.json https://raw.githubusercontent.com/playeriv65/rife.cpp/main/models/models.json";
constexpr int kPatience = 5, kLastPatience = 30;  // seconds without an answer, before the next address is asked and before it fails
constexpr int kSchema = 1;                        // of the catalog. More fields do not change it

fs::path own_models() {
  if (const char* const given = std::getenv("RIFE_MODELS")) return fs::u8path(given);
  return fs::u8path(own_folder()) / "models";
}

// Of the user, where an update of the program leaves it alone
fs::path user_models() {
  std::error_code none;
  // RIFE Kit as a portable folder: this program is in `tools`, and everything that is written goes into `user` (app/lib/src/desktop/folders.dart)
  if (const fs::path portable = fs::u8path(own_folder()).parent_path() / "user"; fs::is_directory(portable, none)) return portable / "models";
#ifdef _WIN32
  const wchar_t* const local = _wgetenv(L"LOCALAPPDATA");
  if (!local) throw Error("output_unwritable", "LOCALAPPDATA is not set");
  return fs::path(local) / "RIFE Kit" / "models";
#else
  const char *const data = std::getenv("XDG_DATA_HOME"), *const home = std::getenv("HOME");
  if (!data && !home) throw Error("output_unwritable", "neither XDG_DATA_HOME nor HOME is set");
  return (data ? fs::path(data) : fs::path(home) / ".local/share") / "rife-kit" / "models";
#endif
}

// On 2026-12-30 a model got another name. What earlier versions have downloaded gets it too, known by its content, so that nobody downloads it again
void rename_downloads() {
  struct Weights {
    uintmax_t bytes;
    const char* sha256;
  };
  // Of 2026-12-23 and of the day before: where there are both, the later ones stay
  static constexpr std::array<Weights, 2> kWeights = {{{11197952, "272865839c49405985e58851e9ffaf49024c0d9509e14db5138dbd6403c9befb"},
                                                       {11237152, "3aa2af63bf96d067e2b0eb2cfac044f68a0b0f6316618a4d397ad76ce32ddf83"}}};
  const fs::path to = user_models() / (std::string(kDefaultModel) + ".gguf");
  std::error_code none;
  for (const Weights& w : kWeights) {
    std::vector<fs::path> found;
    for (const fs::directory_entry& e : fs::directory_iterator(user_models(), none))
      if (e.path().extension() == ".gguf" && name_of_model(e.path()) != kDefaultModel && e.file_size(none) == w.bytes) found.push_back(e.path());
    for (const fs::path& file : found) {
      const std::optional<std::vector<char>> all = read_file(file);
      Sha256 sum;
      if (all) sum.add(all->data(), all->size());
      if (sum.text() != w.sha256) continue;
      if (fs::exists(to, none))
        fs::remove(file, none);
      else
        fs::rename(file, to, none);
    }
  }
}

struct Installed {
  std::string file;
  Model model;
  bool of_user;
  bool removable;  // the user has one, also if that of the program is used
};

// By their names; of two with the same name the later one, and that of the program if they are the same
std::map<std::string, Installed> installed(Json::Array& unreadable) {
  rename_downloads();
  std::map<std::string, Installed> all;
  for (const bool of_user : {false, true}) {
    std::error_code none;
    for (const fs::directory_entry& e : fs::directory_iterator(of_user ? user_models() : own_models(), none)) {
      const std::string name = e.path().filename().u8string();
      if (name.rfind("rife-", 0) != 0 || e.path().extension() != ".gguf") continue;
      try {
        Installed found{e.path().u8string(), Model(e.path().u8string()), of_user, of_user};
        const std::string id = name_of_model(e.path());
        const auto other = all.find(id);
        if (other == all.end())
          all.emplace(id, std::move(found));
        else if (other->second.model.date < found.model.date)
          other->second = std::move(found);
        else
          other->second.removable |= of_user;
      } catch (const std::exception& wrong) {
        unreadable.emplace_back(wrong.what());
      }
    }
  }
  return all;
}

struct Offered {
  std::string id, name, date, license, sha256, needs;  // the oldest version of the program that can run it
  Json description;                                    // by language: en-US, zh-CN
  Json::Array tags;
  std::vector<std::string> addresses;  // of the same file, tried in turn
  int64_t bytes;
  bool runs;  // with this version of the program
  bool tagged(const char* tag) const {
    return std::any_of(tags.begin(), tags.end(), [&](const Json& t) { return t.string() == tag; });
  }
};

std::array<int, 3> version(const std::string& text) {
  std::array<int, 3> v{};
  if (std::sscanf(text.c_str(), "%d.%d.%d", &v[0], &v[1], &v[2]) < 1) throw std::runtime_error(text + " is no version");
  return v;
}

// Fields as in the catalog of Vibe (https://github.com/thewh1teagle/vibe), and the date, by which an update is known
std::vector<Offered> read_catalog(const std::string& text) {
  const Json catalog = Json::read(text);
  if (catalog["schema"].integer() != kSchema) throw std::runtime_error("it was made for another version of this program");
  std::vector<Offered> all;
  for (const Json& m : catalog["models"].array()) {
    Offered o{m["id"].string(),
              m["name"].string(),
              m["date"].string(),
              m["license"].string(),
              m["sha256"].string(),
              m["minAppVersion"].string(),
              m["description"],
              m["tags"].array(),
              {m["url"].string()},
              m["size"].integer(),
              false};
    o.description["en-US"].string();
    if (m.has("mirrors"))
      for (const Json& mirror : m["mirrors"].array()) o.addresses.push_back(mirror.string());
    // It becomes a part of the name of a file
    if (o.id.empty() || o.id.find_first_not_of("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-") != std::string::npos)
      throw std::runtime_error("the id " + o.id + " has letters that it may not have");
    o.runs = version(o.needs) <= version(rife_version());
    all.push_back(std::move(o));
  }
  return all;
}

struct Catalog {
  std::vector<Offered> models;
  std::string not_refreshed;  // why it is the copy in this program
};

std::vector<std::string> catalogs() {
  const char* const others = std::getenv("RIFE_CATALOG");
  std::istringstream text(others ? others : kAddresses);
  return {std::istream_iterator<std::string>(text), {}};
}

Catalog catalog() {
  const std::vector<std::string> addresses = catalogs();
  std::string wrong;
  for (const std::string& address : addresses) {
    try {
      std::string text;
      download(address, &address == &addresses.back() ? kLastPatience : kPatience, [&](const char* data, size_t n) {
        text.append(data, n);
        if (text.size() > 1 << 20) throw std::runtime_error("it is too long");
      });
      return {read_catalog(text), ""};
    } catch (const std::exception& e) {
      if (cancelled()) throw Error("cancelled", "cancelled");
      wrong = "the catalog " + address + ": " + e.what();
    }
  }
  return {read_catalog(kCatalog), wrong};
}

// The copy on the site, the file on GitHub, its mirrors
std::vector<std::string> addresses_of(const Offered& o) {
  std::vector<std::string> all = o.addresses;
  const std::string releases = "/releases/download/", first = catalogs().front();
  if (const size_t at = all.front().find(releases); at != std::string::npos)
    all.insert(all.begin(), first.substr(0, first.rfind('/') + 1) + all.front().substr(at + releases.size()));
  return all;
}

double megabytes(int64_t bytes) { return static_cast<double>(bytes) / 1e6; }

Json item(const std::string& id, const std::string& name, const std::string& description, const std::string& license, const std::string& date,
          bool unfinished) {
  return Json().add("id", id).add("name", name).add("description", description).add("license", license).add("date", date).add("unfinished", unfinished);
}

Json item(const std::string& id, const std::string& name, const Installed& m, const Offered* later) {
  Json::Array sizes;
  for (const int lines : {1080, 1440, 2160}) {
    const Levels levels(m.model.levels_for(lines, lines));
    Json::Array all, automatic;
    for (const Level& l : levels.all) all.emplace_back(name_of(l));
    for (const int l : levels.automatic) automatic.emplace_back(name_of(levels.all[l]));
    Json size = Json().add("lines", lines).add("all", all).add("automatic", automatic);
    for (const Preset p : {SMOOTH, BALANCED, QUALITY}) size.add(kPresets[p], name_of(levels.all[levels.of(p)]));
    sizes.push_back(size);
  }
  Json j = item(id, name, m.model.description, m.model.license, m.model.date, m.model.unfinished);
  std::error_code none;
  j.add("levels", sizes)
      .add("state", later && later->runs ? "update"
                    : m.of_user          ? "installed"
                                         : "built_in")
      .add("removable", m.removable)
      .add("file", m.file)
      .add("size_mb", megabytes(static_cast<int64_t>(fs::file_size(fs::u8path(m.file), none))));
  if (later) j.add("available_date", later->date);
  if (later && !later->runs) j.add("needs_version", later->needs);
  return j;
}

Json item(const Offered& o) {
  Json j = item(o.id, o.name, o.description["en-US"].string(), o.license, o.date, o.tagged("unfinished"));
  j.add("state", o.runs ? "available" : "needs_newer_program").add("size_mb", megabytes(o.bytes));
  if (!o.runs) j.add("needs_version", o.needs);
  return j;
}

// One for each model, which an update replaces
fs::path file_of_user(const std::string& id) { return user_models() / fs::u8path(id + ".gguf"); }

// A file under another name until it is complete, else it goes
class Part {
 public:
  explicit Part(const fs::path& output) : output_(output), path_(output) {
    // What a crash left behind
    std::error_code none;
    for (const fs::directory_entry& e : fs::directory_iterator(output.parent_path(), none))
      if (e.path().extension() == ".part" && fs::file_time_type::clock::now() - e.last_write_time(none) > std::chrono::hours(24)) fs::remove(e.path(), none);
    // Two programs may load the same model at the same time
    path_ += "." + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()) + ".part";
    file_.open(path_, std::ios::binary);
    if (!file_) throw Error("output_unwritable", "cannot write " + path_.u8string());
  }
  ~Part() {
    file_.close();
    std::error_code none;
    fs::remove(path_, none);  // after `finish` there is none
  }
  Part(const Part&) = delete;
  Part& operator=(const Part&) = delete;

  void write(const char* data, size_t n) {
    if (!file_.write(data, static_cast<std::streamsize>(n))) full();
  }
  void finish() {
    file_.close();
    if (!file_) full();
    std::error_code wrong;
    for (int i = 0; i < 5; ++i) {  // on Windows a scanner may hold a new file for a moment
      if (i) std::this_thread::sleep_for(std::chrono::milliseconds(200));
      fs::rename(path_, output_, wrong);
      if (!wrong) return;
    }
    throw Error("output_unwritable", "cannot write " + output_.u8string() + ": " + wrong.message());
  }

 private:
  [[noreturn]] void full() const { throw Error("disk_full", "writing " + output_.u8string() + " failed"); }
  fs::path output_, path_;
  std::ofstream file_;
};

void fetch(const Offered& o, const std::string& address, int patience, const fs::path& output, const Run& run) {
  Part part(output);
  Sha256 sum;
  int64_t got = 0;
  const auto damaged = [&] { return Error("download_damaged", address + " is not the file that the catalog describes"); };
  const auto begin = std::chrono::steady_clock::now();
  download(address, patience, [&](const char* data, size_t n) {
    got += static_cast<int64_t>(n);
    if (got > o.bytes) throw damaged();
    sum.add(data, n);
    part.write(data, n);
    const double done = static_cast<double>(got) / static_cast<double>(o.bytes);
    run.progress(done, std::chrono::duration<double>(std::chrono::steady_clock::now() - begin).count() * (1 - done) / done);
  });
  if (got != o.bytes || sum.text() != o.sha256) throw damaged();
  if (cancelled()) throw Error("cancelled", "cancelled");
  part.finish();
}

}  // namespace

std::string file_of_model(const std::string& model) {
  std::string own = model_file(own_models().u8string(), model);
  if (own == model) return own;
  rename_downloads();
  std::string of_user = fs::u8path(model_file(user_models().u8string(), model)).make_preferred().u8string();
  std::error_code none;
  if (!fs::exists(fs::u8path(of_user), none)) return own;
  if (fs::exists(fs::u8path(own), none) && Model(own).date >= Model(of_user).date) return own;
  return of_user;
}

Json list_models(const Arguments& a, const Run&) {
  Json::Array unreadable, items;
  const std::map<std::string, Installed> here = installed(unreadable);
  const bool everything = a.text("which") == "all";
  const Catalog there = everything ? catalog() : Catalog();
  const auto known = [&](const std::string& id) {
    const auto o = std::find_if(there.models.begin(), there.models.end(), [&](const Offered& x) { return x.id == id; });
    return o == there.models.end() ? nullptr : &*o;
  };
  // Its name for people may change after the file was made
  const std::vector<Offered> named = everything ? there.models : read_catalog(kCatalog);
  const auto name_of = [&](const std::string& id, const Model& m) {
    const auto o = std::find_if(named.begin(), named.end(), [&](const Offered& x) { return x.id == id; });
    return o == named.end() ? m.name : o->name;
  };
  // What the catalog says about a model, whether it is here or not
  const auto add = [&](Json j, const Offered* o) { items.push_back(o ? j.add("descriptions", o->description).add("tags", o->tags) : j); };
  for (const bool unfinished : {false, true}) {
    for (const auto& [id, m] : here) {
      if (m.model.unfinished != unfinished) continue;
      const Offered* const o = known(id);
      add(item(id, name_of(id, m.model), m, o && o->date > m.model.date ? o : nullptr), o);
    }
  }
  for (const Offered& o : there.models)
    if (!here.count(o.id)) add(item(o), &o);
  Json result = Json().add("items", items).add("unreadable", unreadable);
  if (!there.not_refreshed.empty()) result.add("not_refreshed", there.not_refreshed);
  return result;
}

Json download_model(const Arguments& a, const Run& run) {
  const std::string& id = a.text("model");
  const std::vector<Offered> all = catalog().models;
  const auto o = std::find_if(all.begin(), all.end(), [&](const Offered& x) { return x.id == id; });
  if (o == all.end()) throw Error("model_missing", "there is no model " + id + " to download; `rife model.list which=all` lists them", kNotRun);
  if (!o->runs) throw Error("program_too_old", id + " needs version " + o->needs + " of this program, which is " + rife_version());

  const fs::path output = file_of_user(id);
  const Json result = Json().add("output", output.u8string()).add("date", o->date).add("size_mb", megabytes(o->bytes));
  if (run.dry_run) return result;
  std::error_code wrong;
  if (fs::exists(output, wrong) && !run.replace) throw Error("output_exists", output.u8string() + " exists; use --yes to replace it");
  fs::create_directories(output.parent_path(), wrong);
  if (wrong) throw Error("output_unwritable", "cannot make the folder " + output.parent_path().u8string() + ": " + wrong.message());
  if (const fs::space_info space = fs::space(output.parent_path(), wrong); !wrong && space.available < static_cast<uint64_t>(o->bytes))
    throw Error("disk_full", "there is no room for " + output.u8string());

  const std::vector<std::string> addresses = addresses_of(*o);
  for (size_t i = 0;; ++i) {
    const bool last = i + 1 == addresses.size();
    try {
      fetch(*o, addresses[i], last ? kLastPatience : kPatience, output, run);
      return result;
    } catch (const Error&) {  // the next one has the same file
      if (cancelled() || last) throw;
    }
  }
}

Json remove_model(const Arguments& a, const Run& run) {
  const std::string& id = a.text("model");
  Json::Array unreadable;
  const std::map<std::string, Installed> here = installed(unreadable);
  const auto m = here.find(id);
  if (m == here.end()) throw Error("model_missing", "there is no model " + id, kNotRun);
  if (!m->second.removable) throw Error("model_built_in", id + " belongs to the program");
  const fs::path file = fs::u8path(model_file(user_models().u8string(), id)).make_preferred();
  std::error_code wrong;
  if (!run.dry_run) fs::remove(file, wrong);
  if (wrong) throw Error("output_unwritable", "cannot remove " + file.u8string() + ": " + wrong.message());
  return Json().add("output", file.u8string());
}
