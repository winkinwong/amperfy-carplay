//
//  AppDelegate.swift
//  Amperfy
//
//  Created by Maximilian Bauer on 06.06.22.
//  Copyright (c) 2022 Maximilian Bauer. All rights reserved.
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

import AmperfyKit
import BackgroundTasks
import CarPlay
import Intents
import MediaPlayer
import Network
import os
import os.log
@preconcurrency import UIKit

let windowSettingsTitle = "Settings"

let settingsWindowActivityType = "amperfy.settings"
let miniPlayerWindowActivityType = "amperfy.miniplayer"
let defaultWindowActivityType = "amperfy.main"

// MARK: - AppDelegate

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
  static let name = "Amperfy"
  static var version: String {
    (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
  }

  static var buildNumber: String {
    (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? ""
  }

  /// Task IDs need to be added to the array in Info.list under: <key>BGTaskSchedulerPermittedIdentifiers</key>
  static let refreshTaskId = "de.familie-zimba.Amperfy.RefreshTask"

  static let maxPlayablesDownloadsToAddAtOnceWithoutWarning = 200

  var window: UIWindow?

  lazy var player: PlayerFacade = {
    UIApplication.shared.beginReceivingRemoteControlEvents()
    return AmperKit.shared.player
  }()

  public lazy var log = {
    AmperKit.shared.log
  }()

  public lazy var storage = {
    AmperKit.shared.storage
  }()

  public var networkMonitor: NetworkMonitorFacade { AmperKit.shared.networkMonitor }

  public lazy var eventLogger: EventLogger = {
    AmperKit.shared.eventLogger
  }()

  public lazy var notificationHandler: EventNotificationHandler = {
    AmperKit.shared.notificationHandler
  }()

  public var libraryUpdater: LibraryUpdater { AmperKit.shared.libraryUpdater }

  public lazy var userStatistics = {
    AmperKit.shared.userStatistics
  }()

  public lazy var localNotificationManager = {
    AmperKit.shared.localNotificationManager
  }()

  public func getMeta(_ accountInfo: AccountInfo) -> MetaManager {
    AmperKit.shared.getMeta(accountInfo)
  }

  public func resetMeta(_ accountInfo: AccountInfo) {
    AmperKit.shared.resetMeta(accountInfo)
  }

  public lazy var intentManager = {
    IntentManager(
      storage: storage,
      getLibrarySyncerCB: { accountInfo in
        self.getMeta(accountInfo).librarySyncer
      },
      getPlayableDownloadManagerCB: { accountInfo in
        self.getMeta(accountInfo).playableDownloadManager
      },
      library: storage.main.library,
      getActiveAccountCallback: {
        guard let activeAccountInfo = self.storage.settings.accounts.active else { return nil }
        return self.storage.main.library.getAccount(info: activeAccountInfo)
      },
      player: player, networkMonitor: networkMonitor,
      eventLogger: eventLogger,
      switchOnlineOfflineModeCB: self.switchOnlineOfflineMode
    )
  }()

  public lazy var quickActionsManager = {
    QuickActionsHandler(
      storage: self.storage,
      player: self.player,
      application: UIApplication.shared,
      notificationHandler: self.notificationHandler,
      displaySearchTabCB: self.displaySearchTab,
      switchOnlineOfflineModeCB: self.switchOnlineOfflineMode
    )
  }()

  var settingsSceneSession: UISceneSession?
  var miniPlayerSceneSession: UISceneSession?

  var sleepTimer: Timer?

  var isKeepScreenAlive: Bool {
    get { UIApplication.shared.isIdleTimerDisabled }
    set { UIApplication.shared.isIdleTimerDisabled = newValue }
  }

  func configureDefaultNavigationBarStyle() {
    UINavigationBar.appearance().shadowImage = UIImage()
  }

  func configureBatteryMonitoring() {
    UIDevice.current.isBatteryMonitoringEnabled =
      (AmperKit.shared.storage.settings.user.screenLockPreventionPreference == .onlyIfCharging)
    configureLockScreenPrevention()
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(batteryStateDidChange),
      name: UIDevice.batteryStateDidChangeNotification,
      object: nil
    )
  }

  @objc
  private func batteryStateDidChange(notification: NSNotification) {
    configureLockScreenPrevention()
  }

  func configureLockScreenPrevention() {
    os_log(
      "Device Battery Status: %s",
      log: self.log,
      type: .info,
      UIDevice.current.batteryState.description
    )
    switch AmperKit.shared.storage.settings.user.screenLockPreventionPreference {
    case .always:
      isKeepScreenAlive = true
    case .never:
      isKeepScreenAlive = false
    case .onlyIfCharging:
      isKeepScreenAlive = UIDevice.current.batteryState != .unplugged
    }
    os_log("Lock Screen Prevention: %s", log: self.log, type: .info, isKeepScreenAlive.description)
  }

  func configureBackgroundFetch() {
    BGTaskScheduler.shared.register(
      forTaskWithIdentifier: Self.refreshTaskId,
      using: DispatchQueue.main
    ) { bgTask in
      Task { @MainActor in
        await self.performBackgroundFetchTask(bgTask: bgTask)
      }
    }
  }

  @MainActor
  private func performBackgroundFetchTask(bgTask: BGTask) async {
    os_log("Perform task: %s", log: self.log, type: .info, Self.refreshTaskId)
    var success = true
    for accountInfo in storage.settings.accounts.allAccounts {
      do {
        try await getMeta(accountInfo).backgroundFetchTriggeredSyncer.syncAndNotifyPodcastEpisodes()
      } catch {
        success = false
        eventLogger.error(
          topic: "Background Task",
          statusCode: .connectionError,
          message: error.localizedDescription,
          displayPopup: false
        )
      }
    }
    bgTask.setTaskCompleted(success: success)
    userStatistics.backgroundFetchPerformed(result: UIBackgroundFetchResult.newData)
    scheduleAppRefresh()
  }

  func scheduleAppRefresh() {
    let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskId)
    request.earliestBeginDate = Date(timeIntervalSinceNow: 45 * 60) // Refresh after 45 minutes.
    do {
      // Submit only succeeds on real devices. On simulator it will always throw an error.
      try BGTaskScheduler.shared.submit(request)
    } catch {
      os_log(
        "Could not schedule app refresh task (%s) with error: %s",
        log: self.log,
        type: .error,
        Self.refreshTaskId,
        error.localizedDescription
      )
    }
  }

  func initEventLogger() {
    AmperKit.shared.eventLogger.alertDisplayer = self
  }

  func stopForInit() {
    sleepTimer?.invalidate()
    sleepTimer = nil
    player.stop()
  }

  var isNormalInteraction: Bool {
    storage.settings.accounts.active != nil && !libraryUpdater
      .isVisualUpadateNeeded
  }

  /// False until the account's managers run (launch, end of its initial sync): Resync and Logout
  /// stop them before going online, then replace their screens or close their windows
  func isAccountStarted(_ accountInfo: AccountInfo?) -> Bool {
    guard let accountInfo else { return false }
    return AmperKit.shared.allActiveMetas[accountInfo]?.isStarted ?? false
  }

  /// Only the first main window of a launch may resume an interrupted initial sync
  var isInitialSyncResumeChecked = false

  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  )
    -> Bool {
    if let options = launchOptions {
      os_log("application launch with options:", log: self.log, type: .info)
      options
        .forEach { os_log("- key: %s", log: self.log, type: .info, $0.key.rawValue.description) }
    } else {
      os_log("application launch", log: self.log, type: .info)
    }

    // Diagnostic: runs a set of network checks in the background and writes a report
    // that can be read over SSH. Disabled by a flag inside NetworkProbe.
    NetworkProbe.runIfEnabled()

    storage.applyMultiAccountSettingsUpdateIfNeeded()
    libraryUpdater.performAccountCleanUpIfNeccessaryInBackground()

    configureDefaultNavigationBarStyle()
    configureBatteryMonitoring()
    configureBackgroundFetch()
    configureNotificationHandling()
    initEventLogger()

    guard let activeAccountInfo = appDelegate.storage.settings.accounts.active else {
      return true
    }

    setAppTheme(
      color: storage.settings.accounts.getSetting(activeAccountInfo).read.themePreference
        .asColor
    )

    guard AmperKit.shared.storage.settings.app.isLibrarySynced else {
      return true
    }

    os_log(
      "Amperfy Cache Location: %s",
      log: self.log,
      type: .info,
      CacheFileManager.shared.getAmperfyPath() ?? "-"
    )
    libraryUpdater.performSmallBlockingLibraryUpdatesIfNeeded()
    // start manager only if no visual indicated updates are needed
    if !libraryUpdater.isVisualUpadateNeeded {
      startManagerForNormalOperation()
    }
    userStatistics.sessionStarted()

    return true
  }

  private var isAlreadyRegisteredToPlayer = false
  func startManagerAfterSync() {
    os_log("Start background manager after sync", log: self.log, type: .info)
    configureMainMenu()
    intentManager.registerXCallbackURLs()
    if !isAlreadyRegisteredToPlayer {
      isAlreadyRegisteredToPlayer = true
      player.addNotifier(notifier: self)
    }
    NowPlayingLyricsTracker.shared.start()
  }

  func startManagerForNormalOperation() {
    os_log("Start background manager for normal operation", log: self.log, type: .info)
    configureMainMenu()
    intentManager.registerXCallbackURLs()
    for accountInfo in storage.settings.accounts.allAccounts {
      getMeta(accountInfo).startManagerForNormalOperation(player: appDelegate.player)
    }
    isAlreadyRegisteredToPlayer = true
    player.addNotifier(notifier: self)
    NowPlayingLyricsTracker.shared.start()
  }

  func setAppTheme(color: UIColor) {
    UIView.appearance().tintColor = color
  }

  // the following applies the tint color to already loaded views in all windows (UIKit)
  func applyAppThemeToAlreadyLoadedViews() {
    let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let windows = windowScene.flatMap { $0.windows }

    for window in windows {
      for view in window.subviews {
        view.removeFromSuperview()
        window.addSubview(view)
      }
    }
  }

  func switchAccount(accountInfo: AccountInfo) {
    storage.settings.accounts.switchActiveAccount(accountInfo)
    notificationHandler.post(
      name: .accountActiveChanged,
      object: nil,
      userInfo: nil
    )
    let account = appDelegate.storage.main.library.getAccount(info: accountInfo)

    closeAllButActiveMainTabs()
    setAppTheme(
      color: appDelegate.storage.settings.accounts.getSetting(accountInfo)
        .read.themePreference.asColor
    )
    applyAppThemeToAlreadyLoadedViews()
    AmperfyAppShortcuts.updateAppShortcutParameters()
    guard let mainScene = AppDelegate.mainSceneDelegate else { return }
    mainScene
      .replaceMainRootViewController(
        vc: AppStoryboard.Main
          .segueToMainWindow(account: account)
      )
  }

  /// Stores the mode and, when it changed, posts .offlineModeChanged to what depends on it.
  /// Logout calls the two steps separately
  func switchOnlineOfflineMode(isOfflineMode: Bool) {
    guard storeOnlineOfflineMode(isOfflineMode: isOfflineMode) else { return }
    postOfflineModeChanged()
  }

  /// Stores the mode without posting it, false when it doesn't change. Logout stores it before
  /// the next account's window is built and posts it at its end, after the player dropped the
  /// logged-out account's songs; that account's lists and Home skip it (not started)
  func storeOnlineOfflineMode(isOfflineMode: Bool) -> Bool {
    guard appDelegate.storage.settings.user.isOfflineMode != isOfflineMode else { return false }
    appDelegate.storage.settings.user.isOfflineMode = isOfflineMode
    return true
  }

  func postOfflineModeChanged() {
    appDelegate.notificationHandler.post(
      name: .offlineModeChanged,
      object: nil,
      userInfo: nil
    )
  }

  func switchToolbarCollapseMode(isToolbarPlayerAutoCollapse: Bool) {
    appDelegate.storage.settings.user.isToolbarPlayerAutoCollapse = isToolbarPlayerAutoCollapse
    appDelegate.notificationHandler.post(
      name: .autoCollapseToolbarPlayerChanged,
      object: nil,
      userInfo: nil
    )
  }

  func setAppAppearanceMode(style: UIUserInterfaceStyle) {
    UIApplication.shared.connectedScenes
      .forEach {
        if let windowScene = $0 as? UIWindowScene {
          windowScene.windows.forEach { window in
            window.overrideUserInterfaceStyle = style
            window.rootViewController?.overrideUserInterfaceStyle = style
          }
        }
      }
  }

  /// Applies the in-app text size (see `TextScaling`) to the app and all windows
  func applyTextSize() {
    let textSize = storage.settings.user.textSize
    TextScaling.textSize = textSize
    UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .forEach { window in
        if let textSize {
          window.traitOverrides.preferredContentSizeCategory = textSize
        } else {
          window.traitOverrides.remove(UITraitPreferredContentSizeCategory.self)
        }
      }
  }

  func applicationWillResignActive(_ application: UIApplication) {
    // Sent when the application is about to move from active to inactive state. This can occur for certain types of temporary interruptions (such as an incoming phone call or SMS message) or when the user quits the application and it begins the transition to the background state.
    // Use this method to pause ongoing tasks, disable timers, and invalidate graphics rendering callbacks. Games should use this method to pause the game.
    os_log("applicationWillResignActive", log: self.log, type: .info)
  }

  func applicationDidEnterBackground(_ application: UIApplication) {
    // Use this method to release shared resources, save user data, invalidate timers, and store enough application state information to restore your application to its current state in case it is terminated later.
    // If your application supports background execution, this method is called instead of applicationWillTerminate: when the user quits.
    os_log("applicationDidEnterBackground", log: self.log, type: .info)
  }

  func applicationWillEnterForeground(_ application: UIApplication) {
    // Called as part of the transition from the background to the active state; here you can undo many of the changes made on entering the background.
    os_log("applicationWillEnterForeground", log: self.log, type: .info)
  }

  func applicationDidBecomeActive(_ application: UIApplication) {
    // Restart any tasks that were paused (or not yet started) while the application was inactive. If the application was previously in the background, optionally refresh the user interface.
    os_log("applicationDidBecomeActive", log: self.log, type: .info)
  }

  func applicationWillTerminate(_ application: UIApplication) {
    // Called when the application is about to terminate. Save data if appropriate. See also applicationDidEnterBackground:.
    os_log("applicationWillTerminate", log: self.log, type: .info)
    for meta in AmperKit.shared.allActiveMetas {
      meta.value.backgroundLibrarySyncer.stop()
    }
    storage.main.saveContext()
  }

  func application(
    _ application: UIApplication,
    handleEventsForBackgroundURLSession identifier: String,
    completionHandler: @Sendable @escaping () -> ()
  ) {
    os_log("handleEventsForBackgroundURLSession: %s", log: self.log, type: .info, identifier)
    let responsibleMeta = AmperKit.shared.allActiveMetas
      .first(where: { $0.value.playableDownloadManager.urlSessionIdentifier == identifier })
    responsibleMeta?.value.playableDownloadManager
      .setBackgroundFetchCompletionHandler(completionHandler)
  }

  func application(
    _ application: UIApplication,
    configurationForConnecting connectingSceneSession: UISceneSession,
    options: UIScene.ConnectionOptions
  )
    -> UISceneConfiguration {
    CarPlayDiag.log("configurationForConnecting: role=\(connectingSceneSession.role.rawValue)")
    guard connectingSceneSession.role != .carTemplateApplication else {
      let config = UISceneConfiguration(
        name: "CarPlay Configuration",
        sessionRole: .carTemplateApplication
      )
      config.sceneClass = CPTemplateApplicationScene.self
      config.delegateClass = CarPlaySceneDelegate.self
      return config
    }

    if options.userActivities.filter({ $0.activityType == settingsWindowActivityType })
      .first != nil {
      let config = UISceneConfiguration(name: "Settings", sessionRole: .windowApplication)
      config.delegateClass = SettingsSceneDelegate.self
      return config
    }

    if options.userActivities.filter({ $0.activityType == miniPlayerWindowActivityType })
      .first != nil {
      let config = UISceneConfiguration(name: "MiniPlayer", sessionRole: .windowApplication)
      config.delegateClass = MiniPlayerSceneDelegate.self
      return config
    }

    let config = UISceneConfiguration(
      name: "Default Configuration",
      sessionRole: .windowApplication
    )
    config.delegateClass = SceneDelegate.self
    return config
  }

  func application(
    _ application: UIApplication,
    didDiscardSceneSessions sceneSessions: Set<UISceneSession>
  ) {
    os_log("didDiscardSceneSessions", log: self.log, type: .info)
  }

  func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any? {
    os_log("application handlerFor intent", log: self.log, type: .info)
    // This is the default implementation.  If you want different objects to handle different intents,
    // you can override this and return the handler you want for that particular intent.
    if intent is INPlayMediaIntent {
      return PlayMediaIntentHandler(intentManager: intentManager)
    }
    return nil
  }
}

