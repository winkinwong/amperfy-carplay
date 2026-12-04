# iOS 17.3.1 兼容 + CarPlay 歌词 — 实现说明

配套设计文档：[2026-12-04-ios17-carplay-lyrics-design.md](2026-12-04-ios17-carplay-lyrics-design.md)

> **重要：本次改动未经过编译验证。** 开发环境为 Windows，没有 Swift/Xcode 工具链。
> 所有代码必须在 macOS + Xcode 26 上构建，并在 iOS 17.3.1 真机上验证。
> 预期首次构建会有少量编译错误需要修正。

## 改了什么

### 部署目标

`Amperfy.xcodeproj/project.pbxproj` 中 6 处 `IPHONEOS_DEPLOYMENT_TARGET` 由 `26.0` 改为 `17.0`
（Amperfy Debug/Release、AmperfyKit Debug/Release、AmperfyKitTests Debug/Release）。
工程级两处 `15.0` 未动。

副作用（已确认接受）：工程没有单独的 `MACOSX_DEPLOYMENT_TARGET`，Catalyst 最低系统版本随之从
macOS 26 降到 macOS 14。macOS 26 上的行为不变。

### 新增文件

| 文件 | 作用 |
| --- | --- |
| `Amperfy/Screens/Basics/GlassCompat.swift` | 玻璃效果 / 圆角 / 玻璃按钮的版本兼容层。iOS 26 用 `UIGlassEffect` + `cornerConfiguration`，iOS 17 用 `UIBlurEffect` + layer 圆角。 |
| `Amperfy/Screens/ViewController/TabBarModernTabs.swift` | 承载全部 iOS 18+ Tab 逻辑（`UITab` / `UITabGroup` / `UISearchTab`），整类标 `@available(iOS 18.0, *)`。 |
| `Amperfy/CarPlay/CarPlayLyricsProvider.swift` | CarPlay 歌词的加载、解析、缓存与「播放时间 → 当前行」映射。`@MainActor`。 |
| `Amperfy/CarPlay/CarPlayLyricsExtension.swift` | CarPlay 歌词模板的创建、渲染与刷新。 |

四个文件都已手工登记进 `project.pbxproj`（`PBXBuildFile`、`PBXFileReference`、`PBXGroup`、`Sources`）。

### 修改的文件

- **`TabBarVC.swift`** — 重写。三个 iOS 18 存储属性（`libraryGroup` / `searchTab` / `homeTab`）移入
  `TabBarModernTabs`，因为 Swift 不允许给存储属性加 `@available`。`TabBarVC` 用
  `private var modernTabs: AnyObject?` 持有它，只在 `#available(iOS 18.0, *)` 块内强转使用。
  iOS 17 走传统 `viewControllers` + `tabBarItem`（Search / Home / Library）。
  迷你播放器在 iOS 17 上作为子视图贴在 Tab 栏上方。
- **`MiniPlayerView.swift`** — 玻璃容器改走 `GlassCompat`；`UITraitTabAccessoryEnvironment`
  的注册与 `tabAccessoryEnvironment` 读取加 iOS 26 判断；两个按钮的 `cornerConfiguration`
  改走 `GlassCompat.applyCorners`。
- **`LoginVC.swift`** — 四处 `UIButton.Configuration.glass()` / `.prominentGlass()` 改走
  `GlassCompat.buttonConfiguration`；`formGlassContainer` 的玻璃效果改走 `GlassCompat`；
  `updateProperties()` 覆写标 `@available(iOS 26.0, macCatalyst 26.0, *)`，其布局逻辑抽成
  `refreshLoginInsets()` 供 iOS 17 的 `viewWillLayoutSubviews` 调用。
- **`ToastView.swift`** — `.glassEffect` / `.glassEffectTransition` 包进 `#available(iOS 26.0, macCatalyst 26.0, *)`，
  iOS 17 回退为 `.background(.ultraThinMaterial, in: .capsule)`。
- **`SideBarVC.swift` / `QueueVC.swift`** — `topEdgeEffect` 本身是 iOS 26 API，原来
  `#available(macCatalyst 27.0, *)` 在 iOS 上恒真会把 iOS 17 带进不可用 API。现在整个用法
  包在 `#available(iOS 26.0, macCatalyst 26.0, *)` 内，iOS 17 走「不透明导航栏」的老观感。
- **`CarPlaySceneDelegate.swift`** — 新增 `lyricsProvider` 与 `lyricsTemplate` 两个属性；
  断开连接时重置歌词状态。
- **`CarPlayNowPlayingExtension.swift`** — 播放页按钮由「循环 / 随机 / 收藏 / 倍速」改为
  「循环 / 随机 / 收藏 / **歌词**」，倍速按钮移除（手机上仍可调）。实现
  `didLyricsTimeChange(time:)`，换歌时重置并重新加载歌词。

