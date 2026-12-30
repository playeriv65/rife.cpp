#include "letters.h"

#include <cmath>
#include <cstdio>
#include <filesystem>
#include <map>

#include "../src/core/model_name.h"
#include "action.h"
#include "media.h"
#include "rife.h"
#ifdef _WIN32
#include <io.h>
#define isatty _isatty
#define fileno _fileno
#else
#include <unistd.h>
#endif

namespace fs = std::filesystem;

namespace {

constexpr int kRefused = 255;  // of rife-ncnn-vulkan, whatever went wrong

const char* const kUsage =
    "Usage: rife -i clip.mp4 -o out.mp4 [options]       a video with more frames per second\n"
    "       rife -i infolder -o outfolder [options]     more pictures from a folder of them (png, jpg, webp)\n"
    "       rife -0 a.png -1 b.png -o out.png [options] the picture between two\n"
    "\n"
    "  -r rate     frames per second of the video: 60, 24000/1001, or a multiple like 2x (default)\n"
    "  -n count    frames or pictures to write (default: twice as many)\n"
    "  -s time     of the picture between two, more than 0 and less than 1 (default: 0.5)\n"
    "  -f names    of the pictures in the folder (default: %08d.png)\n"
    "  -q quality  of webp files (default: 100, without loss)\n"
    "  -m model    a name that `rife model.list` prints\n"
    "  -g gpu      a number that -l prints (default: the fastest one); -1: the processor\n"
    "  -u          a smaller picture for the network: faster, for 4K\n"
    "  -v          a line for every picture that is written\n"
    "  -l          prints the GPUs and the processor\n"
    "  -h          prints this\n"
    "\n"
    "Files that exist are replaced, but never the source. For other programs and for agents: `rife guide`.\n";

// The letters with their values; those without one have an empty one
std::map<char, std::string> read(const std::vector<std::string>& given) {
  static const std::string kWithValue = "01ionsmgjfqr", kAlone = "vxzulh";
  std::map<char, std::string> found;
  for (size_t i = 0; i < given.size(); ++i) {
    const std::string& word = given[i];
    if (word.empty()) continue;  // REAL-Video-Enhancer 1.x passes one for -u when that is off
    if (word.size() < 2 || word[0] != '-') throw Error("bad_argument", "what is " + word + "? Every value follows its letter");
    for (size_t k = 1; k < word.size(); ++k) {  // -vu is -v -u, and -r60 is -r 60
      const char letter = word[k];
      if (kWithValue.find(letter) != std::string::npos) {
        if (k + 1 == word.size() && ++i == given.size()) throw Error("bad_argument", std::string("nothing follows -") + letter);
        found[letter] = k + 1 < word.size() ? word.substr(k + 1) : given[i];
        break;
      }
      if (kAlone.find(letter) == std::string::npos) throw Error("bad_argument", "there is no option " + word);
      found[letter];
    }
  }
  return found;
}

void note(const std::string& text) { std::fprintf(stderr, "%s\n", text.c_str()); }

std::string without_slash(std::string path) {
  while (path.size() > 1 && (path.back() == '/' || path.back() == '\\')) path.pop_back();
  return path;
}

// Folders with files for ncnn are given to -m. This program has its own models
std::string model_of(const std::string& given) {
  std::string name = fs::u8path(without_slash(given)).filename().u8string();
  const Json models = perform("model.list", {}, {});
  for (const auto& [key, items] : models.object())
    if (key == "items")
      for (const Json& m : items.array())
        if (m.object()[0].second.string() == name) return name;
  if (fs::u8path(given).extension() == ".gguf") return given;
  if (name != "rife-v4.25-lite") note("-m " + given + ": this program does not have that model and takes " + kDefaultModel);
  return kDefaultModel;
}

std::string gpu_of(const std::string& given) {
  const std::string first = given.substr(0, given.find(','));
  if (first != given) note("-g " + given + ": this program uses one device, " + first);
  return first == "-1" ? "cpu" : first;
}

void run(std::map<char, std::string> given) {
  const auto has = [&](char letter) { return given.count(letter) != 0; };
  if (has('x') || has('z')) note("-x and -z do nothing here: the network has no slower, better variant");
  const bool two = has('0') && has('1') && !has('i');
  if (!has('o') || !(two || has('i'))) throw Error("bad_argument", "-o and either -i or -0 and -1 are needed; -h explains them");

  std::string action;
  std::vector<std::string> values = {"output=" + given['o']};
  const auto take = [&](char letter, const std::string& name) {
    if (has(letter)) values.push_back(name + '=' + given[letter]);
  };
  std::error_code none;
  if (two) {
    action = "images.between";
    take('0', "first"), take('1', "second"), take('s', "time"), take('q', "webp_quality");
  } else if (fs::is_directory(fs::u8path(given['i']), none)) {
    action = "images.interpolate";
    if (!fs::is_directory(fs::u8path(given['o']), none) && fs::u8path(without_slash(given['o'])).has_extension())
      throw Error("bad_argument", "-i is a folder, so -o has to be one: there is no folder " + given['o']);
    if (has('r')) throw Error("bad_argument", "-r is for videos; -n says how many pictures a folder gets");
    if (has('f') && given['f'].find('.') == std::string::npos) given['f'] = "%08d." + given['f'];
    if (has('f') && given['f'][0] == '.') given['f'] = "%08d" + given['f'];
    if (has('n') && given['n'] == "0") given.erase('n');
    take('i', "input"), take('n', "count"), take('f', "names"), take('q', "webp_quality");
  } else {
    action = "video.interpolate";
    if (has('n') && has('r')) throw Error("bad_argument", "-n and -r both say how many frames there are; give one");
    if (has('n')) given['r'] = given['n'] + '/' + std::to_string(probe(given['i']).frames) + 'x';
    if (!has('r')) given['r'] = "2x";
    take('i', "input"), take('r', "fps");
  }
  if (has('m')) values.push_back("model=" + model_of(given['m']));
  if (has('g')) values.push_back("device=" + gpu_of(given['g']));
  if (has('u')) values.emplace_back("level=1080/4");

  Run how;
  how.replace = true, how.not_kept = tell_not_kept;
  how.progress = [](double, double) {};
  if (has('v')) {
    how.finished = [](const std::string& line) { note(line + " done"); };
  } else if (isatty(fileno(stderr))) {
    how.progress = [](double done, double remaining) {
      std::fprintf(stderr, "\r%3.0f%%", std::floor(100 * done));
      if (done == 1)
        std::fputs("             \n", stderr);
      else if (remaining >= 0)
        std::fprintf(stderr, ", %.0f s left   ", std::ceil(remaining));
    };
  }
  perform(action, values, how);
}

}  // namespace