// MARK: - NetworkProbe (merged from NetworkProbe.swift)

// MARK: - NetworkProbe

/// Runs a set of network checks at launch and writes the result to a file.
///
/// This exists because the login screen only reports "The Internet connection appears
/// to be offline" for several different underlying failures, and on a jailbreak device
/// neither NSLog nor the crash report carries the detail. The report is written to a
/// path that can be read over SSH, so the actual failure can be identified without
/// entering credentials.
@MainActor
enum NetworkProbe {
  /// Set to false to stop the probe from running on every launch.
  private static let isEnabled = true

  private static let reportName = "amperfy-network-probe.log"

  private static var report: [String] = []

  static func runIfEnabled() {
    guard isEnabled else { return }
    report = []
    append("Amperfy network probe")
    append("date: \(Date())")
    append("bundle: \(Bundle.main.bundleIdentifier ?? "-")")
    append("path: \(Bundle.main.bundlePath)")
    append("")
    Task { @MainActor in
      await probePathMonitor()
      await probeDNS()
      // the real server the user logs into (Navidrome under /navidrome)
      await probeDataTask(urlString: "http://ocr.wanshengcloud.com:8000/navidrome/rest/ping?u=x&p=x&v=1.16.1&c=amperfy&f=json")
      await probeDataTask(urlString: "https://www.apple.com/library/test/success.html")
      await probeDownloadTask(urlString: "http://ocr.wanshengcloud.com:8000/navidrome/")
      await probeRawTCP(host: "119.23.57.212", port: 8000)
      await probeRawTCP(host: "ocr.wanshengcloud.com", port: 8000)
      flush()
    }
  }

