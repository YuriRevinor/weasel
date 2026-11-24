# 本分支的改动说明

这个 fork 在上游 [rime/weasel](https://github.com/rime/weasel) 的基础上加了下面几项功能。每项一篇文档：

| 文档 | 内容 | 涉及的源码 |
|---|---|---|
| [async-http.md](async-http.md) | 服务端后台 HTTP：Lua 脚本通过上下文属性发请求，不阻塞按键 | `RimeWithWeasel/AsyncHttp.h`、`RimeWithWeasel/RimeWithWeasel.cpp`、`include/RimeWithWeasel.h` |
| [async-refresh.md](async-refresh.md) | 结果到达后自动刷新候选：服务端通知 → 前台输入法客户端重新取候选 | `WeaselIPCServer/WeaselServerImpl.*`、`include/WeaselIPC.h`、`WeaselTSF/WeaselTSF.*` |
| [cloud-pinyin.md](cloud-pinyin.md) | 基于以上两项的异步云拼音（谷歌 / 百度 / 搜狗），附 Lua 脚本 | `docs/examples/rime/` |
| [mark-bar.md](mark-bar.md) | 高亮候选左侧竖条的宽度、长度、左间距可配置 | `include/WeaselIPCData.h`、`WeaselUI/*`、`RimeWithWeasel/RimeWithWeasel.cpp` |
| [build-install.md](build-install.md) | 编译和替换安装的步骤 | — |

设计上的几个约束：

- **不往程序目录加 DLL。** 原来的 librime-cloud 依赖 `simplehttp.dll`（同步请求，会卡输入）；这里改由 WeaselServer 自己用 WinHTTP 发请求。
- **不改 librime。** Lua 和小狼毫之间只通过 Rime 的上下文属性（context property）交换数据。
- **兼容旧客户端。** `UIStyle` 新增字段追加在序列化末尾，旧版 `weasel.dll` 仍能读到前面的字段。
