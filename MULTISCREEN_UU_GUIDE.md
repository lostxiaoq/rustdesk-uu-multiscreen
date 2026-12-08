# RustDesk 类网易 UU 多屏对多屏定制版（`feat/uu-multiscreen`）

本分支基于官方 RustDesk `1.5.3`（tag `1.5.3`）开发，重点补齐 RustDesk 相比网易 UU 远程在「多屏对多屏」协作体验上的核心短板，并结合 macOS 原生桥接彻底解决多屏原生全屏黑屏/Space 锁死问题。

## 核心新增能力

1. **一键「多屏对多屏」铺满（Spread Across Monitors）**
   - 自动检测主控端全部本地物理显示器及空间坐标（左→中→右、上→下），与被控端多块屏幕按空间拓扑一一精准匹配。
   - 当前窗口优先原地复用，其余远端副屏自动拉起独立窗口并直接定位到对应的本地物理副屏，告别原版所有窗口挤在主屏正中央的痛点。
   - 当主控端仅 1 块屏幕时，自动降级为**无遮挡网格平铺**（3 屏采用左主 55% + 右上下双副屏 45% 的黄金对照布局）。
2. **macOS 原生「无边框铺满（Borderless Fill）」模式（默认推荐）**
   - 通过 `MainFlutterWindow.swift` 新增的 `getLocalScreens` / `setBorderlessScreenFill` / `restoreFromBorderlessFill` 原生桥接，直接按 Cocoa 精确工作区铺满目标物理屏，**不触发 macOS 原生 Space 全屏切换**。
   - 三块屏幕同时实时亮屏、鼠标丝滑跨屏移动、零黑屏、零 0.7 秒切换动画。
   - 同时保留并优化了「原生全屏（Native Fullscreen）」与「窗口平铺（Windowed Tile）」两种模式。
3. **类网易 UU 远程工具栏「多屏协同」面板**
   - 位置：远程会话顶部工具栏 → 显示器图标下拉菜单。
   - 顶部快捷操作栏：`一键多屏铺满`、`单屏网格平铺`、`一键收回全部副屏`。
   - 远端屏幕卡片列表：显示屏号、主屏标记、分辨率及当前是否已独立窗口展开；支持点击切屏、右上角「弹出独立窗口（智能投放至空闲副屏）」、以及自定义「远端屏 → 本地屏」映射指派。
   - **拓扑自适应记忆 & 连接自动展开**：按 `peerId + 本地显示器拓扑签名` 持久化保存映射与铺满方式（插拔副屏自动切换对应配置），支持勾选「连接此主机时自动展开多屏」。

## 改动文件清单

- `flutter/lib/desktop/widgets/multi_screen_coordinator.dart`：多屏拓扑排序、多屏对多屏规划器、网格平铺算法、空闲副屏选择器、偏好持久化模型（纯 Dart，零外部依赖）。
- `flutter/lib/desktop/widgets/multi_screen_panel.dart`：类网易 UU 风格多屏协同 UI 面板（中英双语自适应）。
- `flutter/macos/Runner/MainFlutterWindow.swift` & `flutter/lib/utils/platform_channel.dart`：macOS 原生多屏坐标探测与无边框铺满/恢复桥接。
- `flutter/lib/consts.dart`、`flutter/lib/common.dart`、`flutter/lib/utils/multi_window_manager.dart`、`flutter/lib/desktop/pages/desktop_home_page.dart`、`flutter/lib/desktop/pages/remote_tab_page.dart`：多窗口批量编排、跨窗定位、一键收回副屏与状态查询 IPC。
- `flutter/lib/desktop/widgets/remote_toolbar.dart` & `flutter/lib/desktop/pages/remote_page.dart`：工具栏面板嵌入、智能副屏弹出与连接后自动展开钩子。
- `flutter/test/multi_screen_coordinator_test.dart`：多屏规划、自定义映射、单屏平铺不重叠、空闲副屏挑选与 JSON 持久化单元测试。

## 打包构建方式

### 方式 A：GitHub Actions 云端一键打包（推荐，无需本机装 Xcode/vcpkg）

1. 在 GitHub 上将本分支推送到你的 Fork 仓库（例如 `lostxiaoq/rustdesk`）：
   ```bash
   git remote add myfork https://github.com/lostxiaoq/rustdesk.git
   git push -u myfork feat/uu-multiscreen
   ```
2. 打开仓库 Actions → 选择 **Full Flutter CI**（`.github/workflows/flutter-ci.yml`）→ 选择分支 `feat/uu-multiscreen` 点击 **Run workflow**，即可自动产出 **macOS arm64 `.dmg`** 与 **Windows `.exe`** 安装包。

### 方式 B：本机直接编译（需安装完整 Xcode.app）

本机安装 Xcode.app 并执行 `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer` 后，使用仓库自带的 `build.py`（配合本机 1.5.3 `liblibrustdesk.dylib` + `--skip-cargo` 或完整 Rust 构建）即可输出 `RustDesk.app`。
