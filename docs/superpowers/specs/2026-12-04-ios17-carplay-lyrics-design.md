# iOS 17.3.1 兼容 + CarPlay 歌词显示

日期：2026-12-04
仓库：`D:\Kin\myCode\amperfy-carplay`（Amperfy，GPLv3，Swift 6 / Xcode 26）

## 一、为什么做这件事

两件事必须一起做，因为它们互相依赖：

1. 当前工程部署目标是 **iOS 26.0**，iOS 17.3.1 设备上根本装不上。
2. 连上 CarPlay 后看不到歌词。就算把部署目标降下来，CarPlay 侧也没有任何歌词界面。

用户选定的范围是「整体可用」：iOS 17.3.1 上主界面要能正常用（Tab 栏、迷你播放器用旧版 UI 回退），iOS 26 设备继续走现有的新样式，并且 CarPlay 上要能显示歌词。

## 二、现状事实（已核实）

### 2.1 工程

- 449 个 Swift 文件、约 8.8 万行；三个 target：`Amperfy`（App）、`AmperfyKit`（Framework）、`AmperfyKitTests`。
- 同时支持 iOS 与 Mac Catalyst（`TARGETED_DEVICE_FAMILY = "1,2,6"`、`SUPPORTS_MACCATALYST = YES`）。
- `IPHONEOS_DEPLOYMENT_TARGET = 26.0` 共 6 处（App Debug/Release、AmperfyKit Debug/Release、Tests Debug/Release）；工程级两处是 `15.0`。
- Swift 6、`SWIFT_STRICT_CONCURRENCY = complete`、开启了一批 upcoming feature（RegionBasedIsolation、GlobalConcurrency 等）。
- 无文件同步组（`PBXFileSystemSynchronizedRootGroup`）：新增 `.swift` 必须手工登记进 `project.pbxproj`。

### 2.2 歌词数据链路（完整，可直接复用）

- `Song.lyricsRelFilePath`（`AmperfyKit/Storage/EntityWrappers/Song.swift:36`）指向本地缓存的歌词 XML。
- 歌词由 `LibrarySyncer.sync(song:)` 在联网时拉取并落盘（`AmperfyKit/Api/Subsonic/SubsonicLibrarySyncer.swift:566`），需要服务端支持 OpenSubsonic `songLyrics` 扩展。
- 解析：`librarySyncer.parseLyrics(relFilePath:)` → `LyricsList.getFirstSyncedLyricsOrUnsyncedAsDefault()` → `StructuredLyrics`。
- 数据结构：`StructuredLyrics { synced: Bool, line: [LyricsLine], offset: Int }`，`LyricsLine { start: Int?（毫秒）, value: String }`，见 `AmperfyKit/Api/BackendApi.swift:105`。
- 时间轴回调：`BackendAudioPlayer` 每 0.1 秒发一次 `didLyricsTimeChange(time:)`（`AmperfyKit/Player/BackendAudioPlayer.swift:262`），经 `AudioPlayer.notifyLyricsTimeChanged` 广播给所有 `MusicPlayable`。
- 现有手机端消费者：`LyricsVC`、`LargeCurrentlyPlayingPlayerView`、`PopupPlayerVC`。

### 2.3 CarPlay 现状

- 入口 `Amperfy/CarPlay/CarPlaySceneDelegate.swift`，用 `CPTabBarTemplate`（Home / Library / Cached / Playlists）＋`CPNowPlayingTemplate`。
- 播放页只有 4 个按钮：循环、随机、收藏、倍速，外加 Up Next 队列（`CarPlayNowPlayingExtension.swift:36`）。
- `CarPlaySceneDelegate` 的 `MusicPlayable` 扩展**没有实现** `didLyricsTimeChange`，也没有任何歌词模板。
- CarPlay 代码只用了 iOS 14–16 的 `CarPlay` 框架 API，本身对 17.3.1 是兼容的。

### 2.4 iOS 18 / 26 专属 API 的分布（降级的全部工作量）

