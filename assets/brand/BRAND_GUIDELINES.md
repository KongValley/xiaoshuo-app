# 拾卷 · ShiJuan Reader — 品牌标志使用规范（Logo Guidelines）

> 本规范用于指导「拾卷 · ShiJuan Reader」在桌面端（Windows）、移动端（Android）、文档站点及衍生周边中的标志使用。

---

## 1. 品牌核心理念（Logo Concept）

- **标志名称**：印卷 S 门（Scroll Seal S）
- **核心概念**：两块互锁回旋的卷轴几何体在方寸朱砂印章中留白出一条等宽流动的 **S**（ShiJuan），将「拾卷印记」的朱砂印泥意象与首字母合二为一。
- **主文件位置**：[assets/brand/](file:///F:/workspace/xiaoshuo-app/assets/brand)
  - 纯图标主文件：`shijuan-symbol-color.svg`（朱砂标准版）· `shijuan-symbol-small.svg`（16–24 px 渠道加宽版）· `shijuan-symbol-dark.svg`（暗夜UI版）· `shijuan-symbol-black.svg` · `shijuan-symbol-white.svg`（反白防溢光版）
  - 组合标志：`shijuan-logo-horizontal-color.svg`（横版主组合）· `shijuan-logo-stacked-color.svg`（竖版组合）· `shijuan-wordmark-color.svg`（纯字标）
  - 图标容器：`shijuan-app-icon.svg`（朱砂印泥底应用图标）· `shijuan-emblem-paper.svg`（宣纸底应用内徽章）

> 注：所有交付 SVG 中的文字（「拾卷」与「SHIJUAN READER」）均已转换为纯矢量轮廓 `<path>`，不依赖系统字体，任何平台或矢量软件均可无损打开。

---

## 2. 安全间距与最小尺寸（Clear Space & Minimum Size）

- **安全间距（Clear Space）**：在标志四周保留不少于 **1 × `u`** 的净空区，其中 `u` = 标志内部负空间 `S` 通道的宽度（在 `256 × 256` 标准画布中为 `28` 单位，即主图形宽度的 `~1/7`）。净空区内不得放置其它文字、边框或徽章。
- **最小尺寸（Minimum Size）**：

| 版本 | 屏幕显示最小尺寸 | 印刷最小尺寸 | 说明 |
|---|---|---|---|
| 纯图标（Symbol） | `16 × 16 px` | `6 mm` | ≤ 24 px 场景（如 Windows `.ico` / 浏览器标签页）请使用加宽通道的 `-small` 版（32u 通道） |
| 竖版组合（Stacked） | 宽 `64 px` | 宽 `18 mm` | 适合启动页、正方形卡片与开源仓库封面 |
| 横版组合（Horizontal） | 宽 `110 px` | 宽 `28 mm` | ≤ 110 px 时请自动降级为纯图标 |

---

## 3. 色彩规范（Colour Palette）

### 主色与核心中性色

| 色彩名称 | HEX | RGB | CMYK（参考） | Pantone（近似） | 用途 |
|---|---|---|---|---|---|
| **朱砂红 · Seal Vermilion** | `#C1442D` | `193, 68, 45` | `14, 83, 89, 5` | `7620 C` | 主标志、应用图标底色、印章核心色 |
| **暖朱砂 · Night Vermilion** | `#D8644B` | `216, 100, 75` | —（仅屏幕） | — | 暗色模式（`#14110D`）UI 标志与印记 |
| **宣纸白 · Warm Paper** | `#FFF9EE` | `255, 249, 238` | `0, 2, 7, 0` | `Warm Gray 1 C / 纸白` | 浅色徽章底、朱砂图标上的反白图形 |
| **松烟墨 · Deep Ink** | `#262018` | `38, 32, 24` | `68, 69, 77, 74` | `Black 4 C` | 浅色背景下字标主文字 |
| **楮墨灰 · Muted Stone** | `#857763` | `133, 119, 99` | `46, 46, 59, 13` | `Warm Gray 8 C` | 副标 `SHIJUAN READER` 与辅助信息 |

### 色彩搭配规范（Approved Backgrounds）

- **浅色宣纸 / 纯白背景（`#FFF9EE` / `#F7F2E7` / `#FFFFFF`）**：使用彩色主版（朱砂标志 `#C1442D` + 松烟墨字标 `#262018`）或单色黑版。
- **朱砂红主色底（`#C1442D`）**：使用**反白防溢光版**（`#FFF9EE` 或 `#FFFFFF`，内部 `S` 通道略加宽至 `30u`、外框微缩 `2u` 以抵消暗底亮字的视觉膨胀 / Irradiation）。
- **暗夜模式背景（`#14110D` / `#1D1914`）**：使用 `*-dark.svg`（`#D8644B` + `#ECE2D2`）或纯白反白版。
- **照片或复杂纹理背景**：禁止裸放彩色线稿或低对比版本；应放置在纯色/微透底块或 `shijuan-app-icon` / `shijuan-emblem-paper` 容器中。

---

## 4. 字体规范（Typography & Licensing）

- **中文品牌字标**：「拾卷」源自软件内置的 **Modu Song（思源/Noto Serif SC 衍生子集）**，具备稳健的宋刻书卷感与极佳的印刷/屏幕锐度；应用界面内标题与诗意文案搭配 **Modu WenKai（霞鹜文楷 GB 衍生子集）**。
- **西文副标**：「SHIJUAN READER」使用 **Modu Hei（思源黑体 SC 衍生子集）** 大写宽字距（`letter-spacing` 约字号的 `22–25%`）形成“传统宋刻 + 现代几何”的反差平衡。
- **授权许可**：上述三款字体均基于 **SIL Open Font License 1.1（OFL）** 开源授权，允许用于商业与开源软件标识设计（完整许可文本见 [assets/fonts/OFL.txt](file:///F:/workspace/xiaoshuo-app/assets/fonts/OFL.txt)）。

---

## 5. 禁用事项（Don'ts）

- 禁止非等比拉伸、压扁或任意角度倾斜标志；
- 禁止使用未授权配色、给几何印章添加渐变、立体浮雕或模糊投影；
- 禁止自行重新打字拼写或改动横版/竖版锁定组合的相对比例与字距；
- 禁止把反白版以外的未防溢光版本直接缩放用于深色高对比背景；
- 禁止在未保留安全间距的情况下紧贴其他图形或文字。

---

## 6. 多端工程集成映射（App Integration）

| 目标位置 | 用途 |
|---|---|
| [lib/core/brand_logo.dart](file:///F:/workspace/xiaoshuo-app/lib/core/brand_logo.dart) | Flutter 原生矢量 `ShijuanLogoPainter` 与 `ShijuanBrandLockup`（支持 `emblem` 徽章与 `mark` 裸标两种模式及明暗模式） |
| [assets/images/shijuan_logo.png](file:///F:/workspace/xiaoshuo-app/assets/images/shijuan_logo.png) | 512 × 512 主应用徽标 PNG |
| `android/app/src/main/res/drawable-nodpi/ic_launcher_foreground.png` & `ic_launcher_background.xml` | Android Adaptive Icon（朱砂底 `#C1442D` + 宣纸白安全区图形） |
| `android/app/src/main/res/mipmap-*/ic_launcher.png` | Android 各 DPI 传统圆角桌面图标 |
| `android/app/src/main/res/drawable-nodpi/launch_logo.png` | Android 启动页居中标志 |
| `windows/runner/resources/app_icon.ico` | Windows 多尺寸图标（16/24/32 px 使用 32u 小尺寸防糊切版，48–256 px 使用标准切版） |
