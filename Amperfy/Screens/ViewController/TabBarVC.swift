//
//  TabBarVC.swift
//  Amperfy
//
//  Created by Maximilian Bauer on 09.03.19.
//  Copyright (c) 2019 Maximilian Bauer. All rights reserved.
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
import UIKit

// MARK: - TabBarVC

/// Main window host on iOS.
///
/// iOS 18 introduced `UITab` / `UITabGroup` / `UITabAccessory`, iOS 26 added the floating
/// tab accessory the mini player lives in. iOS 17 has neither, so the tab bar and the mini
/// player are built the "classic" way there. Both paths are kept in this class, but every
/// iOS 18+ type lives in `TabBarModernTabs` and is only touched inside `#available` blocks:
/// Swift does not allow `@available` on stored properties.
class TabBarVC: UITabBarController {
  private let account: Account

  /// Holds the iOS 18+ tab objects. Typed `AnyObject?` on purpose: a stored property
  /// cannot be annotated with `@available`, so the concrete type is only used inside
  /// `#available(iOS 18.0, *)` blocks.
  private var modernTabs: AnyObject?

  /// The tab that hosts the library (iOS 17 only). On iOS 18+ the library is a `UITabGroup`.
  private var legacyLibraryNavigationController: OfflineIndicatingNavigationController?
  /// Search tab (iOS 17 only).
  private var legacySearchNavigationController: OfflineIndicatingNavigationController?