已对 `Amperfy`、`AmperfyKit`、`AmperfyKitTests` 三个 target 做过完整符号扫掠（`UITabGroup`、`UISearchTab`、`UITabAccessory`、`bottomAccessory`、`tabBarMinimizeBehavior`、`UITraitTabAccessoryEnvironment`、`tabAccessoryEnvironment`、`UIGlassEffect`、`.glassEffect`、`glassEffectTransition`、`cornerConfiguration`、`UIButton.Configuration.glass`、`prominentGlass`、`topEdgeEffect`、`updateProperties`、`managingNavigationController`、`displayOrderIdentifiers`、`allowsHiding`、`isHiddenByDefault`、`automaticallyActivatesSearch`、`selectedTab`、`UICornerRadius`、`.blurReplace`、`.spring(duration:)`）。结果：**命中全部落在 `Amperfy/Screens` 下的 6 个文件里，`AmperfyKit` 与 `AmperfyKitTests` 零命中，App 的 `AppDelegate`/`Settings`/`Player`/`CarPlay`/Intents 也零命中。**

| 文件 | 用到的不可用 API |
| --- | --- |
| `Amperfy/Screens/ViewController/TabBarVC.swift` | `UITab`、`UITabGroup`、`UISearchTab`、`tabs`、`selectedTab`、`allowsHiding`、`isHiddenByDefault`、`managingNavigationController`、`displayOrderIdentifiers`、`automaticallyActivatesSearch`、`UITabAccessory`、`bottomAccessory`、`tabBarMinimizeBehavior` |
| `Amperfy/Screens/Player/MiniPlayerView.swift` | `UIGlassEffect`、`cornerConfiguration`、`UITraitTabAccessoryEnvironment`、`tabAccessoryEnvironment`、`UICornerRadius` |
| `Amperfy/Screens/ViewController/LoginVC.swift` | `UIButton.Configuration.glass()`、`.prominentGlass()`、`UIGlassEffect`、`cornerConfiguration`、`updateProperties()` 覆写 |
| `Amperfy/Screens/Basics/ToastView.swift` | `.glassEffect(_:in:)`、`.glassEffectTransition(_:)` |
| `Amperfy/Screens/ViewController/SideBarVC.swift` | `collectionView.topEdgeEffect`（iOS 26，现有 `#available(macCatalyst 27.0, *)` 在 iOS 上恒真） |
| `Amperfy/Screens/ViewController/QueueVC.swift` | 同上 |

因此**不需要**为 AmperfyKit 做 availability 注解改造，也没有框架公共 API 需要调整。

已核实**可以**在 iOS 17 使用、不必改动的：`registerForTraitChanges`、`UITraitHorizontalSizeClass`、`viewIsAppearing`、`UIContentUnavailableConfiguration`、`NavigationStack`、`UIWindowScene.title`、`.onChange(of:)`、`preferredBehavioralStyle`（storyboard 里已用 `preferredBehavioralStyle="pad"`，而工程此前部署目标是 17.6，可证其早于 17.6 可用）。

### 2.5 存储属性问题（决定了 A2 的架构）

Swift **不允许**给存储属性加 `@available`。当前 `TabBarVC` 有三个存储属性直接用了 iOS 18 的类型：

```swift
private var libraryGroup: UITabGroup?
private var searchTab: UISearchTab?
private var homeTab: UITab?
```

只要它们保持这个类型，`TabBarVC` 在 iOS 17 上就无法编译。因此 A2 **不能**只是「同一文件里两套 if/else」，必须先把这三个属性的类型与 iOS 18 逻辑一起挪走（见 A2）。

`MiniPlayerView` 没有同类问题：`tabAccessoryEnvironment` 只出现在方法体内，不是存储属性。

### 2.6 Mac Catalyst 的影响（已核实）

工程里**没有** `MACOSX_DEPLOYMENT_TARGET`，Catalyst 的最低系统版本由 `IPHONEOS_DEPLOYMENT_TARGET` 推导。所以把 6 处改成 17.0 会把 Catalyst 最低版本从 macOS 26 一并降到 macOS 14。

