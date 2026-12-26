<p align="center">
  <img src="assets/logo.jpg" width="96" height="96" style="border-radius: 20px;" alt="RyeYomi Logo" />
</p>

<h1 align="center">RyeYomi</h1>

<p align="center">
  <strong>暖纸归档美学 × Venera 标准 JS 漫画源生态的 Android 漫画阅读器</strong>
</p>

<p align="center">
  <a href="https://github.com/RyeZhi/RyeYomi/releases/latest">
    <img alt="Release" src="https://img.shields.io/badge/Release-v1.0.5-191919?style=flat-square" />
  </a>
  <a href="CHANGELOG.md">
    <img alt="Changelog" src="https://img.shields.io/badge/Changelog-历史更新日志-5A554E?style=flat-square" />
  </a>
  <img alt="Platform" src="https://img.shields.io/badge/Platform-Android%20(arm64--v8a)-2B3A42?style=flat-square" />
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-3.x-3D5A80?style=flat-square" />
  <img alt="License" src="https://img.shields.io/badge/License-GPL--3.0-4A5859?style=flat-square" />
</p>

---

## 简介

**RyeYomi** 是一款专注于阅读质感与纯粹审美的开源 Android 漫画阅读器：
- **视觉与动效**：参考 `Wenku8_Flutter` 的整体审美设计、排版规范与交互动效，并复用其 3D 抽屉式立体书架组件——浅色暖纸 / 深色暖炭双主题、4 套克制调色盘、蓝图草纸网格背景、折纸三段式矢量图标与弹簧磨砂底栏。
- **扩展生态**：内嵌 QuickJS（`flutter_qjs`）运行时，兼容 `Venera` 标准 `.js` 漫画源协议，支持自定义漫画源脚本、仓库批量导入、单源专属设置与本地 `CBZ / ZIP` 漫画阅读。

> [!NOTE]
> 本项目仅作为开源阅读器客户端与本地/自定义脚本解析工具，**不提供、不托管也不推荐任何受版权保护的漫画内容**。下方展示截图均使用内置纯离线虚拟演示源（`RYEYOMI_SHOWCASE=true`）生成。

---

## 界面预览

<p align="center">
  <img src="docs/screenshots/01_discover_light.png" width="23%" alt="发现页（暖纸浅色）" />
  <img src="docs/screenshots/02_discover_dark_grid.png" width="23%" alt="三列网格（暖炭深色）" />
  <img src="docs/screenshots/03_shelf.png" width="23%" alt="个人书架（归档列表）" />
  <img src="docs/screenshots/04_reader_menu.png" width="23%" alt="阅读器与归档控制菜单" />
</p>

---

## 核心特性

### 视觉与交互
- **暖纸 / 深炭双主题 + 4 套调色盘**（经典水墨、青瓷茶绿、群青夜蓝、赭石陶土）
- **3D 抽屉式立体书架**：自定义 `RenderBox` 等距斜投影 + 零回弹磁吸物理，发现 / 书架 / 本地三页均支持独立开关与状态记忆（上限 20 本）
- **极简归档排版**：单列编辑列表（上限 10 本预览）与固定三列网格（上限 4 行预览），底部无缝融入「全部书籍」二级全量浏览页
- **全部书籍管理与多格式导出**：书架与本地页均支持自定义排序（长按拖拽调序）、置顶/取消置顶、批量重置进度、书架按源筛选，本地支持智能分组批量导出（漫画 `.zip / .cbz`、小说 `.epub / .txt / .md`，混选自动分组），以及带逐本勾选核对清单的批量清理确认
- **3D 实体翻书开书动效**：所有本地导入书籍（本地小说与本地导入漫画）均采用 GPU 预烘焙三段式物理翻书动效（转正放大 → 封面展示停顿 → 沿左书脊翻开），自动匹配当前全局明暗主题底色
- **防误触交互**：三页搜索支持返回键退出、切 Tab 自动退出与输入态外侧点击拦截；根界面双击返回键退至后台静默保活

