# 编译和安装

## 编译

用 Visual Studio（MSBuild）在仓库根目录执行：

```sh
MSBuild.exe weasel.sln -t:WeaselServer -t:WeaselTSF -p:Configuration=Release -p:Platform=x64 -m
MSBuild.exe weasel.sln -t:WeaselTSF -p:Configuration=Release -p:Platform=Win32 -m
```

产物在 `output/`：

| 文件 | 用途 |
|---|---|
| `WeaselServer.exe` | 服务端（后台 HTTP、样式读取） |
| `weaselx64.dll` | 64 位 TSF 客户端（刷新广播、竖条绘制） |
| `weasel.dll` | 32 位 TSF 客户端 |

## 替换已安装的小狼毫

以下假设安装在 `C:\Program Files\Rime\weasel-x.y.z`，请换成自己的安装目录。替换前先备份原文件。

1. 退出服务端：`WeaselServer.exe /q`，确认进程已退出。
2. 复制 `output\WeaselServer.exe` 到安装目录。
3. 用管理员权限把 `output\weaselx64.dll` 复制为 `C:\Windows\System32\weasel.dll`，把 `output\weasel.dll` 复制为 `C:\Windows\SysWOW64\weasel.dll`。文件被占用时，可以先把旧文件改名（如 `weasel.dll.old`）再复制。
4. 启动 `WeaselServer.exe`，再执行 `WeaselServer.exe /deploy` 重新部署。

已经打开的程序仍在用旧的 `weasel.dll`，重启这些程序后才会生效。

## 兼容性

- 只替换 `WeaselServer.exe` 时：后台请求可以用，但候选要等下一次按键才刷新，竖条设置也不会生效（因为两者都由客户端处理）。
- 只替换 `weasel.dll`、配旧版服务端：**没有测试过**。新客户端读样式时会多读末尾的三个字段，旧服务端不会发这三个字段。建议两者一起替换。