**已决定：接受这个副作用**，不额外引入 `MACOSX_DEPLOYMENT_TARGET`。Mac 侧的 `SplitVC` 路径一行不改，`#available(iOS 26.0, macCatalyst 27.0, *)` 分支在 macOS 26 上仍然为真、走现有新样式。

但**新增的每个分支都必须同时写 `macCatalyst` 版本**，不能只写 `#available(iOS 26.0, *)`，否则 Catalyst 会被误判。这是一条硬性编码规范（见 A9）。

### 2.7 关键约束：这台机器不能编译

当前环境是 Windows 11，没有 `swift` / `swiftc` / `xcodebuild` / `clang`。所有改动**无法在此处编译或运行测试**，必须由用户在 macOS + Xcode 26 上构建，并在 iOS 17.3.1 真机与 CarPlay 车机上验证。因此本次改造的原则是：**尽量少的猜测、尽量复用仓库里已经验证过的旧实现**。

## 三、目标 / 非目标 / 反目标

### 目标

1. App 可安装并运行在 iOS 17.3.1（含 iPhone；iPad 走 SplitVC 路径不受影响）。
2. iOS 17 上主界面可用：Tab 栏、迷你播放器、播放页、歌词页、设置页都能正常显示与操作。
3. iOS 26 上现有 Liquid Glass 新样式**完全不变**。
4. CarPlay 上能查看当前歌曲的同步歌词，并随时间自动跟随。
5. 既有功能与测试不回归（`AmperfyKitTests` 仍应通过）。

### 非目标

- 不追求 iOS 17 上视觉与 iOS 26 一致；iOS 17 就是「旧版观感 + 毛玻璃近似」。
- 不改动歌词的获取协议、缓存格式、解析逻辑。
- 不新增 CarPlay 的其它模板（例如把 Library 改成网格）。
- 不改动 Mac Catalyst 的行为。
- 不修复手机端歌词忽略 `offset` 的既有行为。

### 反目标（即使技术可用也算失败）

- 为了兼容而在 iOS 26 上引入样式回退或行为变化。
- 用运行时反射/`performSelector` 绕过 `#available`。
- 在 `didLyricsTimeChange`（10Hz）里无条件重建 CarPlay 模板，导致车机卡顿。
- 把 CarPlay 歌词做成需要驾驶员手动滚动一长串文本的界面。

## 四、设计 A：iOS 17 兼容

### A1. 部署目标

6 处 `IPHONEOS_DEPLOYMENT_TARGET` 从 `26.0` 改为 `17.0`（iOS 17.x 全系可用；用户设备 17.3.1 满足）。工程级 `15.0` 保持不变。`SUPPORTED_PLATFORMS`、`TARGETED_DEVICE_FAMILY`、Swift 6 设置一律不动。

### A2. TabBarVC：拆分而非同文件双路径

因为 2.5 的存储属性限制，做法改为「对外一个类，内部按版本拆实现」：

- **`TabBarVC`（保留文件名与类名）**：只保留与版本无关的成员——`account`、`miniPlayer`、`viewControllers` 的组装入口、`MainSceneHostingViewController` 的五个方法、`push(vc:)`、以及 iOS 17 的迷你播放器宿主（A3）。
- **iOS 18 专属状态搬进一个新类型**（例如 `TabBarVCTabsModern.swift` 里的 `TabBarModernTabs` 辅助类），由 `TabBarVC` 持有一个 `private var modernTabs: AnyObject?`（或 `private var modernTabs: TabBarModernTabs?`——**注意**：若用后者，`TabBarModernTabs` 这个**类型本身**必须整体标注 `@available(iOS 18.0, *)`，存储属性写成 `private var modernTabs: TabBarModernTabs?` 仍然编译不过；因此该属性类型必须是 `AnyObject?`，实际对象在 `#available(iOS 18.0, *)` 分支里创建并强转使用）。原 `libraryGroup` / `searchTab` / `homeTab` 三个存储属性全部移入该辅助类。
- **iOS 18+ 路径**：`modernTabs` 负责创建 `UITab`/`UITabGroup`/`UISearchTab`、设置 `bottomAccessory`、`tabBarMinimizeBehavior`、处理 `displayOrderIdentifiers` 与 `LibraryItemsChanged` 重建。逻辑照搬现有代码，一行不改语义。
- **iOS 17 路径**：`viewControllers` = [Search, Home, Library]，每个用 `tabBarItem = UITabBarItem(title:image:)`；图标取 `TabNavigatorItem.search.icon` / `.home.icon` 与 `UIImage.musicLibrary`（都已存在）。Library 页用 `AppStoryboard.Main.segueToLibrary(account:)` 构造的 `LibraryVC`（它本来就还在，Mac 的 `SplitVC` 一直在用），外面包一层导航控制器。
- `UITabBarControllerDelegate` 的 `tabBarControllerDidEndEditing`（iOS 18 才有）放进标注了 `@available(iOS 18.0, *)` 的独立扩展，iOS 17 不参与编译。