  init(account: Account) {
    self.account = account
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private var welcomePopupPresenter = WelcomePopupPresenter()
  var miniPlayer: MiniPlayerView?

  override func viewDidLoad() {
    super.viewDidLoad()
    delegate = self

    if #available(iOS 18.0, *) {
      let modernTabs = TabBarModernTabs(tabBarVC: self, account: account)
      modernTabs.applyToTabBar()
      self.modernTabs = modernTabs
    } else {
      configureLegacyTabs()
    }

    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleLibraryItemsChanged(notification:)),
      name: .LibraryItemsChanged,
      object: nil
    )

    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleAutoCollapseToolbarPlayer(notification:)),
      name: .autoCollapseToolbarPlayerChanged,
      object: nil
    )

    configureMiniPlayer()

    if #available(iOS 26.0, macCatalyst 26.0, *) {
      applyToolbarPlayerCollapseMode()
    }

    registerForTraitChanges(
      [UITraitUserInterfaceStyle.self, UITraitHorizontalSizeClass.self],
      handler: { (self: Self, previousTraitCollection: UITraitCollection) in
        self.miniPlayer?
          .refreshForTraitChange(horizontalSizeClass: self.traitCollection.horizontalSizeClass)
        self.configureTraitChangesForMiniPlayer()
      }
    )

    if appDelegate.storage.settings.user.isOfflineMode {
      appDelegate.eventLogger.info(topic: "Reminder", message: "Offline Mode is active.")
    }
  }

  // MARK: - Legacy (iOS 17) tab bar

  /// iOS 17 has no `UITab` / `UITabGroup`: build the classic three tab layout
  /// (Search, Home, Library) with `tabBarItem`s instead.
  private func configureLegacyTabs() {
    let searchNav = OfflineIndicatingNavigationController(
      rootViewController: TabNavigatorItem.search.getController(account: account)
    )
    searchNav.tabBarItem = UITabBarItem(
      title: TabNavigatorItem.search.title,
      image: TabNavigatorItem.search.icon,
      selectedImage: nil
    )

    let homeNav = OfflineIndicatingNavigationController(
      rootViewController: TabNavigatorItem.home.getController(account: account)
    )
    homeNav.tabBarItem = UITabBarItem(
      title: TabNavigatorItem.home.title,
      image: TabNavigatorItem.home.icon,
      selectedImage: nil
    )

    let libraryNav = OfflineIndicatingNavigationController(
      rootViewController: AppStoryboard.Main.segueToLibrary(account: account)
    )
    libraryNav.tabBarItem = UITabBarItem(
      title: "Library",
      image: .musicLibrary,
      selectedImage: nil
    )

    legacySearchNavigationController = searchNav
    legacyLibraryNavigationController = libraryNav

    viewControllers = [searchNav, homeNav, libraryNav]
    selectedIndex = 1 // Home, like on iOS 18+
  }

  // MARK: - Mini player hosting

  /// iOS 26 puts the mini player into the floating tab accessory. iOS 17 has no such
  /// concept, so the mini player is added as a plain subview pinned above the tab bar.
  private func configureMiniPlayer() {
    let miniPlayer = MiniPlayerView(player: appDelegate.player)
    miniPlayer.configureForiOS()
    self.miniPlayer = miniPlayer

    if #available(iOS 26.0, macCatalyst 26.0, *) {
      miniPlayer.glassContainer.translatesAutoresizingMaskIntoConstraints = false
      let accessory = UITabAccessory(contentView: miniPlayer.glassContainer)
      bottomAccessory = accessory

      heightConstraint = miniPlayer.glassContainer.heightAnchor.constraint(equalToConstant: 48.0)
      heightConstraint?.isActive = true
      compactWidthConstraint = miniPlayer.glassContainer.widthAnchor
        .constraint(equalTo: miniPlayer.glassContainer.superview!.widthAnchor)

      miniPlayer.tabAccessoryTraitChangeCB = configureTraitChangesForMiniPlayer
      configureTraitChangesForMiniPlayer()
    } else {
      configureLegacyMiniPlayerHost(miniPlayer: miniPlayer)
    }
  }

  /// Pins the mini player above the tab bar and reserves the matching space through
  /// `getSafeAreaExtension()`, which `extendSafeAreaToAccountForMiniPlayer()` already
  /// applies to every scrolling screen.
  private func configureLegacyMiniPlayerHost(miniPlayer: MiniPlayerView) {
    let container = miniPlayer.glassContainer
    container.translatesAutoresizingMaskIntoConstraints = false
    // the tab accessory rounds the mini player on iOS 26; as a plain subview it needs
    // the rounding itself
    GlassCompat.applyCorners(to: container, radius: 24)
    view.addSubview(container)

    legacyMiniPlayerLeadingConstraint = container.leadingAnchor.constraint(
      equalTo: view.safeAreaLayoutGuide.leadingAnchor,
      constant: 8
    )
    legacyMiniPlayerTrailingConstraint = container.trailingAnchor.constraint(
      equalTo: view.safeAreaLayoutGuide.trailingAnchor,
      constant: -8
    )
    legacyMiniPlayerBottomConstraint = container.bottomAnchor.constraint(
      equalTo: tabBar.topAnchor,
      constant: -8
    )
    legacyMiniPlayerHeightConstraint = container.heightAnchor.constraint(equalToConstant: 48)

    NSLayoutConstraint.activate([
      legacyMiniPlayerLeadingConstraint!,
      legacyMiniPlayerTrailingConstraint!,
      legacyMiniPlayerBottomConstraint!,
      legacyMiniPlayerHeightConstraint!,
    ])

    // the tab bar must not cover the mini player while the content scrolls underneath
    view.bringSubviewToFront(container)
  }

  private var legacyMiniPlayerLeadingConstraint: NSLayoutConstraint?
  private var legacyMiniPlayerTrailingConstraint: NSLayoutConstraint?
  private var legacyMiniPlayerBottomConstraint: NSLayoutConstraint?
  private var legacyMiniPlayerHeightConstraint: NSLayoutConstraint?

  private func mainContent() -> UIView {
    // Attempt to find the main content view controller's view if the sidebar is visible.
    // Fallback to self.view.safeAreaLayoutGuide.leadingAnchor otherwise.
    if traitCollection.horizontalSizeClass == .regular, let selectedViewController {
      return selectedViewController.view
    }
    return view
  }

  var centerConstraint: NSLayoutConstraint?
  var regularWidthConstraint: NSLayoutConstraint?
  var heightConstraint: NSLayoutConstraint?
  var compactWidthConstraint: NSLayoutConstraint?

  /// iOS 26 only: sizes the mini player for the tab accessory slot.
  func configureTraitChangesForMiniPlayer() {
    guard let miniPlayer else { return }
    guard #available(iOS 26.0, macCatalyst 26.0, *) else { return }

    let isInline = miniPlayer.glassContainer.traitCollection.tabAccessoryEnvironment == .inline

    if traitCollection.horizontalSizeClass == .regular {
      centerConstraint = miniPlayer.glassContainer.safeAreaLayoutGuide.centerXAnchor.constraint(
        equalTo: mainContent().safeAreaLayoutGuide.centerXAnchor,
        constant: 0
      )
      let mainContentView = mainContent()
      var playerWidth = mainContentView.frame.width - mainContentView.safeAreaInsets
        .left - mainContentView.safeAreaInsets.right
      playerWidth = min(playerWidth, 600)
      compactWidthConstraint?.isActive = false
      regularWidthConstraint?.isActive = false
      regularWidthConstraint = miniPlayer.glassContainer.widthAnchor
        .constraint(equalToConstant: playerWidth)
      regularWidthConstraint?.isActive = true
      centerConstraint?.isActive = true
      heightConstraint?.constant = 60.0
    } else if isInline {
      heightConstraint?.constant = 48.0
      centerConstraint?.isActive = false
      regularWidthConstraint?.isActive = false
      compactWidthConstraint?.isActive = true
    } else {
      heightConstraint?.constant = 48.0
      centerConstraint?.isActive = false
      regularWidthConstraint?.isActive = false
      compactWidthConstraint?.isActive = true
    }

    miniPlayer.glassContainer.setNeedsLayout()
    miniPlayer.glassContainer.layoutIfNeeded()
  }

  override func viewWillLayoutSubviews() {
    super.viewWillLayoutSubviews()
    configureTraitChangesForMiniPlayer()
    if let miniPlayerContainer = miniPlayer?.glassContainer {
      view.bringSubviewToFront(miniPlayerContainer)
    }
  }

  override func viewIsAppearing(_ animated: Bool) {
    super.viewIsAppearing(animated)
    refresh()
    if #available(iOS 18.0, *) {
      (modernTabs as? TabBarModernTabs)?.selectHomeTab()
    } else {
      selectedIndex = 1
    }
    welcomePopupPresenter.displayInfoPopupsIfNeeded()
  }

  @objc
  func handleLibraryItemsChanged(notification: Notification) {
    refresh()
  }

  @objc
  func handleAutoCollapseToolbarPlayer(notification: Notification) {
    applyToolbarPlayerCollapseMode()
  }

  func applyToolbarPlayerCollapseMode() {
    guard #available(iOS 26.0, macCatalyst 26.0, *) else { return }
    tabBarMinimizeBehavior = appDelegate.storage.settings.user
      .isToolbarPlayerAutoCollapse ? .onScrollDown : .never
  }

  /// On iOS 17 the library is a single list, so the user's library order is applied by
  /// `LibraryVC` itself. On iOS 18+ the order and visibility of the library tabs is
  /// owned by `TabBarModernTabs`.
  func refresh() {
    guard #available(iOS 18.0, *) else { return }
    (modernTabs as? TabBarModernTabs)?.refresh()
  }

  public func push(vc: UIViewController) {
    if #available(iOS 18.0, *) {
      (modernTabs as? TabBarModernTabs)?.push(vc: vc)
    } else {
      pushLegacy(vc: vc)
    }
  }

  /// iOS 17: push onto the currently selected tab so the user stays where they are.
  /// Falls back to the library tab when the current tab has no navigation stack.
  private func pushLegacy(vc: UIViewController) {
    let currentNav = (selectedViewController as? UINavigationController)
    if let currentNav {
      currentNav.pushViewController(vc, animated: true)
    } else if let libraryNav = legacyLibraryNavigationController {
      selectedIndex = 2
      libraryNav.pushViewController(vc, animated: true)
    }
  }
}