  private static func append(_ line: String) {
    report.append(line)
    // write after every line so a crash still leaves what was collected
    flush()
  }

  private static func flush() {
    let text = report.joined(separator: "\n") + "\n"
    // With no-container the app is not bound to a sandbox, so the usual temporary
    // directory is not necessarily writable. Every candidate that exists is tried.
    let candidates: [URL] = [
      URL(fileURLWithPath: "/var/mobile/Library/Logs/\(reportName)"),
      URL(fileURLWithPath: "/var/mobile/\(reportName)"),
      URL(fileURLWithPath: "/tmp/\(reportName)"),
      URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(reportName),
      FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
        .appendingPathComponent(reportName),
      URL(fileURLWithPath: "/var/jb/Applications/\(reportName)"),
    ].compactMap { $0 }
    for url in candidates {
      do {
        try text.write(to: url, atomically: true, encoding: .utf8)
        return
      } catch {
        continue
      }
    }
  }

  // MARK: - Checks

  /// What does the system think about the network? This is the same information the
  /// URLSession error carries in `_NSURLErrorNWPathKey`.
  private static func probePathMonitor() async {
    append("=== 1. NWPathMonitor ===")
    let monitor = NWPathMonitor()
    let queue = DispatchQueue(label: "amperfy.probe.path")
    let result: String = await withCheckedContinuation { continuation in
      // the path handler runs on `queue`, so the guard flag has to be synchronised
      let hasResumed = OSAllocatedUnfairLock(initialState: false)
      monitor.pathUpdateHandler = { path in
        let alreadyResumed = hasResumed.withLock { resumed -> Bool in
          if resumed { return true }
          resumed = true
          return false
        }
        guard !alreadyResumed else { return }
        var lines: [String] = []
        lines.append("status: \(path.status == .satisfied ? "satisfied" : path.status == .unsatisfied ? "UNSATISFIED" : "requiresConnection")")
        lines.append("isExpensive: \(path.isExpensive)")
        lines.append("isConstrained: \(path.isConstrained)")
        lines.append("usesInterfaceTypes: \(path.availableInterfaces.map(\.type.debugDescription).joined(separator: ", "))")
        lines.append("supportsDNS: \(path.supportsDNS)")
        lines.append("supportsIPv4: \(path.supportsIPv4)")
        lines.append("supportsIPv6: \(path.supportsIPv6)")
        continuation.resume(returning: lines.joined(separator: "\n"))
      }
      monitor.start(queue: queue)
    }
    append(result)
    monitor.cancel()
    append("")
  }