**iOS 17 上的 push 语义（重要）**：现有 `push(vc:)` 的语义是「切到 Library 分组再压栈」，在 iOS 17 上等价于「选中 Library Tab 并压栈」。但若调用方本来就在 Home 或 Search，会被硬拽到 Library，体验很差。因此 iOS 17 改为**就近压栈**：压到「当前选中的 Tab」自己的导航栈上；只有当前没有可用导航栈时才回落到 Library Tab。`pushLibraryCategory(vc:)`（库分类跳转）在 iOS 17 上则把 Library Tab 的栈重置为该 vc 的根，语义不变。

这样 11 处调用点的**接口**不用改，但 iOS 17 的分支行为需要按上述规则实现，验证清单里也要专门测「从 Home/Search 触发 push 是否留在原地」。

### A3. iOS 17 上的迷你播放器宿主

iOS 26 把迷你播放器塞进 `UITabAccessory`（`bottomAccessory`），iOS 17 没有这个概念。回退方案直接复用 `SplitVC` 在 Mac 上已经在用的做法：

- 把 `miniPlayer.glassContainer` 作为 `TabBarVC.view` 的子视图，底边贴在 `tabBar.topAnchor`，高度 48–60，左右留边距。
- `getSafeAreaExtension()`（iOS 17）返回「迷你播放器高度 + 底部间距」；现有 `extendSafeAreaToAccountForMiniPlayer()` 已把该值写进各列表页的 `additionalSafeAreaInsets`，所以列表不会被遮挡。
- `AppDelegateAlertExtensions.toastPlacement` 已经按 `TabBarVC.miniPlayer.glassContainer` 的窗口坐标算位置，子视图方案无需改动。
- 点击迷你播放器 → 走既有 `openPlayerView()`（`present(PopupPlayerVC)` + sheet），与 iOS 26 一致。
- `MiniPlayerView.refreshForTabAccessoryTraitChange()` 与 `UITraitTabAccessoryEnvironment` 的注册仅限 iOS 26；iOS 17 上不注册，按钮布局走「非 inline」分支（即显示 next 按钮）。

### A4. 玻璃效果回退（统一的降级函数）

新增一个小的兼容层（例如 `Amperfy/Screens/Basics/GlassCompat.swift`），把「毛玻璃/圆角」收敛成两三个函数，供 `MiniPlayerView`、`LoginVC` 调用：

- iOS 26：`UIGlassEffect(style:)` + `cornerConfiguration`（现状）。
- iOS 17：`UIBlurEffect(style: .systemThinMaterial)`（或 `.systemMaterial`）+ `layer.cornerRadius` / `clipsToBounds`。
- 新增文件需手工登记到 `project.pbxproj`。登记方式（照 `ToastView.swift` 的四处改动抄）：`PBXBuildFile` 段加一条、`PBXFileReference` 段加一条、对应 `PBXGroup` 的 `children` 加一条、`Amperfy` target 的 `Sources` build phase 加一条。已核实的 group id：`Amperfy/Screens/Basics` = `5009863A2208CB170057A1A6`，`Amperfy/CarPlay` = `508AA5792B6A3D7E00BE8117`。新增的 CarPlay 歌词文件放 `CarPlay` 组，玻璃兼容层放 `Basics` 组。

