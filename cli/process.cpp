#include "process.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cerrno>
#include <cstring>
#include <mutex>
#include <stdexcept>
#include <thread>

#ifdef _WIN32
#include <windows.h>
#else
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>
extern char** environ;
#endif

namespace {

#ifdef _WIN32
using Id = HANDLE;  // a job: the process with everything that it starts. Package managers install small programs that start the real ffmpeg
using End = HANDLE;
const End kNone = nullptr;
void close_end(End e) { CloseHandle(e); }
void end_process(Id id) { TerminateJobObject(id, 1); }
#else
using Id = pid_t;
using End = int;
constexpr End kNone = -1;
void close_end(End e) { ::close(e); }
void end_process(Id id) { ::kill(id, SIGKILL); }

// Both ends are closed in the programs that are started. Apple has no pipe2: there nothing may start between the two steps
std::mutex starting;
bool make_pipe(std::array<End, 2>& ends) {
#ifdef __APPLE__
  if (::pipe(ends.data())) return false;
  for (const End e : ends) ::fcntl(e, F_SETFD, FD_CLOEXEC);
  return true;
#else
  return !::pipe2(ends.data(), O_CLOEXEC);
#endif
}
#endif

// The processes that run, for stop_all: without a lock, because a signal handler reads it
std::array<std::atomic<Id>, 16> running{};

void enter(Id id) {
  for (std::atomic<Id>& place : running) {
    Id empty{};
    if (place.compare_exchange_strong(empty, id)) return;
  }
}
void leave(Id id) {
  for (std::atomic<Id>& place : running) {
    Id mine = id;
    if (place.compare_exchange_strong(mine, Id{})) return;
  }
}

void shut(End& e) {
  if (e == kNone) return;
  close_end(e);
  e = kNone;
}

size_t read_some(End e, void* data, size_t bytes) {
#ifdef _WIN32
  DWORD n = 0;
  return ReadFile(e, data, static_cast<DWORD>(std::min<size_t>(bytes, 1 << 20)), &n, nullptr) ? n : 0;
#else
  ssize_t n = 0;
  do n = ::read(e, data, bytes);
  while (n < 0 && errno == EINTR);
  return n > 0 ? static_cast<size_t>(n) : 0;
#endif
}

}  // namespace

struct Process::State {
  Id id{};
  bool alive = true;
  int status = -1;
  End in = kNone, out = kNone, err = kNone;
#ifdef _WIN32
  HANDLE process = nullptr;
#endif
  std::string rest;  // of err, behind the last line
};

#ifdef _WIN32

namespace {

std::wstring wide(const std::string& s) {
  std::wstring w(MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0), 0);
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), w.data(), static_cast<int>(w.size()));
  return w;
}

// As CommandLineToArgvW reads it
std::wstring command_line(const std::vector<std::string>& command) {
  std::wstring line;
  for (const std::string& argument : command) {
    if (!line.empty()) line += L' ';
    line += L'"';
    size_t slashes = 0;
    for (const wchar_t c : wide(argument)) {
      if (c == L'"') line.append(slashes + 1, L'\\');
      slashes = c == L'\\' ? slashes + 1 : 0;
      line += c;
    }
    line.append(slashes, L'\\') += L'"';
  }
  return line;
}

struct Pipe {
  HANDLE ours = nullptr, theirs = nullptr;
  Pipe(Process::Stream s, bool to_child, DWORD standard) {
    SECURITY_ATTRIBUTES inherit{sizeof(inherit), nullptr, TRUE};
    if (s == Process::kPipe) {
      if (!CreatePipe(to_child ? &theirs : &ours, to_child ? &ours : &theirs, &inherit, 1 << 20)) throw std::runtime_error("cannot make a pipe");
      SetHandleInformation(ours, HANDLE_FLAG_INHERIT, 0);
    } else if (s == Process::kClosed) {
      theirs = CreateFileW(L"NUL", to_child ? GENERIC_READ : GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, &inherit, OPEN_EXISTING, 0, nullptr);
    } else {
      DuplicateHandle(GetCurrentProcess(), GetStdHandle(standard), GetCurrentProcess(), &theirs, 0, TRUE, DUPLICATE_SAME_ACCESS);
    }
  }
};

}  // namespace

Process::Process(const std::vector<std::string>& command, Stream in, Stream out, Stream err) : state_(new State) {
  static std::mutex mutex;  // handles of one child must not leak into another that starts at the same time
  const std::lock_guard<std::mutex> lock(mutex);
  const Pipe i(in, true, STD_INPUT_HANDLE), o(out, false, STD_OUTPUT_HANDLE), e(err, false, STD_ERROR_HANDLE);
  STARTUPINFOW start{};
  start.cb = sizeof(start), start.dwFlags = STARTF_USESTDHANDLES;
  start.hStdInput = i.theirs, start.hStdOutput = o.theirs, start.hStdError = e.theirs;
  PROCESS_INFORMATION info{};
  std::wstring line = command_line(command);
  const BOOL ok = CreateProcessW(nullptr, line.data(), nullptr, nullptr, TRUE, CREATE_NO_WINDOW | CREATE_SUSPENDED, nullptr, nullptr, &start, &info);
  for (const HANDLE h : {i.theirs, o.theirs, e.theirs})
    if (h) CloseHandle(h);
  state_->in = i.ours, state_->out = o.ours, state_->err = e.ours;
  if (!ok) {
    state_->alive = false;
    throw std::runtime_error("cannot start " + command[0]);
  }
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limit{};
  limit.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;  // also when this program crashes
  state_->id = CreateJobObjectW(nullptr, nullptr);
  SetInformationJobObject(state_->id, JobObjectExtendedLimitInformation, &limit, sizeof(limit));
  AssignProcessToJobObject(state_->id, info.hProcess);
  ResumeThread(info.hThread);
  CloseHandle(info.hThread);
  state_->process = info.hProcess;
  enter(state_->id);
}

