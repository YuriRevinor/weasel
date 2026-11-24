#pragma once
// Background HTTPS worker used by Lua scripts (e.g. cloud pinyin).
//
// A request is either a plain URL (GET; the reply body is returned as is) or
// "POST <url> [tag]\n<hex body>" (the body is sent as binary and the reply is
// returned hex encoded, since Rime properties are C strings). The result's
// `url` is the request's first line, which callers use as the cache key.
//
// Lua asks for a URL by setting the context property "weasel_http/request";
// RimeWithWeaselHandler hands it to this worker, which fetches it on its own
// thread over a reused WinHTTP session (keep-alive), so key processing never
// waits on the network. Finished responses are queued and `notify` is called
// so the server thread can deliver them back to Rime.
#include <windows.h>
#include <winhttp.h>

#include <condition_variable>
#include <deque>
#include <functional>
#include <mutex>
#include <string>
#include <thread>

#pragma comment(lib, "winhttp.lib")

namespace weasel {

class AsyncHttp {
 public:
  struct Result {
    DWORD ipc_id;
    std::string url;
    std::string body;  // empty on failure
  };

  explicit AsyncHttp(std::function<void()> notify)
      : m_notify(std::move(notify)), m_worker([this] { Run(); }) {}

  ~AsyncHttp() {
    {
      std::lock_guard<std::mutex> lock(m_mutex);
      m_stop = true;
    }
    m_cv.notify_all();
    if (m_worker.joinable())
      m_worker.join();  // a request in flight ends within its timeouts
    if (m_session)
      WinHttpCloseHandle(m_session);
  }

  // Queue a request. Only the latest pending request is kept: when typing
  // fast, stale inputs are dropped instead of piling up.
  void Request(DWORD ipc_id, const std::string& url) {
    {
      std::lock_guard<std::mutex> lock(m_mutex);
      if (url == m_in_flight || (m_has_pending && url == m_pending_url))
        return;
      m_pending_ipc = ipc_id;
      m_pending_url = url;
      m_has_pending = true;
    }
    m_cv.notify_all();
  }

  std::deque<Result> TakeResults() {
    std::lock_guard<std::mutex> lock(m_mutex);
    std::deque<Result> out;
    out.swap(m_results);
    return out;
  }

 private:
  void Run() {
    for (;;) {
      DWORD ipc_id;
      std::string url;
      {
        std::unique_lock<std::mutex> lock(m_mutex);
        m_cv.wait(lock, [this] { return m_stop || m_has_pending; });
        if (m_stop)
          return;
        ipc_id = m_pending_ipc;
        url = m_pending_url;
        m_has_pending = false;
        m_in_flight = url;
      }
      std::string key, body;
      if (url.compare(0, 5, "POST ") == 0) {
        size_t nl = url.find('\n');
        key = url.substr(0, nl);
        std::string data =
            nl == std::string::npos ? std::string() : HexDecode(url.substr(nl + 1));
        // "POST <url> <tag>": the tag only makes the cache key unique
        std::string post_url = key.substr(5, key.find(' ', 5) - 5);
        body = HexEncode(Fetch(post_url, L"POST", data));
      } else {
        key = url;
        body = Fetch(url, L"GET", std::string());
      }
      {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_in_flight.clear();
        if (m_stop)
          return;
        m_results.push_back({ipc_id, std::move(key), std::move(body)});
        while (m_results.size() > 8)
          m_results.pop_front();
      }
      if (m_notify)
        m_notify();
    }
  }