### A5. LoginVC

- `UIButton.Configuration.glass()` → iOS 17 用 `.bordered()`；`.prominentGlass()` → iOS 17 用 `.borderedProminent()`。两者都保留 `preferredBehavioralStyle = .pad`（iOS 17 可用）。
- `formGlassContainer` 的 `UIGlassEffect` / `cornerConfiguration` → 走 A4 的兼容层。
- `updateProperties()` 是 iOS 26 新方法：把覆写体抽成 `func refreshInsets()`，iOS 26 的覆写标注 `@available(iOS 26.0, *)` 后调用它；iOS 17 由 `viewWillLayoutSubviews` 调用同一个函数。

### A6. ToastView

`.glassEffect(.regular.tint(color), in: .capsule)` + `.glassEffectTransition(.materialize)` 用 `#available(iOS 26.0, *)` 包住；iOS 17 回退为 `.background(.ultraThinMaterial, in: .capsule)` 且不加 materialize 过渡。`.spring(duration:bounce:)`、`.blurReplace`、`.hidden()` 均为 iOS 17 可用，不改。

### A7. `topEdgeEffect`（SideBarVC、QueueVC）

现有 `#available(macCatalyst 27.0, *)` 在 iOS 上恒为真，会把 iOS 17 带进 `topEdgeEffect`。改为 `if #available(iOS 26.0, macCatalyst 27.0, *)`，让 iOS 17 走 else 分支（`navigationBar.isTranslucent = false` / 不做软边），这正是 iOS 17 上原本的观感。

### A8. 需要顺带确认的编译点

- `Amperfy.xcodeproj` 里 `IPHONEOS_DEPLOYMENT_TARGET` 改动后，`Assets`、storyboard 中 `preferredBehavioralStyle` 等属性不应产生新警告。
- `#available` 分支中不要出现 iOS 26 才有的类型（例如把 `UITabAccessory` 写成局部变量类型），否则 iOS 17 分支也编译不过。
- **存储属性一律不能是 iOS 18/26 专属类型**（Swift 不允许给存储属性加 `@available`）。已核实的三个违例全在 `TabBarVC`（见 2.5），必须按 A2 搬走；`MiniPlayerView` 与 `LoginVC` 的 `tabAccessoryEnvironment` / `UIGlassEffect` 只在方法体内使用，不是存储属性，无需处理。

### A9. 版本判断的编码规范（Catalyst 安全）

因为改部署目标会连带降低 Catalyst 最低版本（见 2.6），所有新增分支统一按下面两条写：

- iOS 专属新 API → `if #available(iOS 26.0, macCatalyst 27.0, *)`（或 iOS 18 对应的 `macCatalyst 18.0`）。**禁止**只写 `#available(iOS 26.0, *)`。
- 反向的「iOS 17 回退」→ `if #available(iOS 26.0, macCatalyst 27.0, *) { 新样式 } else { 回退 }`，让 macOS 26 继续走新样式。
- 例外：`ToastView` 的 SwiftUI `.glassEffect` 是 iOS 专属修饰符，Catalyst 上走 else 分支（毛玻璃回退）是可接受的降级，不必强求与 macOS 26 一致；但需在代码注释里写明这一取舍。

## 五、设计 B：CarPlay 歌词

### B1. 数据来源与解析

新增一个 CarPlay 侧的歌词状态对象（`CarPlayLyricsProvider`），职责：

