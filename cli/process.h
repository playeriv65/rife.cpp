// Child processes with pipes, on Windows and POSIX. Texts are UTF-8.
#pragma once
#include <cstddef>
#include <memory>
#include <string>
#include <vector>

class Process {
 public:
  enum Stream { kClosed, kPipe, kInherit };
  // `command[0]` is a path or a name on the PATH. Throws std::runtime_error if it does not start.
  Process(const std::vector<std::string>& command, Stream in, Stream out, Stream err);
  ~Process();  // stops it if it still runs
  Process(const Process&) = delete;
  Process& operator=(const Process&) = delete;

  size_t read(void* data, size_t bytes);       // of its output, fewer bytes only at the end
  bool read_line(std::string& line);           // of its errors; false at the end
  bool write(const void* data, size_t bytes);  // false when it has closed its input
  void close_input();
  int wait();  // exit status
  void stop();

  [[noreturn]] static void abandon();  // ends this program at once, without its handlers or those of any library

  static void stop_all();  // may be called from a signal handler or another thread

 private:
  struct State;
  std::unique_ptr<State> state_;
};

struct Finished {
  int status;
  std::string out, err;
};
Finished run(const std::vector<std::string>& command);
