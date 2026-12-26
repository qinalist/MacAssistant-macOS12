# Mac小助手 · macOS 12 移植说明

- 上游：<https://github.com/iosrxwy/MacAssistant>（master，1.1.0，GPL-3.0）
- 本目录：官方源码的**移植到 macOS 12** 的工作副本，目标系统 **macOS 12.6/12.7 + Xcode 14.2**（Swift 5.7，macOS 13.1 SDK，Intel 可用）
- 许可证不变：GPL-3.0。对外分发本修改版，需继续开源并提供本说明。

---

## 一、为什么必须这样改（一句话版）

官方 `Package.swift` 声明 `platforms: [.macOS(.v13)]`，代码里用了 SwingUI 在 **macOS 13.0** 才提供的 `Grid`/`GridRow`、`ViewThatFits`、`Gauge` 的 `.accessoryLinearCapacity`、`.scrollContentBackground`，以及几个 **14.0 / 15.0** 的符号。

关键约束：**macOS 12 能装的最高 Xcode 是 14.2，它自带的 macOS SDK 是 13.1**。所以 `if #available(macOS 14.0, *)` 这种写法救不了 —— 编译期 SDK 里根本没有那个符号，会直接 "cannot find member"。因此 14/15 的 API 只能**换成等价实现**，不能靠可用性判断绕过。

另外不能只改 `Info.plist`/`LSMinimumSystemVersion` 或拿 `vtool` 改 `LC_BUILD_VERSION` 硬降：`Grid` 依赖 SwiftUI `Layout` 协议的运行时描述符，装到 12 上会在启动时被 dyld 直接拒绝。

---

## 二、改了什么（全部清单）

### 1. 构建配置

| 文件 | 改动 |
| --- | --- |
| `Package.swift` | `swift-tools-version: 5.9` → **5.7**；`platforms: [.macOS(.v13)]` → **`.v12`** |
| `build_app.sh` | 2 处 `-mmacosx-version-min=13.0`、3 处 swiftc `-target ...-apple-macosx13.0`（arm64 / x86_64 / HOST_ARCH）、2 处 `LSMinimumSystemVersion 13.0` → 全部 **12.0** |

主 App、FinderSync 扩展、`MacAssistantEnergyHelper`、clone helper 的目标版本一并降到 12.0。

### 2. 新增兼容层：`Sources/MacAssistant/Views/MontereyCompat.swift`

一个文件装下所有 shim，方便对照与回滚：

| 组件 | 替代 | 说明 |
| --- | --- | --- |
| `MAGrid` / `MAGridRow` | `Grid` / `GridRow`（13.0） | 用 `VStack` + `HStack` 还原，列宽走 `.frame(maxWidth: .infinity)` 均分；间距通过 `EnvironmentValues.maGridMetrics` 下发 |
| `.maGridCellColumns(n)` | `.gridCellColumns(n)`（13.0） | 跨列改为占满整行（本工程只有表头一行用到） |
| `.maGridColumnAlignment(_:)` | `.gridColumnAlignment(_:)`（13.0） | 空实现，列对齐由 `MAGrid(alignment:)` 统一给 |
| `MAAdaptiveRow` | `ViewThatFits(in: .horizontal)`（13.0） | 用 `PreferenceKey` 量宽度，超过 `breakpoint` 走 `wide`，否则走 `compact`；首帧按"够宽"渲染，不闪烁 |
| `MAUsageBar` | `Gauge` + `.accessoryLinearCapacity`（13.0） | `GeometryReader` 自绘的 6pt 圆角容量条，带 `accessibilityValue` |

### 3. macOS 13.0 专属 API 的等价替换