1. 输入当前 `Song`；若 `lyricsRelFilePath` 为空且处于在线模式，调用 `librarySyncer.sync(song:)` 拉取一次（与 `LyricsVC.fetchSongInfoAndUpdateLyrics` 同策略），失败只记日志、不弹错。
2. 用 `librarySyncer.parseLyrics(relFilePath:)` 解析，取 `getFirstSyncedLyricsOrUnsyncedAsDefault()`。
3. 缓存「当前歌曲 → `StructuredLyrics`」，换歌时丢弃；同一首歌不重复解析。
4. 维护 `currentLineIndex`：给定播放时间 `t`，取最后一个 `line.start <= t` 的下标。
5. `offset` 字段**不应用**，与手机端 `LyricsView.scroll(toTime:)` 的既有行为保持一致（见非目标）。

**归属与并发（重要）**：`CarPlayLyricsProvider` 由 `CarPlaySceneDelegate` 持有（`private let lyricsProvider = CarPlayLyricsProvider(...)`），因为 delegate 本来就是唯一持有 `interfaceController`、`appDelegate` 与 `activeAccountInfo` 的地方，也已经在 `didStartPlaying` 里被通知。

- 整个 provider 标注 `@MainActor`。理由：`CarPlaySceneDelegate` 已经是 `@MainActor`，`MusicPlayable` 的回调也在主 actor 上派发；provider 内部状态（当前歌曲、行下标）只被这些回调与模板构建访问，标 `@MainActor` 最省心，也避免在 10Hz 路径上做 actor 跳转。
- 需要异步的部分（`sync(song:)` 与 `parseLyrics`）都在 `Task { @MainActor in ... }` 里 `await`，等待期间不阻塞主线程；返回后先校验「当前歌曲是否仍是这首歌」，再更新状态（与 `LyricsVC.refreshLyrics` 的 `if song == self.player.currentlyPlaying?.asSong` 校验一致）。
- provider 不持有 `librarySyncer` 的长期引用，每次需要时通过 `appDelegate.getMeta(account.info).librarySyncer` 取（与现有代码习惯一致），避免账号切换后拿到旧 syncer。

### B2. 入口

在 `CarPlayNowPlayingExtension.configureNowPlayingTemplate()` 的按钮数组末尾追加一个 `CPNowPlayingImageButton(image: .lyrics.carPlayImage(...))`，点击后 `pushTemplate(lyricsTemplate)`。

**按钮的显示条件是动态的**：`configureNowPlayingTemplate()` 在 `didStartPlaying`（每次换歌）里都会被调用（见 `CarPlayNowPlayingExtension.swift:225`），因此不需要额外机制——直接在同一个函数里按当前曲目判断是否追加歌词按钮即可：

- 当前是 `Song` 且有/可能有歌词 → 显示。
- 播客单集、电台 → 不追加（与 B5 一致）。

现有按钮已有 4 个（循环、随机、收藏、倍速）。**已决定：牺牲「倍速」按钮**，为歌词按钮腾出位置。

- 新的按钮顺序：循环 → 随机 → 收藏 → 歌词。
- 「倍速」按钮及其 `CPNowPlayingPlaybackRateButton` 处理器、以及它弹出的 `CPListTemplate(title: "Playback Rate")` 一并移除。播放速率在手机端播放页仍可调，能力不丢失。
- 这样无论上限是 4 还是 5，歌词按钮都一定可见，不再需要到真车确认上限。

### B3. 模板形态：滑动窗口式 `CPListTemplate`

用 `CPListTemplate`（而不是 `CPInformationTemplate`），理由是 `updateSections(_:)` 在本仓库里已被大量使用（队列、各列表页），实时刷新行为确定。

界面结构：**固定 5 行的窗口**，以当前行为中心，上下各留 2 行上下文：

```
[section header: 歌曲标题 — 艺术家]
  ... 上一行
  ... 上一行
▶ 当前行（accessoryImage = 播放/高亮图标）
  ... 下一行
  ... 下一行
```

- 每行是一个 `CPListItem(text: lyricLine.value)`，当前行加 `accessoryImage`（复用 `AmperfyImage.playFill` 之类）以在视觉上标出位置。
- 不显示完整歌词列表：CarPlay 的 `CPListTemplate` 没有「滚动到指定行」的 API，长列表要驾驶员手动滚动，既难用也不安全（见反目标）。
- 行内容为空的行（间奏的空行）用占位文本（如 `"♪"`），避免空行看起来像加载失败。
- 未同步歌词（`synced == false`）：只显示前 5 行，不跟随时间，并在 header 标注「未同步歌词」。

