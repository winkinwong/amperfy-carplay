//
//  TabBarModernTabs.swift
//  Amperfy
//
//  Copyright (c) 2026 Maximilian Bauer. All rights reserved.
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

// MARK: - TabBarModernTabs

/// Owns everything that only exists on iOS 18+: `UITab`, `UITabGroup` and `UISearchTab`.
///
/// This type is separate from `TabBarVC` because Swift does not allow `@available` on
/// stored properties: keeping the iOS 18 objects here lets `TabBarVC` compile on iOS 17
/// while the iOS 18 path stays byte-for-byte the same behaviour as before.
@available(iOS 18.0, *)
@MainActor
final class TabBarModernTabs {
  private unowned let tabBarVC: TabBarVC
  private let account: Account

  private var libraryGroup: UITabGroup?
  private var searchTab: UISearchTab?
  private var homeTab: UITab?

  init(tabBarVC: TabBarVC, account: Account) {
    self.tabBarVC = tabBarVC
    self.account = account
  }

  private var appDelegate: AppDelegate { (UIApplication.shared.delegate as! AppDelegate) }

  // MARK: - Building the tabs

  func applyToTabBar() {
    var fixTabs = [UITab]()

    let searchTab = UISearchTab { _ in
      OfflineIndicatingNavigationController(
        rootViewController: TabNavigatorItem.search
          .getController(account: self.account)
      )
    }
    // automaticallyActivatesSearch is iOS 26 only
    if #available(iOS 26.0, macCatalyst 26.0, *) {
      searchTab.automaticallyActivatesSearch = true
    }
    fixTabs.append(searchTab)
    self.searchTab = searchTab

    let homeTab = UITab(
      title: TabNavigatorItem.home.title,
      image: TabNavigatorItem.home.icon,
      identifier: "Tabs.\(TabNavigatorItem.home.title)"
    ) { _ in
      OfflineIndicatingNavigationController(
        rootViewController: TabNavigatorItem.home
          .getController(account: self.account)
      )
    }
    fixTabs.append(homeTab)
    self.homeTab = homeTab

    // all library tabs in the order arranged by the user, the ones not in use are hidden
    let librarySettings = appDelegate.storage.settings.accounts
      .getSetting(account.info).read
      .libraryDisplaySettings
    let libraryTabs = librarySettings.order
      .compactMap { item in
        let tab = UITab(
          title: item.displayName,
          image: item.image,
          identifier: "Tabs.\(item.displayName)"
        ) { _ in
          item.controller(
            account: self.account,
            settings: self.appDelegate.storage.settings
          )
        }
        tab.allowsHiding = true
        tab.isHiddenByDefault = !librarySettings.isVisible(libraryType: item)
        return tab
      }

    let libraryGroup = UITabGroup(
      title: "Library",
      image: .musicLibrary,
      identifier: "Tabs.Library",
      children: libraryTabs
    ) { _ in
      AppStoryboard.Main.segueToLibrary(account: self.account)
    }
    libraryGroup.managingNavigationController = OfflineIndicatingNavigationController()
    libraryGroup.allowsReordering = true
    fixTabs.append(libraryGroup)
    self.libraryGroup = libraryGroup

    tabBarVC.tabs = fixTabs
  }

  // MARK: - Navigation

  func selectHomeTab() {
    tabBarVC.selectedTab = homeTab
  }

  func push(vc: UIViewController) {
    guard let libraryGroup else { return }
    // Select the library first: changing the selection rebuilds the managed navigation stack,
    // which would otherwise drop a view controller pushed beforehand (no back button).
    if tabBarVC.selectedTab?.managingTabGroup !== libraryGroup,
       tabBarVC.selectedTab !== libraryGroup {
      tabBarVC.selectedTab = libraryGroup
    }
    libraryGroup.managingNavigationController?.pushViewController(vc, animated: true)
  }

  func pushLibraryCategory(vc: UIViewController) {
    guard let libraryGroup else { return }
    libraryGroup.managingNavigationController?.popToRootViewController(animated: false)
    push(vc: vc)
  }

  func pushTabCategory(tabCategory: TabNavigatorItem) {
    switch tabCategory {
    case .home:
      tabBarVC.selectedTab = homeTab
    case .search:
      tabBarVC.selectedTab = searchTab
    }
  }

  func displaySearch() {
    guard let searchTab else { return }
    tabBarVC.visualizePopupPlayer(direction: .close, animated: true) {
      self.tabBarVC.selectedTab = searchTab
      searchTab.viewController?.navigationController?.popToRootViewController(animated: false)
      Task {
        try? await Task.sleep(nanoseconds: 500_000_000)
        if let searchTabVC = searchTab.viewController?.navigationController?
          .topViewController as? SearchVC {
          searchTabVC.activateSearchBar()
        }
      }
    }
  }

  // MARK: - Refreshing the library tabs

  func refresh() {
    guard let libraryGroup else { return }
    let config = appDelegate.storage.settings.accounts.getSetting(account.info).read
      .libraryDisplaySettings
    libraryGroup.displayOrderIdentifiers = config.order.compactMap { "Tabs.\($0.displayName)" }
    for tab in libraryGroup.displayOrder {
      guard let item = LibraryDisplayType.createByDisplayName(name: tab.title) else { continue }
      if let _ = config.inUse.first(where: { $0 == item }) {
        tab.isHidden = false
      } else {
        tab.isHidden = true
      }
    }
  }

  func handleTabEditingEnded() {
    var order = [LibraryDisplayType]()
    var visibleItems = Set<LibraryDisplayType>()
    guard let libraryGroup else { return }
    // display order contains the hidden tabs too -> keep their position
    for tab in libraryGroup.displayOrder {
      guard let item = LibraryDisplayType.createByDisplayName(name: tab.title) else { continue }
      order.append(item)
      if !tab.isHidden {
        visibleItems.insert(item)
      }
    }
    appDelegate.storage.settings.accounts
      .updateSetting(account.info) { accountSettings in
        accountSettings.libraryDisplaySettings = LibraryDisplaySettings(
          order: order,
          inUse: visibleItems
        )
      }
    NotificationCenter.default.post(name: .LibraryItemsChanged, object: nil, userInfo: nil)
  }
}