  /// Resolves the host with getaddrinfo, which bypasses URLSession.
  private static func probeDNS() async {
    append("=== 2. getaddrinfo (DNS) ===")
    for host in ["ocr.wanshengcloud.com", "www.apple.com"] {
      var hints = addrinfo()
      hints.ai_family = AF_UNSPEC
      hints.ai_socktype = SOCK_STREAM
      var info: UnsafeMutablePointer<addrinfo>?
      let status = getaddrinfo(host, "8000", &hints, &info)
      if status == 0, let info {
        var addresses: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = info
        while let current = cursor {
          if let sockaddr = current.pointee.ai_addr {
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(
              sockaddr,
              current.pointee.ai_addrlen,
              &buffer,
              socklen_t(buffer.count),
              nil,
              0,
              NI_NUMERICHOST
            ) == 0 {
              addresses.append(String(cString: buffer))
            }
          }
          cursor = current.pointee.ai_next
        }
        freeaddrinfo(info)
        append("  \(host): OK -> \(addresses.joined(separator: ", "))")
      } else {
        let message = String(cString: gai_strerror(status))
        append("  \(host): FAILED status=\(status) (\(message)) errno=\(errno)")
      }
    }
    append("")
  }

  /// The call the app itself uses for the login probe would be a download task; a
  /// data task is the simpler reference.
  private static func probeDataTask(urlString: String) async {
    append("=== 3. URLSession dataTask \(urlString) ===")
    guard let url = URL(string: urlString) else {
      append("  invalid url")
      return
    }
    var request = URLRequest(url: url)
    request.timeoutInterval = 15
    let config = URLSessionConfiguration.default
    config.timeoutIntervalForRequest = 15
    let session = URLSession(configuration: config)
    let outcome: String = await withCheckedContinuation { continuation in
      let task = session.dataTask(with: request) { data, response, error in
        continuation.resume(returning: describe(data: data, response: response, error: error))
      }
      task.resume()
    }
    append(outcome)
    session.invalidateAndCancel()
    append("")
  }