**已决定：实现点击跳转。** 每行的 `handler` 调用 `appDelegate.player.seek(toSecond: line.startTime.seconds)`，然后 `completion()` 并 `popTemplate(animated: true)` 回到播放页（与手机端 `LyricsView.onLyricSelected` → `player.seek(toSecond:)` 一致）。

- 只有 `lyrics.synced == true` 且该行 `start != nil` 的行才可点；未同步歌词的所有行 `handler` 为 nil（不可点），与 `LyricsView.shouldHighlightRowAt` 的判断一致。
- 跳转后同步更新 `lastRenderedLineIndex` 并重建 section，避免界面短暂停在旧行。
- 行尾加 `accessoryType`/`accessoryImage` 提示可点，但**不**用 `CPListItem` 的 disclosure 样式（那会暗示进入下一级）。

### B4. 刷新时机与性能

- 在 `CarPlaySceneDelegate` 的 `MusicPlayable` 扩展里实现 `didLyricsTimeChange(time:)`。
- **只有当前行下标变化时**才重建 section（`lastRenderedLineIndex`），10Hz 回调下平均每 2–5 秒才真正刷新一次。
- 只有当歌词模板是当前可见模板时才刷新：用 `interfaceController?.topTemplate === lyricsTemplate` 判断，或维护 `templateWillAppear/templateDidDisappear` 标记。
- 换歌（`didStartPlaying`）：重置 provider 缓存与 `lastRenderedLineIndex`，重新解析；若歌词模板正在显示，立即用新歌内容刷新。
- 暂停/停止：保留最后画面，不清空。

### B5. 无歌词 / 离线

- 解析失败、无 `lyricsRelFilePath`、或歌词列表为空：显示单行 `"No Lyrics"`（与 `LyricsVC.showLyricsAreNotAvailable()` 文案一致）。
- 离线模式：只用已缓存歌词，不发起网络请求。
- 非歌曲（播客单集、电台）：歌词按钮不显示（电台没有歌词，播客目前也没有）。

### B6. 与 iOS 17 的关系

CarPlay 侧用的都是 iOS 14–16 的模板 API，**不需要任何版本分支**。B 部分与 A 部分相互独立，可以单独验证。

## 六、风险

1. **无法本地编译**（见 2.7）。改动量大且集中在 UI 层，第一次在 Xcode 里构建几乎肯定要修编译错误。建议按 A1 → A7 → A9 → A2 → A3 → A4/A5/A6 → B 的顺序分步提交，每步都构建一次。
2. **Xcode 26 对 iOS 17.3.1 真机的调试支持**：需确认 Xcode 26 能否直接调试 17.3.1 设备；若不能，只能装到设备上手动验证。
3. **CarPlay Now Playing 按钮数量上限**未知是 4 还是 5，但**已通过牺牲倍速按钮规避**，不再是阻塞项。
4. **`CPListTemplate` 高频 `updateSections`** 在部分车机上可能有闪烁；窗口化把刷新频率压到每几秒一次已尽量缓解，仍建议在真车上观察。
5. **iOS 17 回退后的 Library Tab** 是单层列表（`LibraryVC`），与 iOS 26 的多 Tab 分组不同，属于预期内的观感差异。
6. CarPlay 音频权限需要带 `com.apple.developer.carplay-audio` 的开发者证书；本地无该权限时需清空 `Amperfy/Amperfy.entitlements` 里的对应条目才能跑通（README 已说明）。
7. **Catalyst 最低版本被动下降**（见 2.6）：已确认接受，Catalyst 跟随降到 macOS 14；macOS 26 上行为不变。
8. **`push(vc:)` 在 iOS 17 的语义变化**（见 A2）会影响 Home/Search 里的所有跳转，属于行为改动而非纯兼容，必须在 iOS 17 真机上逐条走一遍。

## 七、验证方式（无法编译前提下的手动清单）

