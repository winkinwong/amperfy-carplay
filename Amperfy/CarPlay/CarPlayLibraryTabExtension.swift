//
//  CarPlayLibraryTabExtension.swift
//  Amperfy
//
//  Created by Maximilian Bauer on 02.01.26.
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
import CarPlay
import CoreData
import Foundation

extension LibraryDisplayType {
  fileprivate var isVisibleInCarPlay: Bool {
    switch self {
    case .albums, .artists, .favoriteAlbums, .favoriteArtists, .favoriteSongs, .genres,
         .newestAlbums,
         .podcasts,
         .radios, .recentAlbums:
      return true
    case .directories, .downloads, .songs:
      return false
    case .playlists:
      return false // playlists have their own tab
    }
  }
}

extension CarPlaySceneDelegate {
  static let switchAccountTitle = "Switch Account"
  static let continuePlaybackMusicTitle = "Continue Music"
  static let continuePlaybackPodcastTitle = "Continue Podcasts"
  static let playRandomAlbumsTitle = "Albums"
  static let playRandomSongsTitle = "Songs"

  func createLibrarySections() -> [CPListSection] {
    let librarySections = [
      createQuickActionsSection(),
      createPlayRandomSection(),
      createLibraryNavigationTypeSection(),
    ].compactMap { $0 }

    return librarySections
  }

  func createLibraryTypeImageRowElement(type: LibraryDisplayType) -> CarPlayImageRowElement {
    let baseImage = type.image
    return CarPlayImageRowElement(
      image: UIImage.createArtwork(
        with: baseImage,
        iconSizeType: .small,
        theme: getPreference(activeAccountInfo).theme,
        lightDarkMode: traits.userInterfaceStyle.asModeType,
        switchColors: true
      ).carPlayImage(carTraitCollection: traits),
      title: type.displayName,
      subtitle: nil
    )
  }

  func createLibraryNavigationTypeSection() -> CPListSection {
    var libDisplayElements = [CarPlayImageRowElement]()
    for libDisplayType in appDelegate.storage.settings.accounts.getSetting(activeAccountInfo).read
      .libraryDisplaySettings.inUse {
      guard libDisplayType.isVisibleInCarPlay else { continue }
      let element = createLibraryTypeImageRowElement(type: libDisplayType)
      libDisplayElements.append(element)
    }
    let libDisplayItems = CarPlayImageRowCompat.makeItems(
      text: nil,
      elements: libDisplayElements,
      allowsMultipleLines: true,
      rowHandler: { _, completion in completion() },
      elementHandler: { [weak self] index, completion in
        guard let self,
              let selectedTitle = libDisplayElements.object(at: index)?.title,
              let displayType = LibraryDisplayType.createByDisplayName(name: selectedTitle)
        else { completion(); return }

        var sectionToDisplay: CPListTemplate?
        switch displayType {
        case .genres:
          sectionToDisplay = genresSection
        case .artists:
          sectionToDisplay = artistsSection
        case .albums:
          sectionToDisplay = albumsSection
        case .podcasts:
          sectionToDisplay = podcastSection
        case .favoriteSongs:
          sectionToDisplay = songsFavoriteSection
        case .favoriteAlbums:
          sectionToDisplay = albumsFavoriteSection
        case .favoriteArtists:
          sectionToDisplay = artistsFavoriteSection
        case .newestAlbums:
          sectionToDisplay = albumsNewestSection
        case .recentAlbums:
          sectionToDisplay = albumsRecentSection
        case .radios:
          sectionToDisplay = radioSection
        case .directories, .downloads, .playlists, .songs:
          break // do nothing
        }
        guard let sectionToDisplay else { completion(); return }

        Task { @MainActor in
          let _ = try? await interfaceController?
            .pushTemplate(sectionToDisplay, animated: true)
        }
        completion()
      }
    )
    let libDisplaySection = CPListSection(
      items: libDisplayItems,
      header: "Library",
      sectionIndexTitle: nil
    )
    return libDisplaySection
  }

  func createPlayRandomSection() -> CPListSection {
    var playRandomElements = [CarPlayImageRowElement]()
    let playRandomAlbumsItem = CarPlayImageRowElement(
      image: UIImage.createArtwork(
        with: UIImage.album,
        iconSizeType: .small,
        theme: getPreference(activeAccountInfo).theme,
        lightDarkMode: traits.userInterfaceStyle.asModeType,
        switchColors: true
      ).carPlayImage(carTraitCollection: traits),
      title: Self.playRandomAlbumsTitle,
      subtitle: nil
    )
    playRandomElements.append(playRandomAlbumsItem)
    let playRandomSongsItem = CarPlayImageRowElement(
      image: UIImage.createArtwork(
        with: UIImage.musicalNotes,
        iconSizeType: .small,
        theme: getPreference(activeAccountInfo).theme,
        lightDarkMode: traits.userInterfaceStyle.asModeType,
        switchColors: true
      ).carPlayImage(carTraitCollection: traits),
      title: Self.playRandomSongsTitle,
      subtitle: nil
    )
    playRandomElements.append(playRandomSongsItem)

    let playRandomItems = CarPlayImageRowCompat.makeItems(
      text: nil,
      elements: playRandomElements,
      allowsMultipleLines: false,
      rowHandler: { _, completion in completion() },
      elementHandler: { [weak self] index, completion in
        guard let self else { completion(); return }

        Task { @MainActor in
          if playRandomElements.object(at: index)?.title == Self.playRandomAlbumsTitle {
            triggerPlayRandomAlbums(onlyCached: false)
          }
          if playRandomElements.object(at: index)?.title == Self.playRandomSongsTitle {
            triggerPlayRandomSongsItem(onlyCached: false)
          }
        }
        completion()
      }
    )
    let playRandomSection = CPListSection(
      items: playRandomItems,
      header: "Play Random",
      sectionIndexTitle: nil
    )
    return playRandomSection
  }

