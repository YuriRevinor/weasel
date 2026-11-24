# 异步云拼音

基于 [后台 HTTP](async-http.md) 和 [自动刷新](async-refresh.md) 实现的云拼音：打字不卡，结果回来后自动出现在第 2 位，不用再按键。脚本在 [`examples/rime/lua/`](examples/rime/lua/)。

## 安装

1. 用本分支编译的 `WeaselServer.exe` 和 `weasel.dll`（见 [build-install.md](build-install.md)）。不需要 `simplehttp.dll`。
2. 把 `cloud_pinyin.lua`、`cloud_pinyin_filter.lua` 放进 Rime 用户文件夹的 `lua/`。还需要 [rxi/json.lua](https://github.com/rxi/json.lua)（MIT 许可），保存为 `lua/json.lua`。librime-cloud 里自带一份。
3. 在方案的 custom 文件里打补丁（以雾凇拼音 `rime_ice.custom.yaml` 为例）：

```yaml
patch:
  engine/translators/@next: lua_translator@*cloud_pinyin
  "engine/filters/@before 0": lua_filter@*cloud_pinyin_filter
  cloud_pinyin/provider: google      # google / baidu / sogou
```

4. 重新部署。

## 云源

| `provider` | 接口 | 说明 |
|---|---|---|
| `google` | `https://inputtools.google.com/request?itc=zh-t-i0-pinyin` | GET，返回 JSON，带拼音标注 |
| `baidu` | `https://olimenew.baidu.com/py` | GET，返回 JSON，带拼音。旧地址 `olime.baidu.com` 已停用。百度会纠错（例如把 kelao 当成 kekao），所以优先取拼音和输入对得上的结果 |
| `sogou` | `https://shouji.sogou.com/web_ime/mobile.php` | POST 二进制协议（走 [POST 十六进制格式](async-http.md)），返回 UTF-16LE 词表，不带拼音 |

必应没有可用接口：`api.bing.com/qsonhs.aspx` 返回的是搜索补全（如 xiezuo → "写作狗"），长句只返回网址；`cn.bing.com` 也只是跳转到国际版。

每个云源在脚本里实现三个函数：`request(input)` 生成请求，`input_of(key)` 从请求的键反推出编码，`parse(body, input)` 解析回复。新增云源只要加一项。

## 行为

- 编码至少 4 个字母、且只含 `a-z` 和 `'` 时才查云。
- 每个编码只取一个云候选，带注释 `☁`。结果缓存在 Lua 里（最多 500 条）；请求失败的编码 30 秒内不重试。
- 位置（`cloud_pinyin_filter.lua`）：
  - 云候选和第 1 个候选相同：不显示云候选。
  - 云候选和后面某个本地候选相同：把那个本地候选挪到第 2 位，丢掉云候选。本地词的拼音一定对，选中后也会被学习。
  - 否则云候选放在第 2 位。
  - 滤镜放在所有滤镜最前面，长词优先、去重等滤镜看到的已经是排好的顺序。这次没有云候选时直接放行，不预读。
- 学习：选中的云词如果有可靠的完整拼音，就用 librime-lua 的 `Memory:update_userdict` 写进方案的用户词库，以后作为本地词出现，正常调频。"可靠"指云端给的拼音和输入的编码完全一致。简拼输入、搜狗（不给拼音）、百度纠过错的结果都不学。

## 已知问题

- 结果到达时候选会刷新，高亮和翻页都回到初始状态，第 2 位之后的候选会往后移一位。结果到达那一刻按下的数字键，可能选中移位后的词。
- 打开搜狗或百度等国内服务时，请求会经过对应服务商。
