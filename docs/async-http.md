# 服务端后台 HTTP

让 Rime 的 Lua 脚本可以发 HTTPS 请求而不阻塞按键处理。请求由 WeaselServer 在后台线程用 WinHTTP 发出，结果写回 Rime 上下文属性。

## 接口（Lua 一侧）

两个上下文属性：

| 属性 | 方向 | 内容 |
|---|---|---|
| `weasel_http/request` | Lua → 小狼毫 | 请求字符串，格式见下 |
| `weasel_http/response` | 小狼毫 → Lua | `"<键>\n<回复>"`，请求失败时回复为空 |

请求字符串有两种：

- **GET**：直接写 URL，如 `https://example.com/api?q=nihao`。回复原样返回。键就是这个 URL。
- **POST**：`"POST <url> [标记]\n<十六进制请求体>"`。请求体按二进制发送，回复按**十六进制**返回（Rime 属性是 C 字符串，放不下 `\0`）。键是第一行（含标记）；标记只用来让不同请求的键不同，不会发出去。

Lua 用法示意：

```lua
ctx:set_property("weasel_http/request", url)          -- 发请求
-- 监听结果
env.conn = ctx.property_update_notifier:connect(function(c, name)
  if name == "weasel_http/response" then
    local resp = c:get_property(name)                  -- "<键>\n<回复>"
    ...
  end
end)
```

## 实现

### `RimeWithWeasel/AsyncHttp.h`（新文件，仅头文件）

`weasel::AsyncHttp`：一个后台工作线程加一个复用的 WinHTTP 会话（keep-alive，连续请求不用重复握手）。

- `Request(ipc_id, request)`：只保留**最新**的一个待发请求。连续打字时旧编码的请求直接丢弃，不会排队；和正在发送或已在等待的请求相同则忽略。
- `TakeResults()`：取走已完成的结果（最多保留 8 条）。
- 每完成一个请求调用构造时传入的 `notify` 回调（见 [async-refresh.md](async-refresh.md)）。
- 安全限制：只允许 `https`；只接受 HTTP 200；回复超过 64KB 视为失败。
- 超时：解析 / 连接 / 发送 2 秒，接收 3 秒。
- 代理：优先 `WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY`（Win 8.1+），失败退回 `DEFAULT_PROXY`。
- 析构时设置停止标志并 join，进行中的请求最多在超时后结束。

### `RimeWithWeasel/RimeWithWeasel.cpp`

- `_CheckAsyncHttpRequest(ipc_id)`：在 `_UpdateUI` 开头调用（每次按键处理后都会走到）。读取并清空 `weasel_http/request`，第一次用到时才创建 `AsyncHttp`，然后交给它。
- `OnAsyncHttpDone()`：在服务端主线程上执行。把每个结果按 ipc 会话写进对应 Rime 会话的 `weasel_http/response`；如果结果属于当前活动会话且还在输入中，再通知客户端刷新。
- `Finalize()` 中释放 `AsyncHttp`。

### `include/RimeWithWeasel.h`

新增成员 `m_async_notify`、`m_async_http`，以及对 `RequestHandler` 两个新虚函数的覆盖（`SetAsyncNotifier`、`OnAsyncHttpDone`）。

## 线程

- 网络请求只在 `AsyncHttp` 的工作线程里做。
- 写 Rime 属性只在服务端窗口线程上做，并持有 `g_api_mutex`（和处理按键的管道线程互斥），见 [async-refresh.md](async-refresh.md)。