int run_letters(const std::vector<std::string>& given) {
  if (given == std::vector<std::string>{"--help"}) {  // -h is that of rife-ncnn-vulkan, on stderr and with its exit status
    std::fputs(kUsage, stdout), std::fflush(stdout);
    return kDone;
  }
  if (given == std::vector<std::string>{"--version"}) {
    std::printf("rife %s\n", rife_version()), std::fflush(stdout);
    return kDone;
  }
  try {
    const std::map<char, std::string> letters = read(given);
    if (letters.count('h') || letters.empty()) {
      std::fputs(kUsage, stderr);
      return kRefused;
    }
    if (letters.count('l')) {
      const int n = rife_gpu_count();
      const std::string why = n < 0 ? rife_error() : "";
      const bool processor = !rife_describe_gpu(RIFE_PROCESSOR)->missing;
      if (n < 0 && !processor) throw Error("no_device", why);
      for (int i = 0; i < n; ++i) std::printf("%d: %s\n", i, rife_gpu_name(i));
      if (processor) std::printf("-1: %s\n", rife_gpu_name(RIFE_PROCESSOR));
      std::fflush(stdout);
      return kDone;
    }
    run(letters);
    return kDone;
  } catch (const std::exception& e) {
    note(cancelled() ? "cancelled" : e.what());
    return kRefused;
  }
}