  bool EnsureSession() {
    if (m_session)
      return true;
    m_session = WinHttpOpen(L"Weasel", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
                            WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
    if (!m_session)  // before Windows 8.1
      m_session = WinHttpOpen(L"Weasel", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,
                              WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
    if (!m_session)
      return false;
    // resolve, connect, send, receive (ms)
    WinHttpSetTimeouts(m_session, 2000, 2000, 2000, 3000);
    return true;
  }

  std::string Fetch(const std::string& url_utf8,
                    const wchar_t* method,
                    const std::string& data) {
    if (!EnsureSession())
      return {};
    std::wstring url = Widen(url_utf8);
    URL_COMPONENTS uc = {sizeof(uc)};
    wchar_t host[256] = {0};
    wchar_t path[4096] = {0};
    uc.lpszHostName = host;
    uc.dwHostNameLength = ARRAYSIZE(host);
    uc.lpszUrlPath = path;
    uc.dwUrlPathLength = ARRAYSIZE(path);
    uc.dwExtraInfoLength = 1;  // ask for the query string pointer
    if (!WinHttpCrackUrl(url.c_str(), 0, 0, &uc))
      return {};
    if (uc.nScheme != INTERNET_SCHEME_HTTPS)
      return {};  // only https is allowed
    std::wstring object(uc.lpszUrlPath, uc.dwUrlPathLength);
    if (uc.lpszExtraInfo)
      object.append(uc.lpszExtraInfo, uc.dwExtraInfoLength);

    std::string body;
    HINTERNET conn = WinHttpConnect(m_session, host, uc.nPort, 0);
    HINTERNET req =
        conn ? WinHttpOpenRequest(conn, method, object.c_str(), NULL,
                                  WINHTTP_NO_REFERER,
                                  WINHTTP_DEFAULT_ACCEPT_TYPES,
                                  WINHTTP_FLAG_SECURE)
             : NULL;
    DWORD status = 0, size = sizeof(status);
    if (req &&
        WinHttpSendRequest(req, WINHTTP_NO_ADDITIONAL_HEADERS, 0,
                           data.empty() ? WINHTTP_NO_REQUEST_DATA
                                        : (LPVOID)data.data(),
                           (DWORD)data.size(), (DWORD)data.size(), 0) &&
        WinHttpReceiveResponse(req, NULL) &&
        WinHttpQueryHeaders(req,
                            WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                            WINHTTP_HEADER_NAME_BY_INDEX, &status, &size,
                            WINHTTP_NO_HEADER_INDEX) &&
        status == 200) {
      char buf[4096];
      DWORD read = 0;
      while (WinHttpReadData(req, buf, sizeof(buf), &read) && read > 0) {
        body.append(buf, read);
        if (body.size() > 64 * 1024) {  // guard against huge replies
          body.clear();
          break;
        }
      }
    }
    if (req)
      WinHttpCloseHandle(req);
    if (conn)
      WinHttpCloseHandle(conn);
    return body;
  }

  static std::string HexEncode(const std::string& s) {
    static const char digits[] = "0123456789abcdef";
    std::string out;
    out.reserve(s.size() * 2);
    for (unsigned char c : s) {
      out += digits[c >> 4];
      out += digits[c & 15];
    }
    return out;
  }

  static std::string HexDecode(const std::string& s) {
    auto val = [](char c) -> int {
      if (c >= '0' && c <= '9') return c - '0';
      if (c >= 'a' && c <= 'f') return c - 'a' + 10;
      if (c >= 'A' && c <= 'F') return c - 'A' + 10;
      return -1;
    };
    std::string out;
    for (size_t i = 0; i + 1 < s.size(); i += 2) {
      int hi = val(s[i]), lo = val(s[i + 1]);
      if (hi < 0 || lo < 0)
        break;
      out += (char)(hi * 16 + lo);
    }
    return out;
  }

  static std::wstring Widen(const std::string& s) {
    if (s.empty())
      return {};
    int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), NULL, 0);
    std::wstring w(n, L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), &w[0], n);
    return w;
  }

  std::function<void()> m_notify;
  HINTERNET m_session = NULL;  // used only by the worker (dtor after join)
  std::mutex m_mutex;
  std::condition_variable m_cv;
  bool m_stop = false;
  bool m_has_pending = false;
  DWORD m_pending_ipc = 0;
  std::string m_pending_url;
  std::string m_in_flight;
  std::deque<Result> m_results;
  std::thread m_worker;  // last: starts after the members above exist
};

}  // namespace weasel