#else

Process::Process(const std::vector<std::string>& command, Stream in, Stream out, Stream err) : state_(new State) {
  const std::lock_guard<std::mutex> lock(starting);
  posix_spawn_file_actions_t files;
  posix_spawn_file_actions_init(&files);
  std::array<End, 3> theirs{kNone, kNone, kNone};
  const std::array<Stream, 3> streams{in, out, err};
  const std::array<End*, 3> ours{&state_->in, &state_->out, &state_->err};
  for (int i = 0; i < 3; ++i) {
    if (streams[i] == kPipe) {
      std::array<int, 2> ends{};
      if (!make_pipe(ends)) throw std::runtime_error("cannot make a pipe");
      *ours[i] = ends[i ? 0 : 1], theirs[i] = ends[i ? 1 : 0];
      posix_spawn_file_actions_adddup2(&files, theirs[i], i);
    } else if (streams[i] == kClosed) {
      posix_spawn_file_actions_addopen(&files, i, "/dev/null", i ? O_WRONLY : O_RDONLY, 0);
    }
  }
  std::vector<char*> arguments;
  arguments.reserve(command.size() + 1);
  for (const std::string& a : command) arguments.push_back(const_cast<char*>(a.c_str()));
  arguments.push_back(nullptr);
  const int failed = ::posix_spawnp(&state_->id, arguments[0], &files, nullptr, arguments.data(), environ);
  posix_spawn_file_actions_destroy(&files);
  for (End& e : theirs) shut(e);
  if (failed) {
    state_->alive = false;
    throw std::runtime_error("cannot start " + command[0] + ": " + std::strerror(failed));
  }
  enter(state_->id);
}

#endif

Process::~Process() {
  stop();
  shut(state_->in), shut(state_->out), shut(state_->err);
}

size_t Process::read(void* data, size_t bytes) {
  size_t done = 0;
  while (done < bytes) {
    const size_t n = read_some(state_->out, static_cast<char*>(data) + done, bytes - done);
    if (!n) break;
    done += n;
  }
  return done;
}

bool Process::read_line(std::string& line) {
  for (;;) {
    const size_t end = state_->rest.find_first_of("\r\n");
    if (end != std::string::npos) {
      line = state_->rest.substr(0, end);
      state_->rest.erase(0, end + 1);
      if (!line.empty()) return true;
      continue;
    }
    std::array<char, 4096> data;
    const size_t n = read_some(state_->err, data.data(), data.size());
    if (!n) {
      line.swap(state_->rest);
      state_->rest.clear();
      return !line.empty();
    }
    state_->rest.append(data.data(), n);
  }
}

bool Process::write(const void* data, size_t bytes) {
  for (size_t done = 0; done < bytes;) {
#ifdef _WIN32
    DWORD n = 0;
    if (!WriteFile(state_->in, static_cast<const char*>(data) + done, static_cast<DWORD>(std::min<size_t>(bytes - done, 1 << 20)), &n, nullptr)) return false;
#else
    const ssize_t n = ::write(state_->in, static_cast<const char*>(data) + done, bytes - done);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) return false;
#endif
    done += static_cast<size_t>(n);
  }
  return true;
}

void Process::close_input() { shut(state_->in); }

int Process::wait() {
  if (!state_->alive) return state_->status;
#ifdef _WIN32
  WaitForSingleObject(state_->process, INFINITE);
  DWORD status = 1;
  GetExitCodeProcess(state_->process, &status);
  state_->status = static_cast<int>(status);
  leave(state_->id);
  CloseHandle(state_->process);
  CloseHandle(state_->id);
#else
  siginfo_t ended;
  while (::waitid(P_PID, static_cast<id_t>(state_->id), &ended, WEXITED | WNOWAIT) < 0 && errno == EINTR) {
  }
  leave(state_->id);  // before the system may give the number to another process
  int status = 0;
  ::waitpid(state_->id, &status, 0);
  state_->status = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
#endif
  state_->alive = false;
  return state_->status;
}

void Process::stop() {
  if (!state_->alive) return;
  end_process(state_->id);
  wait();
}

void Process::abandon() {
#ifdef _WIN32
  TerminateProcess(GetCurrentProcess(), 1);  // ExitProcess would wait for the locks of a driver that hangs
#endif
  std::_Exit(1);
}

void Process::stop_all() {
  for (const std::atomic<Id>& place : running)
    if (const Id id = place.load()) end_process(id);
}

Finished run(const std::vector<std::string>& command) {
  Process p(command, Process::kClosed, Process::kPipe, Process::kPipe);
  Finished f;
  std::thread errors([&] {
    for (std::string line; p.read_line(line);) f.err += line + '\n';
  });
  std::array<char, 4096> data;
  while (const size_t n = p.read(data.data(), data.size())) f.out.append(data.data(), n);
  errors.join();
  f.status = p.wait();
  return f;
}
