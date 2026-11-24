# 结果到达后自动刷新候选

后台请求完成时用户可能没有再按键。要让新候选立即出现，需要两步：服务端把结果交给 Rime，再让**前台程序里的输入法客户端**重新取一次候选。

为什么要通知客户端：候选窗是 TSF 客户端（`weasel.dll`，加载在每个程序里）自己画的，服务端只在客户端发请求时回送上下文。服务端单方面更新数据，客户端不会知道。

## 流程

```
AsyncHttp 工作线程 ──notify──▶ PostMessage(WM_WEASEL_ASYNC_HTTP_DONE) 到服务端窗口
服务端窗口线程：try_lock(g_api_mutex)
    ├─ 拿不到锁（正在处理按键）→ SetTimer 10ms 后重试
    └─ 拿到锁 → RimeWithWeaselHandler::OnAsyncHttpDone()
          ├─ set_property(weasel_http/response)  → Lua 监听到后刷新候选
          └─ 活动会话还在输入 → PostMessage(HWND_BROADCAST, WeaselAsyncRefresh)
前台程序里的 WeaselTSF 隐藏窗口收到广播
    └─ 有焦点且在输入中 → 向服务端发一个空操作请求，取回新上下文并重画
```

## 改动

### `include/WeaselIPC.h`

- `WM_WEASEL_ASYNC_HTTP_DONE`：工作线程通知服务端窗口的私有消息。
- `WeaselAsyncRefreshMessage()`：`RegisterWindowMessageW(L"WeaselAsyncRefresh_1.0")`，服务端广播给客户端用。
- `RequestHandler` 新增两个虚函数（默认空实现）：`SetAsyncNotifier(std::function<void()>)` 和 `OnAsyncHttpDone()`。

### `WeaselIPCServer/WeaselServerImpl.{h,cpp}`

- `Run()` 在启动管道线程之前调用 `SetAsyncNotifier`，回调内容是 `PostMessage(hwnd, WM_WEASEL_ASYNC_HTTP_DONE)`。
- `OnAsyncHttpDone` 用 `std::try_to_lock` 拿 `g_api_mutex`，拿不到就用定时器 `0x5745` 每 10ms 重试，不会让窗口线程卡在锁上。

### `WeaselTSF/WeaselTSF.{h,cpp}`

- `_InitAsyncWindow()`：在 `ActivateEx` 里创建一个隐藏的顶层窗口（`WS_POPUP`、`WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE`）。用顶层窗口是因为 message-only 窗口收不到广播。
- `_UninitAsyncWindow()`：在 `Deactivate` 里销毁。
- `_OnAsyncRefresh()`：只有在输入中、有编辑上下文、本线程有键盘焦点时才处理。它调用 `HighlightCandidateOnCurrentPage(0)`：Rime 刷新候选时已经把高亮重置到第一个，所以这是个空操作，作用只是取回新的上下文。然后调用 `_UpdateComposition` 重画。

## 已知问题

刷新会重置高亮和翻页，候选也会因插入新词而移位。如果用户正好在结果到达的那一刻按数字键或空格，选中的可能不是刚才看到的那个词。
