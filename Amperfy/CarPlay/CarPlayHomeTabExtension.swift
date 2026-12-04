//
//  CarPlayHomeTabExtension.swift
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

extension CarPlaySceneDelegate {
  func updateHomeSections() {
    guard let sharedHome else { return }
    let alreadyCreatedData = homeRowData
    let requestedData = sharedHome.data
    guard alreadyCreatedData !=
      requestedData else {
      return
    }
    let homeItems = createHomeSectionItems()
    let homeSection = CPListSection(items: homeItems, header: nil, sectionIndexTitle: nil)
    homeTab.updateSections([homeSection])
  }

  /// Builds the items of the Home tab for every visible section.
  ///
  /// iOS 26 renders each section as an image grid; iOS 17 gets a flat list of items.
  func createHomeSectionItems() -> [CPListTemplateItem] {
    guard let sharedHome else { return [] }
    var items = [CPListTemplateItem]()
    for section in sharedHome.orderedVisibleSections {
      let elements = createHomeRowImageElements(section: section, isDetail: false)
      let sectionItems = CarPlayImageRowCompat.makeItems(
        text: section.title,
        elements: elements,
        allowsMultipleLines: false,
        rowHandler: { [weak self] _, completion in
          guard let self else { completion(); return }
          self.pushHomeSectionDetail(section: section)
          completion()
        },
        elementHandler: { [weak self] index, completion in
          guard let self else { completion(); return }
          self.handleHomeElementTap(section: section, index: index, completion: completion)
        }
      )
      items.append(contentsOf: sectionItems)
    }
    return items
  }

  /// Opens the "see all" view of a Home section.
  private func pushHomeSectionDetail(section: HomeSection) {
    let elements = createHomeRowImageElements(section: section, isDetail: true)
    let detailItems = CarPlayImageRowCompat.makeItems(
      text: section.isRandomSection ? "Refresh" : nil,
      elements: elements,
      allowsMultipleLines: true,
      rowHandler: { [weak self] _, completion in
        guard let self else { completion(); return }
        guard section.isRandomSection else { completion(); return }
        Task { @MainActor in
          await self.refreshHomeRandomSection(section: section)
          let refreshed = self.createHomeRowImageElements(section: section, isDetail: true)
          let refreshedItems = CarPlayImageRowCompat.makeItems(
            text: "Refresh",
            elements: refreshed,
            allowsMultipleLines: true,
            elementHandler: { [weak self] index, completion in
              guard let self else { completion(); return }
              self.handleHomeElementTap(
                section: section,
                index: index,
                completion: completion
              )
            }
          )
          if let template = self.interfaceController?.topTemplate as? CPListTemplate {
            template.updateSections([
              CPListSection(items: refreshedItems, header: nil, sectionIndexTitle: nil),
            ])
          }
          completion()
        }
      },
      elementHandler: { [weak self] index, completion in
        guard let self else { completion(); return }
        self.handleHomeElementTap(section: section, index: index, completion: completion)
      }
    )
    let detailListTemplate = CPListTemplate(
      title: section.title,
      sections: [CPListSection(items: detailItems, header: nil, sectionIndexTitle: nil)]
    )
    Task { @MainActor in
      let _ = try? await interfaceController?.pushTemplate(detailListTemplate, animated: true)
    }
  }

  private func refreshHomeRandomSection(section: HomeSection) async {
    guard let sharedHome else { return }
    switch section {
    case .randomAlbums:
      await sharedHome.updateRandomAlbums(isOfflineMode: isOfflineMode)
    case .randomArtists:
      await sharedHome.updateRandomArtists(isOfflineMode: isOfflineMode)
    case .randomGenres:
      await sharedHome.updateRandomGenres()
    case .randomSongs:
      await sharedHome.updateRandomSongs(isOfflineMode: isOfflineMode)
    case .lastTimePlayedPlaylists, .newestAlbums, .newestPodcastEpisodes, .podcasts, .radios,
         .recentlyPlayedAlbums:
      // do nothing
      break
    }
  }

