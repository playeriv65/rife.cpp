#include "download.h"

#include <memory>
#include <vector>

#include "action.h"
#include "process.h"
#ifdef _WIN32
#include <windows.h>

#include <winhttp.h>

#include <cstdlib>
#endif

namespace {

std::vector<std::string> curl() {
#ifdef _WIN32
  char folder[MAX_PATH] = "";
  GetSystemDirectoryA(folder, MAX_PATH);
  std::vector<std::string> command = {std::string(folder) + "\\curl.exe", "--disable", "--ssl-revoke-best-effort"};
  // curl knows the proxy of the environment only, but people set that of Windows
  WINHTTP_CURRENT_USER_IE_PROXY_CONFIG set{};
  if (!std::getenv("HTTPS_PROXY") && !std::getenv("ALL_PROXY") && WinHttpGetIEProxyConfigForCurrentUser(&set)) {
    std::string proxy;  // "host:port", or "http=host:port;https=host:port"
    for (const wchar_t* c = set.lpszProxy; c && *c; ++c) proxy += static_cast<char>(*c);
    if (const size_t https = proxy.find("https="); https != std::string::npos)
      proxy = proxy.substr(https + 6);
    else if (proxy.find('=') != std::string::npos)
      proxy.clear();
    proxy = proxy.substr(0, proxy.find(';'));
    if (!proxy.empty()) command.insert(command.end(), {"--proxy", proxy});
    for (wchar_t* text : {set.lpszProxy, set.lpszProxyBypass, set.lpszAutoConfigUrl})
      if (text) GlobalFree(text);
  }
  return command;
#else
  return {"curl", "--disable"};
#endif
}

}  // namespace

void download(const std::string& address, const std::function<void(const char*, size_t)>& take) {
  std::vector<std::string> command = curl();
  // Gives up after half a minute in which nearly nothing arrives
  command.insert(command.end(), {"--silent", "--show-error", "--fail", "--location", "--proto-redir", "=https", "--connect-timeout", "20", "--speed-limit",
                                 "1000", "--speed-time", "30", "--url", address});
  std::unique_ptr<Process> process;
  try {
    process = std::make_unique<Process>(command, Process::kClosed, Process::kPipe, Process::kPipe);
  } catch (const std::exception& e) {
    throw Error("curl_missing", std::string(e.what()) + "; the program curl is needed for downloads", kNotRun);
  }
  std::vector<char> piece(1 << 16);
  while (const size_t n = process->read(piece.data(), piece.size())) take(piece.data(), n);
  std::string why;
  for (std::string line; process->read_line(line);) why += (why.empty() ? "" : "\n") + line;
  if (process->wait()) throw Error("no_connection", address + ": " + why);
}