A 部分：

1. iOS 26 模拟器/真机：Tab 栏、迷你播放器、登录页、Toast 观感与改动前一致（这是「不回归」的基准线）。
2. iOS 17.3.1 真机：能安装启动；登录 → 同步 → Home/Search/Library 三个 Tab 可切换；迷你播放器贴在 Tab 栏上方、点击能打开播放页；列表最后一行不被迷你播放器遮挡；歌词页与设置页正常。
3. iOS 17.3.1 上从 **Home** 和 **Search** 里触发「进专辑/进艺术家/打开队列/打开设置」，确认不会被硬拽到 Library Tab（对应 A2 的就近压栈规则）。
4. `AmperfyKitTests` 全绿。

B 部分：

5. 连 CarPlay（或 Xcode 的 CarPlay 模拟器）：播放一首有同步歌词的歌 → Now Playing 出现歌词按钮 → 点进去看到 5 行窗口 → 随时间自动换行。
6. 切到一首无歌词的歌 → 显示 `No Lyrics`；切回有歌词的歌 → 正常恢复。
7. 离线模式下播放已缓存歌词的歌 → 仍能显示。
8. 播放中退出歌词模板再进入 → 立即定位到当前行，不从头开始。
9. 播放播客单集或电台 → Now Playing 上**没有**歌词按钮。
10. 播放页按钮为「循环 / 随机 / 收藏 / 歌词」四个，**倍速按钮已不存在**。
11. 点歌词某一行 → 播放跳到该行时间点，界面立即更新到该行；未同步歌词的行点不动。

## 八、留给 builder 的决定（我的建议已写在括号里）

1. 兼容层文件放哪、叫什么（建议 `Amperfy/Screens/Basics/GlassCompat.swift`）。
2. iOS 17 的 Tab 顺序（建议 Search、Home、Library，与 iOS 26 的 `UITab` 顺序一致）。
3. iOS 17 迷你播放器高度与底部间距（建议高度 48、间距 8，与 Mac 的 `SplitVC` 视觉对齐）。
4. 毛玻璃材质档位（建议 `.systemThinMaterial`，与 `UIGlassEffect(.regular)` 的透明度最接近）。
5. CarPlay 歌词窗口行数（建议 5）。
6. 分步提交的粒度（建议按第六节第 1 条的顺序，每步一个 commit）。
7. `TabBarVC` 的 iOS 18 状态容器用什么形态（建议 `AnyObject?` 持有 + `#available` 内强转，理由见 A2）。
8. iOS 17 的 `push(vc:)` 就近压栈的具体回落条件（建议：当前 Tab 是 Search 或 Home 且其导航栈非空时压当前栈，否则回落 Library）。

## 九、明确由我做出的判断

- 部署目标取 **17.0**，不取 17.3（iOS 17.x 全系可用，且 17.0 是 iOS 17 的规范写法）。
- iOS 17 不追求与 iOS 26 视觉一致，用系统材质近似，不手写模拟 Liquid Glass。
- iOS 17 的 Library 回到单层 `LibraryVC`，不尝试用 `viewControllers` 模拟 `UITabGroup` 的分组与可重排。
- CarPlay 歌词用**窗口化列表**而不是完整歌词列表，也不做逐行手动滚动。
- 歌词 `offset` 不应用，保持与手机端一致。
- `CarPlayLyricsProvider` 由 `CarPlaySceneDelegate` 持有并整体标 `@MainActor`（理由见 B1）。
- CarPlay 歌词按钮的显隐跟随每次换歌时的 `configureNowPlayingTemplate()`，不额外引入运行时按钮管理。
- **牺牲 CarPlay 的倍速按钮**换取歌词按钮的位置（用户已确认）。
- **CarPlay 歌词支持点击跳转**（用户已确认），仅同步歌词的可点。
- **接受 Catalyst 最低版本跟随降到 macOS 14**（用户已确认）。
- 新增的每个版本分支都必须同时写 `macCatalyst` 版本（理由见 2.6 / A9）。