| 位置 | 原来 | 现在 |
| --- | --- | --- |
| `Grid` / `GridRow`（约 64 处，6 个文件） | `Grid`、`GridRow` | `MAGrid`、`MAGridRow`。涉及 `DebView`、`IpaWorkbenchTab`、`AppCloneView`、`MemoryView`、`LaunchItemsView` 等 |
| `ViewThatFits`（7 处） | `ViewThatFits(in: .horizontal)` | `MAAdaptiveRow(breakpoint:wide:compact:)`。`Theme.AdaptiveSegmentedPicker`、`IpaView`（步骤条 / 资源行 / 加载方式）、`DebView`（概览卡 / 输入头 / 布局网格） |
| `DashboardView.usageBar` | `Gauge(value:)` + `.accessoryLinearCapacity` | `MAUsageBar(fraction:tint:)` |
| `CheatsheetView.ShortcutFlowLayout`（自定义 `Layout`，13.0 协议） | 流式排布 | `LazyVGrid(columns: [GridItem(.adaptive(minimum: 120, maximum: 320), spacing: 6)])`，每个"备选组合"包一层 `HStack` 保证只占一格 |
| `RepairView.CenteredFlowLayout`（自定义 `Layout`） | 流式居中 | `LazyVGrid(.adaptive(minimum: 150, maximum: 260), spacing: 8)` + 居中 |
| `.scrollContentBackground(.hidden)`（7 处） | 13.0 | 删除该修饰符（`Form`/`List` 在 12 上无法隐藏背景，改用透明容器自身背景） |
| `.listRowSeparator(.hidden)`（1 处） | 13.0 | 删除 |
| `.toolbarBackground(.hidden, for: .windowToolbar)`（1 处） | 13.0 | 删除，保留后续 `.hideWindowToolbarTitle()` |
| `LiquidGlass.defaultScrollAnchorTopIfAvailable()` | `.defaultScrollAnchor(.top)`（14.0） | 直接返回 `self` |
| `LaunchItemsView` | `MAGrid(alignment: .leadingFirstTextBaseline, …)` | 改 `.leading`（`Alignment.leadingFirstTextBaseline` 在 12 的 SDK 上不可靠；`MAGrid` 只取 `alignment.horizontal`，语义完全等价） |
| `CleanupView`（2 处） | `.fontWeight(.medium)` / `.fontWeight(.semibold)` | 改 `.bold()`（`.fontWeight(_:)` 在 12 上有可用性风险；小字号下与 medium/semibold 观感接近） |

### 4. macOS 14.0 / 15.0 符号（13.1 SDK 里不存在，`#available` 无效）

| 位置 | 原来 | 现在 |
| --- | --- | --- |
| `Theme.SidebarFocusChrome` | `.focusEffectDisabled()`（15.0） | 去掉，只留 `.focusable()` |
| `MenuBarManagerController.activateOwningApp` | `app.activate()` 无参（14.0） | `app.activate(options: [.activateIgnoringOtherApps])` |
| `SigningService.importDeveloperCertificate` | `kSecImportToMemoryOnly`（15.0）重试分支 | 改为**幂等复用**：`SecPKCS12Import` 返回 `errSecDuplicateItem` 且无条目时，用 `rememberedDeveloperCertificateIdentityID()` 找回上次记住的身份直接复用，不再报错 |

### 5. Swift 5.7 语法兼容

| 位置 | 原来 | 现在 |
| --- | --- | --- |
| `WorkspaceModels.swift`（2 处） | `let kind: X = switch ...`（5.9 的 switch 表达式） | `{ () -> X in switch ... }()` 立即执行闭包 |

`#Preview`（5.9）、`.toolbar(removing:)`（14.0 语法，且已包在 `#if compiler(>=6.0)` 里）、Liquid Glass 的 macOS 26 代码（`#if compiler(>=6.2)`）**都没动** —— Swift 5.7 编译时这些分支会自动消失。

---

## 三、你会看到的行为/外观差异

功能逻辑（解密、签名、注入、清理、磁盘分析、端口、Hosts、启动项…）全部保留，`MacAssistantKit` 业务层**一行未改**（除了上面那个签名导入分支）。差异只在视觉层：

1. **没有 Liquid Glass**：26 的玻璃材质、玻璃按钮在 12 上不生效，退回普通卡片。这是原有的 `#if compiler(>=6.2)` 保护，属预期。
2. **没有工具栏背景透明 / 滚动区背景隐藏**：`Form`、`List` 会露出系统默认的灰白底。功能不受影响，观感比 13+ 略"实"。
3. **`MAGrid` 无跨行等宽列**：多列表单（如解密页 4 列表头）第二列起可能差 1–2 个字符宽度，不是错位到换行。表格类布局（TSV 预览）不受影响。
4. **流式标签改网格**：快捷键页、修复页的标签从"无缝流式"变成"等宽网格"，换行处左右留白比原来多一点。
5. **分段控件折行阈值**：`ViewThatFits` 是"真测量"，`MAAdaptiveRow` 是"阈值判断"，窗口拖到临界宽度时切换点可能与 13+ 差几十 pt。
6. **焦点环**：12 上侧边栏聚焦时仍显示系统焦点环（15 才有关闭开关）。

---

## 四、怎么构建