### CarPlay 歌词的交互

- 播放页点「歌词」按钮 → 进入歌词页。
- 歌词页是 **5 行窗口**（当前行 ±2 行），当前行带 ▶ 标记。CarPlay 列表无法滚动到指定行，
  所以用窗口而不是完整列表。
- 随时间自动跟随；只在当前行变化时才重建 section（10 Hz 回调实际每几秒刷新一次）。
- **点某一行跳到该行时间点**（仅同步歌词可点）。
- 无歌词显示 `No Lyrics`；未同步歌词只显示开头 5 行且不跟随、不可点。
- 播客 / 电台不显示歌词按钮。

## 打包与安装

### 为什么不能在 Windows 上打包

编译 iOS 应用需要 Apple 的 iOS SDK 与 Swift 编译器，二者只在 macOS + Xcode 上提供。
Windows 上没有合法替代方案，因此本仓库提供一个 GitHub Actions workflow 在 macOS runner
上完成构建。

### 用 GitHub Actions 产出未签名 IPA

工作流：[`.github/workflows/build-unsigned-ipa.yml`](../../.github/workflows/build-unsigned-ipa.yml)

1. 把改动 push 到 GitHub（`winkinwong/amperfy-carplay`）。
2. 打开仓库的 **Actions** → **Build unsigned IPA** → **Run workflow**。
3. 构建完成后在该次运行页面底部下载 artifact `Amperfy-unsigned-ipa`。

产物是未签名 IPA（`_CodeSignature` 已剥离），专门给越狱设备用。

### 越狱设备安装（SSH）

脚本：[`Scripts/jailbreak-install.sh`](../../Scripts/jailbreak-install.sh)

在设备上执行（需要 `ldid` 与 `unzip`）：

```sh
# 1. 把 IPA 传到手机
scp Amperfy-unsigned.ipa root@<设备IP>:/var/mobile/Amperfy.ipa

# 2. 把安装脚本传上去
scp Scripts/jailbreak-install.sh root@<设备IP>:/var/mobile/

# 3. SSH 到设备执行
ssh root@<设备IP> 'sh /var/mobile/jailbreak-install.sh /var/mobile/Amperfy.ipa'
```

脚本会：解包 → 用 `ldid -S` 注入 entitlements（**必须包含
`com.apple.developer.carplay-audio`，否则车机上不会出现这个 App**）→ 签名嵌套的
framework 与 appex → 安装到 `/Applications`（rootless 越狱自动用 `/var/jb/Applications`）
→ `uicache` 刷新图标。

## 验证清单

改动无法在此编译，以下清单需要在 Xcode 中逐项确认。

### A 部分：iOS 17 兼容

1. **iOS 26 上不回归**：Tab 栏、迷你播放器、登录页、Toast 的观感与改动前一致。
2. **iOS 17.3.1 能装上并启动**，登录 → 同步 → Search / Home / Library 三个 Tab 可切换。
3. **迷你播放器**贴在 Tab 栏上方，点击能打开播放页；列表最后一行不被遮挡。
4. **从 Home 或 Search 触发跳转**（进专辑 / 艺术家 / 队列 / 设置）时留在当前 Tab，
   不被硬拽到 Library。
5. **歌词页与设置页**在 iOS 17 上正常。
6. `AmperfyKitTests` 全绿。

### B 部分：CarPlay 歌词

7. 连 CarPlay，播放有同步歌词的歌 → 出现歌词按钮 → 进入看到 5 行窗口 → 随时间换行。
8. 切到无歌词的歌 → 显示 `No Lyrics`；切回有歌词的歌 → 恢复。
9. 离线模式播放已缓存歌词的歌 → 仍能显示。
10. 退出歌词页再进入 → 立即定位到当前行。
11. 播放播客 / 电台 → 没有歌词按钮。
12. 播放页只有「循环 / 随机 / 收藏 / 歌词」四个按钮。
13. 点歌词某行 → 跳到该行时间；未同步歌词点不动。

## 已知风险

1. **首次构建大概率需要修编译错误**，尤其是：
   - `UITabBarItem(title:image:selectedImage:)` 的参数写法
   - `CPListItem` 的 `accessoryImage` 构造参数
   - Swift 6 严格并发下几个闭包的隔离标注
2. **`push(vc:)` 在 iOS 17 的语义变了**：改为「压到当前 Tab 的导航栈」，这是行为改动。
3. **CarPlay 按钮数量上限**通过移除倍速按钮规避，但如果上限只有 3 个，还需要再减一个。
4. **`CPListTemplate` 频繁 `updateSections`** 在部分车机上可能闪烁，已通过「只在行变化时刷新」缓解。
5. **Xcode 26 能否直接调试 iOS 17.3.1 真机**需确认；不能的话只能装上去手动验证。