### 漫画源引擎（Venera `.js` 兼容）
- 内置 QuickJS 运行时与 Web API Polyfill（`URL`、`URLSearchParams`、`TextEncoder`、`TextDecoder`、`compute()`、DOM `classList` / `tagName`）
- 完整支持 4 种发现页类型（`singlePageWithMultiPart` / `multiPartPage` / `multiPageComicList` / `mixed`）、完整分类目录与二级条件筛选
- 支持 URL 导入、本地 `.js` 文件导入、源码粘贴、索引仓库多选/全选/反选批量导入与 SemVer 版本更新检查
- 支持**漫画源长按拖拽排序**、**启动自动恢复上次使用的漫画源**与**单源专属设置页**（线路/域名/语言/自建服配置）
- 支持**单本与批量跨源换源**：并发匹配其他已装源并自动继承话数/页码进度与置顶排序位；批量换源提供核对清单与候选切换，未匹配书籍自动跳过并原样保留

### 阅读器与离线能力
- **条漫（从上至下）/ 日漫（从右至左）/ 普通（从左至右）** 三种模式
- **双指捏合（1.0×～4.0×）与双击平滑缩放（2.2×）**，缩放态自动锁定外层翻页/滚动避免手势冲突
- **条漫防跳页引擎**：每页真实尺寸缓存 + 上方视口同帧偏移锚定（scroll-anchoring）+ 精确到页的「继续阅读」恢复
- **归档主题阅读菜单**：屏幕方向、阅读方向、3 种页面缩放、开页位置、自动翻页（1–30s）、原生屏幕常亮、时钟/进度/原生电量、页面间隔、原生音量键翻页、挖孔屏无黑边全屏沉浸、原生硬件窗口亮度
- **离线下载 & 本地漫画 / 本地小说**：单队列串行 FIFO 下载、MD5 无碰撞目录、原子写盘、断网自动降级离线目录、本地 `CBZ / ZIP` 漫画导入与无损导出（`.zip / .cbz`）、**本地 `EPUB / TXT / MD` 小说导入导出与暖纸阅读器**（支持 4 套纸色与全局明暗/状态栏联动、字号/行距/段距/边距/首行缩进、自定义 `.ttf/.otf` 字体、上下滚动与单轨无缝跨章左右翻页、全书全局页码进度条、防误触辅助控制台（方案 A 临时自动滚动 + Android 原生多引擎/多音色 TTS 听书与定时关闭）、全文搜索、EPUB 插图全屏双击平滑缩放、无封面自动归档排版封面）、20 MB 封面 LRU 磁盘缓存与全局深度性能优化
- **全量数据备份与静默更新**：JSON 备份完整覆盖书架、已安装 `.js` 漫画源（含源码、排序、默认源与单源设置，不含 Cookie）、书签、历史、置顶/自定义排序与累计已读页数；内置 24 小时冷却的后台静默更新检测（离线无打扰，支持关于页手动检查）

---

## 从源码构建

### 环境要求
- Flutter `3.x`（Dart `>= 3.11`）
- JDK 17 + Android SDK（NDK `28.2.13676358`）

### 构建命令
```bash
# 获取依赖
flutter pub get

# 运行静态检查与单元测试
flutter analyze
flutter test

# 构建 Android arm64-v8a Release APK
flutter build apk --release --target-platform android-arm64

# 构建离线虚拟演示版（用于纯离线预览与截图，不含任何外部源地址）
flutter build apk --release --target-platform android-arm64 --dart-define=RYEYOMI_SHOWCASE=true
```

---

## 开源致谢

- [mikufoxxx/Wenku8_Flutter](https://github.com/mikufoxxx/Wenku8_Flutter) (GPL-3.0) — 整体审美设计、排版规范、折纸动效参考及 3D 立体书架组件来源
- [venera-app/venera](https://github.com/venera-app/venera) & `flutter_qjs` (GPL-3.0) — `.js` 漫画源协议规范与 `init.js` 运行时生态
- Flutter / Dio / Archive / PointyCastle 等优秀开源基础库

---

## 开源协议

本项目基于 **[GNU General Public License v3.0](LICENSE)** 协议开源。

<br />
<sub>* 注：应用本体默认不内置任何漫画源与仓库地址；如需自行体验标准索引格式或查找自用公开源索引，可按需前往 <a href="https://github.com/RyeZhi/RyeSources">RyeSources</a> 查看。</sub>