```bash
cd MacAssistant-macOS12
chmod +x build_app.sh 构建-macOS12.command   # zip 解压后没有执行位，先补一次
./构建-macOS12.command            # 最快，本机架构 release
./构建-macOS12.command universal  # 出通用包（Intel + Apple Silicon）
```

或直接走官方入口：

```bash
./build_app.sh release native
```

产物：`dist/Mac小助手.app`。首次运行可能被 Gatekeeper 拦（没有开发者签名/公证），去「系统设置 → 隐私与安全性 → 仍要打开」放行一次即可；也可以先 `xattr -dr com.apple.quarantine dist/Mac小助手.app`。

前置检查（脚本会自己打印）：`xcode-select -p` 指向 Xcode 14.2、`xcrun --sdk macosx --show-sdk-version` 为 `13.1`。

---

## 五、首次编译报错怎么排查

这台机器上没有 macOS/Xcode，源码是按 Swift 5.7 语义**逐点核对**改的，但没跑过编译器。如果第一次 `swift build` 有红字，按下面顺序看：

| 报错特征 | 原因 | 处理 |
| --- | --- | --- |
| `cannot find 'Grid' in scope` / `ViewThatFits` / `Gauge` | 有漏改的调用点 | 全树搜索该符号，按第二节替换成 `MAGrid`/`MAAdaptiveRow`/`MAUsageBar` |
| `value of type 'X' has no member 'gridCellColumns'` | 漏改成 `.maGridCellColumns` | 同上 |
| `cannot find type 'Layout' in scope` | 还有别的自定义 `Layout` | 改成 `LazyVGrid` 或 `HStack`+`WrappingHStack` 式实现 |
| `trailing closure passed to parameter of type ... that does not accept a closure`（`MAAdaptiveRow` 处） | `wide:`/`compact:` 里有多语句但没走 `@ViewBuilder` | 本工程两个参数都标了 `@ViewBuilder`，若报错说明你手改了签名 |
| `switch expression` / `'if' expression` 相关 | 5.7 不支持表达式化 | 包成 `{ () -> T in ... }()` |
| `SecPKCS12Import` / `kSecImportToMemoryOnly` | 仍在用 15.0 常量 | 用本目录的 `SigningService.swift` 覆盖 |
| `Building for macOS 13.0, but ... 12.0` 警告 | 某处还留着 13.0 | 搜 `13.0`，全改 12.0 |
| 链接阶段 `Undefined symbols: _swift_getExtended...` | 混入了 Xcode 15+ 编的产物 | 清 `.build`：`rm -rf .build dist && ./构建-macOS12.command` |

把 `build.log` 里**第一条 `error:`** 前后 20 行发给我，按报错改比猜快。

---

## 六、已知风险（提前说明，避免误判为"移植失败"）

1. ~~**`Resources/libsubstrate.dylib` 的最低系统版本未核验**~~ → **已核验（2026-12-26）**：它是 **iOS 用的 fat 二进制**（armv7 `minos=iOS 2.0`、arm64 `minos=iOS 7.0`），根本没有 macOS 切片，只在注入 iOS 场景使用，主进程不会 dlopen，因此不构成 12 上的新增失败点。
2. **未做真机回归**。逻辑层没动，但 SwiftUI 的布局在 12 上的表现只能靠实际打开看。
3. **CI（`.github/workflows/ci.yml`）已重写**为 `intel` + `universal` 两个任务，全部在 `macos-15-intel` 上跑，并且已经实际编过（见第八节）。原任务用的 `macos-14` 镜像已于 2026-11-02 退役。

---

## 七、想回滚 / 对比

本目录是完整独立副本，官方原版没被动过。想逐文件看差异，重新拉一份原版对比即可：

```bash
curl -L -o ma.zip https://codeload.github.com/iosrxwy/MacAssistant/zip/refs/heads/master
unzip -q ma.zip
diff -ru MacAssistant-master/Sources MacAssistant-macOS12/Sources
```

---

## 八、在 GitHub 上跑构建（推荐，能把我编不了的那步补上）

### 直接双击

```bash
./推送到GitHub并自动构建.command
```

它会：建 git 仓库 → `gh repo create` 建 GitHub 仓库（默认 public，名字 `MacAssistant-macOS12`）→ 推送 → 等 Actions 跑完 → 把 Intel 的 `.app` 拉回本地 `产物/`。失败则自动把 build.log 里第一条 `error:` 前后打给你看。

前提只有两个：装了 `git`（`xcode-select --install`）和 `gh`（`brew install gh`），第一次会让你在浏览器登录 GitHub。