// MARK: UITabBarControllerDelegate

extension TabBarVC: UITabBarControllerDelegate {
  @available(iOS 18.0, *)
  func tabBarControllerDidEndEditing(_ tabBarController: UITabBarController) {
    (modernTabs as? TabBarModernTabs)?.handleTabEditingEnded()
  }
}

// MARK: MainSceneHostingViewController

extension TabBarVC: MainSceneHostingViewController {
  public func pushNavLibrary(vc: UIViewController) {
    push(vc: vc)
  }

  public func pushLibraryCategory(vc: UIViewController) {
    if #available(iOS 18.0, *) {
      (modernTabs as? TabBarModernTabs)?.pushLibraryCategory(vc: vc)
    } else {
      guard let libraryNav = legacyLibraryNavigationController else { return }
      selectedIndex = 2
      libraryNav.popToRootViewController(animated: false)
      libraryNav.pushViewController(vc, animated: true)
    }
  }

  func pushTabCategory(tabCategory: TabNavigatorItem) {
    if #available(iOS 18.0, *) {
      (modernTabs as? TabBarModernTabs)?.pushTabCategory(tabCategory: tabCategory)
    } else {
      switch tabCategory {
      case .home:
        selectedIndex = 1
      case .search:
        selectedIndex = 0
      }
    }
    configureTraitChangesForMiniPlayer()
  }

  func displaySearch() {
    if #available(iOS 18.0, *) {
      (modernTabs as? TabBarModernTabs)?.displaySearch()
    } else {
      displayLegacySearch()
    }
  }

  private func displayLegacySearch() {
    guard let searchNav = legacySearchNavigationController else { return }
    visualizePopupPlayer(direction: .close, animated: true) {
      self.selectedIndex = 0
      searchNav.popToRootViewController(animated: false)
      Task {
        try? await Task.sleep(nanoseconds: 500_000_000)
        if let searchVC = searchNav.topViewController as? SearchVC {
          searchVC.activateSearchBar()
        }
      }
    }
  }

  func getSafeAreaExtension() -> CGFloat {
    if #available(iOS 26.0, macCatalyst 26.0, *) {
      return 0.0
    }
    // reserve the space the legacy mini player occupies above the tab bar
    guard let height = legacyMiniPlayerHeightConstraint?.constant,
          let bottom = legacyMiniPlayerBottomConstraint?.constant
    else { return 0.0 }
    return height - bottom
  }
}