  private static func probeDownloadTask(urlString: String) async {
    append("=== 4. URLSession downloadTask \(urlString) ===")
    guard let url = URL(string: urlString) else {
      append("  invalid url")
      return
    }
    var request = URLRequest(url: url)
    request.timeoutInterval = 15
    let config = URLSessionConfiguration.default
    config.timeoutIntervalForRequest = 15
    let session = URLSession(configuration: config)
    let outcome: String = await withCheckedContinuation { continuation in
      let task = session.downloadTask(with: request) { location, response, error in
        var description = describe(data: nil, response: response, error: error)
        if let location {
          description += "\n  tempFile: \(location.path)"
        }
        continuation.resume(returning: description)
      }
      task.resume()
    }
    append(outcome)
    session.invalidateAndCancel()
    append("")
  }

  /// A raw TCP connection bypasses CFNetwork's policy layer for the request itself,
  /// which tells whether the transport works at all.
  private static func probeRawTCP(host: String, port: UInt16) async {
    append("=== 5. NWConnection TCP \(host):\(port) ===")
    let connection = NWConnection(
      host: NWEndpoint.Host(host),
      port: NWEndpoint.Port(rawValue: port) ?? .https,
      using: .tcp
    )
    let outcome: String = await withCheckedContinuation { continuation in
      // the handlers below run on different queues, so the flag is synchronised
      let hasResumed = OSAllocatedUnfairLock(initialState: false)
      let finish: @Sendable (String) -> () = { text in
        let alreadyResumed = hasResumed.withLock { resumed -> Bool in
          if resumed { return true }
          resumed = true
          return false
        }
        guard !alreadyResumed else { return }
        continuation.resume(returning: text)
      }
      connection.stateUpdateHandler = { state in
        switch state {
        case .ready:
          finish("  READY (transport works)")
        case let .waiting(error):
          finish("  WAITING: \(error)")
        case let .failed(error):
          finish("  FAILED: \(error)")
        case .cancelled:
          finish("  CANCELLED")
        default:
          break
        }
      }
      connection.start(queue: .global())
      DispatchQueue.global().asyncAfter(deadline: .now() + 12) {
        finish("  TIMEOUT after 12s")
        connection.cancel()
      }
    }
    append(outcome)
    connection.cancel()
    append("")
  }