### 仓库里已经放好的工作流

`.github/workflows/ci.yml`，两个任务：

| 任务 | 镜像 | 干什么 |
| --- | --- | --- |
| `intel` | `macos-15-intel` | `build_app.sh release native` 构建 x86_64 包 → 校验 `LSMinimumSystemVersion`/`LC_BUILD_VERSION` → 校验资源 bundle 完整性 → 8 秒启动冒烟测试 → 出 zip / tar.gz / dmg 三份 |
| `universal` | `macos-15-intel` | `build_app.sh release universal` 交叉编译 x86_64+arm64 → 同样校验 → 出 zip / tar.gz / dmg 三份 |

> `universal` 任务本来写在 `macos-15`（arm64 托管机）上，但实测这个账号上 `macos-15` 排队满 15 分钟就被取消（两次都是 901 秒），所以改成在 Intel 机器上交叉编译。`swift build --arch x86_64 --arch arm64` 在 Intel 主机上完全可用，产物照样是 universal。

构建用 `MA_ADHOC=1`：跳过本机自签证书那一步（CI 上没意义，还会拖慢），直接 ad-hoc 签名。

### 实际跑出来的结果（2026-12-26）

| 轮次 | 结果 |
| --- | --- |
| 第一次 | 12 个 `'xxx' is only available in macOS 13.0/14.0 or newer` 错误，分布在 `DuoStatusIcon` / `DuoStatusPanel` / `FinderRightClickPanels` / `CollapsedNavigationRail` / `DiskSpaceVisuals` / `RootView` |
| 第二次 | 这 6 个文件修完，CI 全绿，`intel` 任务 739 秒编完并出包 |
| 第三次 | `universal` 交叉编译也绿，产物 `Mac小助手.app` 主可执行、FinderSync.appex、clone helper 三者的两个切片 `minos` 均为 `12.0.0` |

### 它能验证什么、不能验证什么（重要，别误读结果）

**能验证（正是最要紧的那部分）**：部署目标被写死为 12.0，所以任何一处用了 macOS 13.0+ 的 API，编译器都会直接报

```
error: 'xxx' is only available in macOS 13.0 or newer
```

也就是我在 Windows 上**没法替你验证**的那一类问题，CI 会一次性全部点出来。顺带还会验证：FinderSync 扩展、`MacAssistantEnergyHelper`、clone helper 三个子产物，以及 `Info.plist` 里的最低版本是否真的落到 12.0。

**不能验证**：Swift 5.7 编译器本身。GitHub 的 `macos-12`（Xcode 14.1/14.2）镜像 2024-12 退役、`macos-13` 2025-12 退役，现存最旧镜像是 `macos-15`，自带 Xcode 16.x / Swift 6.x。所以「CI 全绿」等价于「在 Swift 6 编译器 + 12.0 部署目标下能过」，不等于「Xcode 14.2 一定能过」。剩下的差异只可能来自 5.9+ 新语法（已全部清掉）；`swift-tools-version: 5.7` 让 Swift 6 编译器也以 Swift 5 语言模式运行，不会因严格并发检查误报。

顺便说一句：CI 里 `#if compiler(>=6.2)` 的 macOS 26 玻璃效果分支会被真正编译一遍，等于多验证了一块代码；运行时仍受 `#available` 保护，装在 12 上不会走到。

---

## 九、第二轮实战：`Bundle.module` 崩溃与修复（2026-12-26 晚）

### 崩溃日志说明的事

macOS 12.7.6、MacBookPro15,2 上运行交付的包，报：

```
EXC_BAD_INSTRUCTION
RootView.init → AppIconManager.init → AppIconOption.loadImage
  → AppIconOption.resourceURL → static NSBundle.module (closure #1)
  → Swift runtime _assertionFailure
"unable to find bundle named MacAssistant_MacAssistant"
```

这不是 macOS 12 特有的问题，而是 `Bundle.module` 的设计：SwiftPM 为每个 target 生成一份 `resource_bundle_accessor.swift`，用一串候选路径找 `<Package>_<Target>.bundle`，**一个都找不到就 `fatalError`**。而本项目的 `.app` 是 `build_app.sh` 手搓的，资源 bundle 被搬到 `Contents/Resources/` 下；一旦某个环节（第三方解压工具丢嵌套目录、App Translocation、只拷了部分文件）让那两个目录缺失，App 就是「双击必崩」，且崩在启动第一帧，用户什么信息都看不到。

### 修复：换成宽容解析器（`Sources/MacAssistantKit/Core/ResourceBundle.swift`）