  func createQuickActionsSection() -> CPListSection? {
    var quickActionElements = [CarPlayImageRowElement]()
    if appDelegate.player.musicItemCount > 0 {
      let item = CarPlayImageRowElement(
        image: UIImage.createArtwork(
          with: UIImage.musicalNotes,
          iconSizeType: .small,
          theme: getPreference(activeAccountInfo).theme,
          lightDarkMode: traits.userInterfaceStyle.asModeType,
          switchColors: true
        ).carPlayImage(carTraitCollection: traits),
        title: Self.continuePlaybackMusicTitle,
        subtitle: nil
      )
      quickActionElements.append(item)
    }
    if appDelegate.player.podcastItemCount > 0 {
      let item = CarPlayImageRowElement(
        image: UIImage.createArtwork(
          with: UIImage.podcast,
          iconSizeType: .small,
          theme: getPreference(activeAccountInfo).theme,
          lightDarkMode: traits.userInterfaceStyle.asModeType,
          switchColors: true
        ).carPlayImage(carTraitCollection: traits),
        title: Self.continuePlaybackPodcastTitle,
        subtitle: nil
      )
      quickActionElements.append(item)
    }
    if appDelegate.storage.settings.accounts.allAccounts.count > 1 {
      let switchAccountItem = CarPlayImageRowElement(
        image: UIImage.createArtwork(
          with: UIImage.userPerson,
          iconSizeType: .small,
          theme: getPreference(activeAccountInfo).theme,
          lightDarkMode: traits.userInterfaceStyle.asModeType,
          switchColors: true
        ).carPlayImage(carTraitCollection: traits),
        title: Self.switchAccountTitle,
        subtitle: nil
      )
      quickActionElements.append(switchAccountItem)
    }

    guard !quickActionElements.isEmpty else { return nil }

    let quickActionItems = CarPlayImageRowCompat.makeItems(
      text: nil,
      elements: quickActionElements,
      allowsMultipleLines: false,
      rowHandler: { _, completion in completion() },
      elementHandler: { [weak self] index, completion in
        guard let self else { completion(); return }
        let selectedTitle = quickActionElements.object(at: index)?.title

        Task { @MainActor in
          if selectedTitle == Self.switchAccountTitle {
            let _ = try? await interfaceController?
              .pushTemplate(accountSection, animated: true)
          }
          if selectedTitle == Self.continuePlaybackMusicTitle ||
            selectedTitle == Self.continuePlaybackPodcastTitle {
            if selectedTitle == Self.continuePlaybackMusicTitle,
               appDelegate.player.playerMode != .music {
              appDelegate.player.setPlayerMode(.music)
            } else if selectedTitle == Self.continuePlaybackPodcastTitle,
                      appDelegate.player.playerMode != .podcast {
              appDelegate.player.setPlayerMode(.podcast)
            }
            appDelegate.player.play()
            displayNowPlaying {}
          }
        }

        completion()
      }
    )
    let quickActionsSection = CPListSection(
      items: quickActionItems,
      header: "Quick Actions",
      sectionIndexTitle: nil
    )
    return quickActionsSection
  }

  func createAccountsSections() -> [CPListSection] {
    let accountInfos = appDelegate.storage.settings.accounts.allAccounts
    var items: [CPListItem] = []
    for accountInfo in accountInfos {
      let name = appDelegate.storage.settings.accounts.getSetting(accountInfo).read
        .loginCredentials?.username ?? ""
      let displayServerUrl = appDelegate.storage.settings.accounts.getSetting(accountInfo).read
        .loginCredentials?.displayServerUrl ?? ""
      let isActive = (accountInfo == activeAccountInfo)
      let item = CPListItem(
        text: name,
        detailText: displayServerUrl,
        image: UIImage.createArtwork(
          with: isActive ? UIImage.userCircleCheckmark : UIImage.userCircle(),
          iconSizeType: .big,
          theme: getPreference(accountInfo).theme,
          lightDarkMode: traits.userInterfaceStyle.asModeType,
          switchColors: true
        ).carPlayImage(carTraitCollection: traits),
        accessoryImage: nil,
        accessoryType: isActive ? .none : .disclosureIndicator
      )
      item.handler = { [weak self] _, completion in
        guard let self = self,
              appDelegate.storage.settings.accounts.active != accountInfo
        else { completion(); return }
        appDelegate.switchAccount(accountInfo: accountInfo)
        accountSection.updateSections(createAccountsSections())
        completion()
      }
      items.append(item)
    }
    return [CPListSection(items: items)]
  }
}
