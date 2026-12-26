<p align="center"><img src="Assets/AppIcon.png" width="136" alt="黑猫伸爪推着一团金色毛线"></p>
<h1 align="center">猫猫光标（Rust + GPUIkit 原生版）</h1>
<p align="center">一只住在 Windows 系统托盘 / macOS 菜单栏里的桌面宠物，追着鼠标跑、拍爪、滚毛线球，纯 Rust 原生高刷渲染。</p>
<p align="center"><a href="#特性亮点">特性亮点</a> · <a href="#和宠物互动">和宠物互动</a> · <a href="#从源码构建">从源码构建</a> · <a href="LICENSE">MIT 许可</a></p>

移动鼠标，小动物会追着红点走，离得远了就跑起来；停一会儿，它会坐下、趴下，最后打盹睡着。**红点中心（或系统原指针）就是实际点击位置**，全透明窗口支持完整的底层鼠标穿透，无需等宠物追上来。

> 本项目基于开源项目 [SpaceX-Vision/CatCursor](https://github.com/SpaceX-Vision/CatCursor) 使用 **Rust + GPUIkit + tiny-skia + 原生 Win32 API** 完整重写为 Windows 单文件原生应用，无需 WebView2 与 .NET 运行时，并解锁了全部 7 只隐藏宠物与原生设置中心。
>
> **macOS 版**：同一套 Rust 动画 / 渲染内核（`core` + `render`，tiny-skia 软件光栅化）通过 C ABI 静态库接入 Swift 原生外壳（AppKit 透明覆盖窗口 + SwiftUI 设置中心），无需 WebView，7 只宠物与全部新功能与 Windows 版一致。详见[macOS 版说明](#macos-版)。

## 特性亮点

- **零依赖单文件分发**：编译产物为单个 `CatCursor.exe`，告别 WebView2 和 .NET 运行时，双击即用。
- **最高 144 Hz 满帧高刷**：基于 GPUIkit GPU 合成与局部裁剪增量上传，配合 `tiny-skia` 矢量抗锯齿渲染，丝滑跟手、CPU 占用低。
- **7 只可爱宠物随心切换**：黑猫、橘猫、小棕狗、巴哥犬、腊肠犬、小仓鼠、小灰兔，各自拥有专属造型、动作姿态与气泡叫声（`MEOW` / `WOOF` / `ARF` / `SQUEAK` / `THUMP`）。
- **暖萌极简设置中心**：内置居中实时互动舞台与 9 组动作演示按钮，支持一键切换宠物、尺寸、跟随距离与系统开关。
- **贴心桌面体验**：
  - **三档跟随距离**（紧贴 / 适中 / 较远），拍爪或抓毛线球时自动微微凑近，日常办公不遮挡视野。
  - **保留系统原指针模式**：可选择不替换为红色激光点，让小动物直接追随系统原箭头。
  - **全屏应用 / 游戏自动暂停**：检测到独占全屏、无边框全屏游戏或演示模式时自动静默暂停并恢复系统指针，退出全屏后自动恢复。
  - **系统托盘分级菜单**：支持在系统托盘快速切换宠物、尺寸、距离，双击托盘图标即可暂停或恢复。

## 和宠物互动

| 操作 | 效果 |
| --- | --- |
| 移动鼠标 | 小动物跟随行走或奔跑，静止一段时间后依次坐下、趴下、进入睡眠 |
| 单击左键 / 右键 / 中键 | 对应伸出左爪、右爪或双爪拍击 |
| 按住左键拖动 | 触发毛线球互动，宠物抱着毛线球移动；松手后毛线球惯性滚出并淡出 |
| 滚动鼠标滚轮 | 宠物顺着滚动方向原地翻滚 |
| 按下音量+ / 音量-（或静音） | 触发大声 / 轻声叫唤并弹出对应动物的气泡文字 |
| 轻晃鼠标 | 宠物开心转圈撒娇（呼噜） |
| 快速猛晃鼠标 | 宠物转晕倒地，随后晃晃脑袋爬起来 |
| 双击系统托盘图标 | 快速暂停 / 恢复桌面宠物 |

## 系统要求与使用说明

- **运行环境**：Windows 10（2004 及以上）或 Windows 11（x64）；macOS 14 及以上（Apple 芯片，见 [macOS 版](#macos-版)）。
- **启动方式**：直接运行 `CatCursor.exe` 即可驻留在任务栏右下角系统托盘；左键点击托盘图标（或右键菜单选择「打开设置中心…」）可打开设置窗口。
- **配置存储**：所有用户偏好保存在 `%LOCALAPPDATA%\CatCursor\config.toml`，完全离线运行，不收集也不上传任何鼠标轨迹或数据。

### 恢复系统指针

关闭桌面宠物、触发全屏自动暂停或退出程序时，系统指针会自动恢复。此外程序启动时会伴随一个轻量守护进程（`--guard`），在主进程意外终止时自动还原系统指针。

若因极端情况两个进程同时被强制结束导致红点残留，可通过以下任一方式一键恢复：

1. 在程序目录打开终端执行：
   ```powershell
   .\CatCursor.exe --restore
   ```
2. 或按 `Win + R` 输入 `main.cpl`，在「指针」选项卡中重新应用当前指针方案。

## macOS 版

macOS 版与 Windows 版共享同一份 `src/core`、`src/render` 内核（纯 Rust + tiny-skia，无任何平台依赖），只是换了一层平台外壳：

- `src/macos.rs`：平台无关的 `Engine`（把输入喂给 `CatController` / `YarnSim`，渲染并裁剪宠物与毛线球贴图）以及 `cc_engine_*` C 接口；
- `macos/`：Swift 原生外壳（透明覆盖窗口、红色激光点、全局鼠标 / 滚轮 / 媒体键监听、光标隐藏策略、菜单栏菜单、SwiftUI 设置中心与实时预览舞台）；
- `build-macos.sh`：一条命令构建 `dist/猫猫光标.app` 与 `dist/CatCursor-macOS-<arch>.zip`。

macOS 版同样拥有：7 只宠物与各自气泡叫声、设置中心（实时舞台 + 9 个动作演示 + 宠物 / 尺寸 / 距离 / 开关）、三档跟随距离、保留系统原指针模式、全屏游戏/视频自动暂停、滚轮翻滚、晃动呼噜 / 猛晃晕倒，以及 **开机自动启动**（基于 `SMAppService` 注册为系统登录项，可在菜单栏或设置中心开关）。

### 使用

1. 运行 `dist/猫猫光标.app`，菜单栏会出现一只小猫图标（不占 Dock）。
2. 点击图标：暂停 / 恢复、宠物（7 只）、尺寸、距离、「保留原指针」「全屏自动暂停」「开机自动启动」开关、「打开设置中心…」（⌘,）、退出（⌘Q）。
3. 「打开设置中心…」会打开与 Windows 版同款的暖色设置面板：上方是实时舞台，9 个按钮演示 拍爪 / 毛线球 / 翻滚 / 轻叫 / 大叫 / 呼噜 / 晕倒 / 打盹 / 发呆；下方选择宠物、尺寸、距离与桌面开关（启用桌面宠物、保留原指针、全屏自动暂停、开机自动启动）。
   开机自动启动通过系统登录项（`SMAppService.mainApp`）实现，开关状态以系统为准；若系统要求在「系统设置 → 通用 → 登录项」中允许，界面会给出提示。
4. 交互与 Windows 版一致：单击 / 右键 / 中键拍爪，按住左键拖动毛线球，滚轮翻滚，轻晃鼠标呼噜转圈，快速猛晃晕倒；按下音量 + / 音量 -（或静音）触发大声 / 轻声叫唤（媒体键监听需要「系统设置 → 隐私与安全性 → 辅助功能」授权，未授权时其余功能不受影响）。
5. 进入控制中心「编辑控制」、调度中心或锁屏等系统界面时，系统会隐藏所有第三方窗口，此时自动恢复系统指针以便操作，退出后自动切回；独占全屏的应用 / 游戏 / 视频会自动暂停并恢复系统指针，退出全屏后自动恢复。

偏好保存在 `UserDefaults`（`io.github.catcursor.macos`）。本地构建为临时签名、未公证，首次打开若被拦截可在「系统设置 → 隐私与安全性」中放行。

### 从源码构建（macOS）

需要 macOS 14+、Xcode 命令行工具（`swiftc`）以及 Rust 工具链（`rustup`，版本由 `rust-toolchain.toml` 锁定）：

```sh
./build-macos.sh
open "dist/猫猫光标.app"
```

脚本先执行 `cargo build --release --lib` 生成静态库 `target/release/libcat_cursor.a`，再用 `swiftc` 编译 `macos/*.swift` 并链接该库，最后打包并临时签名。

在 macOS 上也可以直接跑核心与渲染测试（校验 7 只动物绘制与全部 16 段动作）：

```sh
cargo test --test core_and_render
```

## 从源码构建

### Windows 环境准备

- Windows x64 + MSVC 工具链（Visual Studio Build Tools / C++ 桌面开发组件）
- Rust 工具链：仓库已通过 [rust-toolchain.toml](rust-toolchain.toml) 锁定为 `1.101.0`（Rustup 会自动切换）

### 编译与打包

直接编译 Release 可执行文件：

```powershell
cargo build --release --bin CatCursor
```

或运行打包脚本，自动构建并生成 `dist/CatCursor-Windows-x64.zip` 及其 SHA-256 校验值：

```powershell
.\build.ps1
```

### 测试与自检

运行核心动画、物理与渲染单元测试：

```powershell
cargo test --test core_and_render
```

退出正在运行的实例后，可运行内置自检与高刷压测（不会修改系统指针，结束后自动退出）：

```powershell
# 透明穿透与热区自检（日志输出到 %LOCALAPPDATA%\CatCursor\test.log）
(Start-Process .\target\release\CatCursor.exe -ArgumentList '--self-test' -Wait -PassThru).ExitCode

# 模拟拖拽帧率基准测试
.\target\release\CatCursor.exe --benchmark-drag
```

## 项目结构

```text
.
├── Assets/                  # 应用与托盘图标（AppIcon.png / AppIcon.ico）
├── src/
│   ├── core/                # 纯 Rust 动画内核（骨架、姿态、16 段动作、7 种动物、毛线球物理、状态机）
│   ├── render/              # tiny-skia 矢量 2D 渲染器与 7 种宠物绘制（含局部裁剪上传）
│   ├── platform/            # Win32 底层适配（全局鼠标/音量键钩子、透明穿透、指针切换与守护、全屏检测、托盘）
│   ├── ui/                  # GPUIkit 透明覆盖层与极简设置中心窗口
│   ├── macos.rs             # macOS 用的引擎编排 + C ABI（复用 core/render）
│   ├── config.rs            # TOML 配置持久化
│   └── main.rs              # Windows 程序入口与 CLI 模式（--restore / --guard / --self-test / --benchmark-drag）
├── macos/                   # macOS 原生外壳（Swift：覆盖层、菜单栏、设置中心、C 头文件）
├── tests/                   # 核心与渲染集成测试
├── build.rs                 # Windows 图标资源嵌入
├── build.ps1                # Windows Release 构建与 zip 打包脚本
├── build-macos.sh           # macOS 构建、签名与 zip 打包脚本
└── rust-toolchain.toml      # Rust 工具链版本锁定
```

## 致谢与许可

- 原创意、角色设计与动作原型来自 [SpaceX-Vision/CatCursor](https://github.com/SpaceX-Vision/CatCursor)。
- 本项目遵循 [MIT License](LICENSE) 开源许可。