  /// Handles a tap on a single artwork of a Home section.
  private func handleHomeElementTap(
    section: HomeSection,
    index: Int,
    completion: @escaping () -> ()
  ) {
    guard let selectedPlayable = sharedHome?.data[section]?.object(at: index)?.playableContainable
    else { completion(); return }
    Task { @MainActor in
      if !isOfflineMode {
        do {
          try await selectedPlayable.fetch(
            storage: self.appDelegate.storage,
            librarySyncer: self.appDelegate.getMeta(activeAccountInfo).librarySyncer,
            playableDownloadManager: self.appDelegate.getMeta(activeAccountInfo)
              .playableDownloadManager
          )
        } catch {
          // ignore online fetch in CarPlay
        }
      }
      if let album = selectedPlayable as? Album {
        let albumTemplate = createAlbumSongListTemplate(for: album, onlyCached: isOfflineMode)
        let _ = try? await interfaceController?.pushTemplate(albumTemplate, animated: true)
        completion()
      } else if let playlist = selectedPlayable as? Playlist {
        let playlistDetailTemplate = CPListTemplate(title: playlist.name, sections: [
          CPListSection(items: [CPListTemplateItem]()),
        ])
        playlistDetailSection = playlistDetailTemplate
        createPlaylistDetailFetchController(playlist: playlist)
        interfaceController?.pushTemplate(playlistDetailTemplate, animated: true, completion: nil)
        completion()
      } else {
        self.appDelegate.player.play(context: PlayContext(containable: selectedPlayable))
        displayNowPlaying {
          completion()
        }
      }
    }
  }

  /// The elements of a Home section, cached so the artwork download completion can
  /// refresh them in place.
  func createHomeRowImageElements(
    section: HomeSection,
    isDetail: Bool
  )
    -> [CarPlayImageRowElement] {
    guard let sharedHome else { return [] }

    let alreadyCreatedData = homeRowData[section]
    let requestedData = sharedHome.data[section]
    if !isDetail,
       alreadyCreatedData ==
       requestedData {
      return homeImageRowElements[section] ?? []
    }
    if !isDetail {
      homeRowData[section] = requestedData
    } else {
      for var container in homeArtworkUpdate {
        container.value.detailRow.removeAll()
      }
    }

    var imageRowElements = [CarPlayImageRowElement]()
    let items = requestedData ?? []
    for item in items {
      var image: UIImage?
      var artwork: Artwork?
      var entity: AbstractLibraryEntity?
      if let libEntity = item.playableContainable as? AbstractLibraryEntity {
        image = LibraryEntityImage.getImageToDisplayImmediately(
          libraryEntity: libEntity,
          themePreference: getPreference(activeAccountInfo).theme,
          artworkDisplayPreference: getPreference(activeAccountInfo).artworkDisplayPreference,
          useCache: false
        )
        if let entityArtwork = libEntity.artwork, let accountInfo = entityArtwork.account?.info {
          artwork = entityArtwork
          entity = libEntity
          // trigger download only once
          if homeArtworkUpdate[entityArtwork.uniqueID] == nil {
            appDelegate.getMeta(accountInfo).artworkDownloadManager.download(object: entityArtwork)
          }
        }
      }
      let displayImage = image?.carPlayImage(carTraitCollection: traits) ?? UIImage
        .getGeneratedArtwork(
          theme: getPreference(activeAccountInfo).theme,
          artworkType: item.playableContainable
            .getArtworkCollection(theme: getPreference(activeAccountInfo).theme).defaultArtworkType
        )

      let element = CarPlayImageRowElement(
        image: displayImage,
        title: item.playableContainable.name,
        subtitle: item.playableContainable.subtitle
      )
      if let artwork, let entity {
        if homeArtworkUpdate[artwork.uniqueID] == nil {
          homeArtworkUpdate[artwork.uniqueID] = EntityImageRowContainer(
            entity: entity,
            item: item,
            homeRow: isDetail ? [] : [element],
            detailRow: isDetail ? [element] : []
          )
        } else if isDetail {
          homeArtworkUpdate[artwork.uniqueID]?.detailRow.append(element)
        } else {
          homeArtworkUpdate[artwork.uniqueID]?.homeRow.append(element)
        }
      }
      imageRowElements.append(element)
    }
    if !isDetail {
      homeImageRowElements[section] = imageRowElements
    }
    return imageRowElements
  }
}