  private static func describe(data: Data?, response: URLResponse?, error: Error?) -> String {
    if let error {
      let nsError = error as NSError
      var lines: [String] = []
      lines.append("  RESULT: error")
      lines.append("  domain: \(nsError.domain) code: \(nsError.code)")
      lines.append("  localized: \(error.localizedDescription)")
      if let urlError = error as? URLError {
        lines.append("  urlErrorCode: \(urlError.code) raw=\(urlError.errorCode)")
        lines.append("  failingURL: \(urlError.failingURL?.absoluteString ?? "-")")
      }
      if let underlying = nsError.userInfo[NSUnderlyingErrorKey] {
        lines.append("  underlying: \(underlying)")
      }
      return lines.joined(separator: "\n")
    }
    var lines: [String] = []
    if let http = response as? HTTPURLResponse {
      lines.append("  RESULT: HTTP \(http.statusCode)")
      lines.append("  headers: \(http.allHeaderFields)")
    } else {
      lines.append("  RESULT: no error, no HTTP response")
    }
    if let data {
      lines.append("  bytes: \(data.count)")
    }
    return lines.joined(separator: "\n")
  }
}

// MARK: - NWInterface.InterfaceType description

extension NWInterface.InterfaceType {
  fileprivate var debugDescription: String {
    switch self {
    case .wifi: return "wifi"
    case .cellular: return "cellular"
    case .wiredEthernet: return "wired"
    case .loopback: return "loopback"
    case .other: return "other"
    @unknown default: return "unknown"
    }
  }
}