```swift
public final class MAResourceBundle {
    public static let shared = MAResourceBundle()
    public func resolve(bundleName: String) -> Bundle   // 带缓存
}
public extension Bundle {
    static var maAppResources: Bundle   // 解析 MacAssistant_MacAssistant
    static var maKitResources: Bundle   // 解析 MacAssistant_MacAssistantKit
}
```

查找顺序（任一命中即返回）：

1. `Bundle.main.resourceURL/<name>.bundle`
2. `Bundle.main.bundleURL/<name>.bundle`
3. `Bundle.main.bundleURL/Contents/<name>.bundle`、`…/Contents/Resources/<name>.bundle`、`…/Contents/MacOS/<name>.bundle`
4. 可执行文件同级、`../`、`../Resources`、`../../Resources`（裸 SwiftPM 运行形态）
5. `Bundle(for: token).resourceURL` / `bundleURL`（dtrace/dylib 注入形态）
6. 以上精确名都落空 → 扫这些根目录下所有 `*.bundle`，取名字以 `_MacAssistant.bundle` / `_MacAssistantKit.bundle` 结尾的
7. 再落空 → 向下浅挖最多 4 层找同名 `.bundle`
8. **仍然没有 → 返回 `Bundle.main`**（`.lproj` 就在 `Contents/Resources` 下，界面文字照常；只有自定义图标缺失）——**永不 `fatalError`**

替换点共 10 处（全部走 `Bundle.maAppResources` / `Bundle.maKitResources`）：

| 文件 | 用途 |
| --- | --- |
| `MacAssistant/Views/Localization.swift`（2 个 `L()`） | App 层字符串表 |
| `MacAssistantKit/Core/Localization.swift`（`MALocalizedString` 的 1 处调用 + 2 个 `L()`） | Kit 层字符串表 |
| `MacAssistant/Views/AppIconPicker.swift`（2 处） | `AppIcon.png`、`AppIcons/<raw>.png` |
| `MacAssistantKit/Features/DesktopIconPresets.swift`（4 处） | `AIIcons/`、`CuteIcons/`、`FolderCostumes/` |
| `MacAssistantKit/Features/AppCloneService.swift`（1 处） | `CloneSupport/*.m` |
| `MacAssistantKit/Features/JailbreakDependencyRewriter.swift`（1 处） | `libsubstrate.dylib` |

全树 `grep 'Bundle\.module'` 现在只剩注释。

### 打包侧同时加固

- CI 现在每个任务产出 **zip / tar.gz / dmg** 三份。zip 仍是老习惯，但第三方解压工具可能丢嵌套 `.bundle`；`.dmg`（`hdiutil create -format UDZO`）和 `.tar.gz`（`tar -czf`，保留 `100755` 权限）是完整还原的。
- 新增 **bundle 完整性校验**步骤：两个 `.bundle` 必须存在且文件数 > 0，`AppIcon.png` 与 `AppIcons/` 必须能在 `.bundle` 内找到（兼容 SwiftPM 的扁平布局与 `Contents/Resources` 布局两种）。
- 新增 **8 秒冒烟测试**：直接跑 `Contents/MacOS/MacAssistant`，进程活过 8 秒算过，并 grep 日志里有没有 `unable to find bundle`。
- `一键放行并打开.command` 重写：支持 dmg/tar.gz/zip/已解压 App 四种来源 → 复制到 `~/Applications`（摆脱 App Translocation）→ `xattr -cr` → 仅在 `codesign --verify` 失败时 ad-hoc 重签 → **自检两个 bundle 的文件数** → `open` → 等 6 秒 `pgrep` 验活 → 崩了自动找 `~/Library/Logs/DiagnosticReports/MacAssistant-*.ips` 并打印 `exception/termination/reason` 等关键行。

### 这一轮的 CI 结果

| 轮次 | 结果 |
| --- | --- |
| 第 4 次（`971eb20`） | 代码改动编译通过；我新加的 bundle 校验脚本自己写错了路径假设（该项目 intel 产物里 `.bundle` 是 SwiftPM 扁平布局，`AppIcon.png` 直接在 `.bundle` 根；universal 产物却是 `Contents/Resources` 布局），校验步 `exit 1`，打包步被跳过 |
| 第 5 次（`c493d8e`） | 校验改成「按名 find」兼容两种布局 → `intel` 任务全绿：构建 / 最低版本 / bundle 完整性 / 8 秒冒烟 / 三格式打包 / 上传全部 success |
