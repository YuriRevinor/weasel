# 高亮竖条样式

`style/mark_text` 为空时，小狼毫在高亮候选左侧画一条竖条（颜色是配色里的 `hilited_mark_color`）。原来竖条的粗细按字号自动计算（至少 6px），长度占候选高度的 61.8%，并紧贴高亮框左边。这里加了三个可选设置，用来做类似 Windows 11 输入法的细竖条。

## 配置

`weasel.custom.yaml`：

```yaml
patch:
  "style/mark_text": ""
  "style/layout/mark_width": 3     # 竖条粗细（px），0 或不写为自动
  "style/layout/mark_height": 16   # 竖条长度（px），0 或不写为自动
  "style/layout/mark_offset": 5    # 竖条和高亮框左边的间距（px）
```

数值按 DPI 缩放。竖排文字布局下，宽和长的方向对调。

## 改动

- `include/WeaselIPCData.h`：`UIStyle` 新增 `mark_bar_width`、`mark_bar_height`、`mark_bar_offset`（默认 0）。三个字段加进 `operator!=`，并**追加在序列化末尾**：样式要从服务端传给各程序里的客户端，放在末尾可以让旧版客户端仍正确读出前面的字段。
- `RimeWithWeasel/RimeWithWeasel.cpp`：`LoadWeaselUIStyle` 读取 `style/layout/mark_width|mark_height|mark_offset`（取绝对值）。
- `WeaselUI/Layout.cpp`：三个值按 DPI 缩放。
- `WeaselUI/StandardLayout.cpp`：`_CalcMarkMetrics` 在设置了 `mark_bar_width` 时用它作为竖条粗细；为竖条预留的空间（`mark_gap`）加上 `mark_bar_offset`。
- `WeaselUI/VHorizontalLayout.cpp`：删掉重复的竖条尺寸计算，改为调用 `_CalcMarkMetrics(true)`，让新设置在这个布局里也生效。
- `WeaselUI/WeaselPanel.cpp`：画竖条时，有 `mark_bar_height` 就用它作为长度；按 `mark_bar_offset` 右移（竖排时下移）；圆角半径改用浮点，细竖条两端也是正圆。
