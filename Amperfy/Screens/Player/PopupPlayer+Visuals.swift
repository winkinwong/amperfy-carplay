//
//  PopupPlayer+Visuals.swift
//  Amperfy
//
//  Created by Maximilian Bauer on 11.02.24.
//  Copyright (c) 2024 Maximilian Bauer. All rights reserved.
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

extension PopupPlayerVC {
  func refresh() {
    refreshContextQueueSectionHeader()
    refreshUserQueueSectionHeader()
    refreshCellMasks()
    refreshCellsContent()
    refreshCurrentlyPlayingInfoView()
  }

  func refreshCurrentlyPlayingInfoView() {
    refreshBackgroundItemArtwork()
    largeCurrentlyPlayingView?.refresh()
    for visibleCell in tableView.visibleCells {
      if let currentlyPlayingCell = visibleCell as? CurrentlyPlayingTableCell {
        currentlyPlayingCell.refresh()
        break
      }
    }
  }

  func refreshCurrentlyPlayingArtworks() {
    refreshBackgroundItemArtwork()
    largeCurrentlyPlayingView?.refreshArtwork()
    for visibleCell in tableView.visibleCells {
      if let currentlyPlayingCell = visibleCell as? CurrentlyPlayingTableCell {
        currentlyPlayingCell.refreshArtwork()
        break
      }
    }
  }

  func refreshOptionButton(button: UIButton, rootView: UIViewController?) {
    var config = UIButton.Configuration.playerRound()
    config.image = .ellipsis
    config.baseForegroundColor = .label
    button.isEnabled = true
    button.configuration = config
    button.accessibilityLabel = "Options"

    if let currentlyPlaying = appDelegate.player.currentlyPlaying,
       let rootView = rootView {
      button.showsMenuAsPrimaryAction = true
      button.menu = UIMenu.lazyMenu {
        EntityPreviewActionBuilder(container: currentlyPlaying, on: rootView).createMenuActions()
      }
      button.isEnabled = true
    } else {
      button.isEnabled = false
    }
  }

  func refreshFavoriteButton(button: UIButton) {
    var config = UIButton.Configuration.playerRound()
    switch player.playerMode {
    case .music:
      if let playableInfo = player.currentlyPlaying,
         playableInfo.isSong {
        config.image = playableInfo.isFavorite ? .heartFill : .heartEmpty
        button.accessibilityLabel = playableInfo
          .isFavorite ? "Remove from Favorites" : "Add to Favorites"
        config.baseForegroundColor = appDelegate.storage.settings.user
          .isOnlineMode ? .redHeart : .label
        button.isEnabled = appDelegate.storage.settings.user.isOnlineMode
      } else if let playableInfo = player.currentlyPlaying,
                let radio = playableInfo.asRadio {
        config.image = .followLink
        button.accessibilityLabel = "Open Radio Website"
        config.baseForegroundColor = .label
        button.isEnabled = radio.siteURL != nil
      } else {
        config.image = .heartEmpty
        button.accessibilityLabel = "Add to Favorites"
        config.baseForegroundColor = .redHeart
        button.isEnabled = false
      }
    case .podcast:
      config.image = .info
      button.accessibilityLabel = "Podcast Info"
      config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(scale: .large)
      config.baseForegroundColor = .label
      button.isEnabled = true
    }
    button.isSymbolAnimationEnabled = true
    button.configuration = config
  }

  func refreshBackgroundItemArtwork() {
    var artwork: UIImage?
    var themePreference: ThemePreference = appDelegate.storage.settings.accounts.activeSetting.read
      .themePreference
    if let playableInfo = player.currentlyPlaying, let accountInfo = playableInfo.account?.info {
      themePreference = appDelegate.storage.settings.accounts.getSetting(accountInfo).read
        .themePreference
      artwork = LibraryEntityImage.getImageToDisplayImmediately(
        libraryEntity: playableInfo,
        themePreference: themePreference,
        artworkDisplayPreference: appDelegate.storage.settings.accounts.getSetting(accountInfo).read
          .artworkDisplayPreference,
        useCache: true
      )
    } else {
      switch player.playerMode {
      case .music:
        artwork = .getGeneratedArtwork(
          theme: themePreference,
          artworkType: .song
        )
      case .podcast:
        artwork = .getGeneratedArtwork(
          theme: themePreference,
          artworkType: .podcastEpisode
        )
      }
    }
    guard let artwork = artwork else { return }
    backgroundImage.image = artwork
    artworkGradientColors = artwork.dominantColorsWithoutCoreImage(max: 2) ?? [
      themePreference.asColor,
      UIColor.systemBackground,
    ]
    applyGradientBackground()
  }

  internal func applyGradientBackground() {
    let colors = artworkGradientColors.compactMap { $0.cgColor }
    // remove existing gradient layer
    backgroundImage.layer.sublayers?.forEach { layer in
      if layer is CAGradientLayer {
        layer.removeFromSuperlayer()
      }
    }
    let gradientLayer = CAGradientLayer()
    gradientLayer.frame = backgroundImage.bounds
    gradientLayer.colors = colors
    gradientLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
    gradientLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
    backgroundImage.layer.insertSublayer(gradientLayer, at: 0)
  }

  @objc
  internal func downloadFinishedSuccessful(notification: Notification) {
    guard let downloadNotification = DownloadNotification.fromNotification(notification),
          let curPlayable = player.currentlyPlaying
    else { return }
    if curPlayable.uniqueID == downloadNotification.id {
      Task { @MainActor in
        refreshBackgroundItemArtwork()
      }
    }
    if let artwork = curPlayable.artwork,
       artwork.uniqueID == downloadNotification.id {
      Task { @MainActor in
        refreshBackgroundItemArtwork()
      }
    }
  }

  func adjustLayoutMargins() {
    view.layoutMargins = UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 0.0)
  }
}

// MARK: - Dominant colours without Core Image

extension UIImage {
  /// Returns the most frequent colours of the image, sampled from a downscaled
  /// bitmap.
  ///
  /// `DominantColors.dominantColors(max:)` goes through `CIContext()`, which builds a
  /// GL context by default. That call crashes with SIGSEGV inside
  /// `CI::GLContext::GLContext` on this iOS 17 device, so the player died as soon as
  /// the popup was opened. Reading the pixels directly avoids Core Image entirely.
  func dominantColorsWithoutCoreImage(max: Int) -> [UIColor]? {
    guard max > 0, size.width > 0, size.height > 0 else { return nil }

    // sample a small bitmap: enough for the dominant colours, cheap to build
    let sampleSize = 32
    var pixels = [UInt8](repeating: 0, count: sampleSize * sampleSize * 4)
    guard let context = CGContext(
      data: &pixels,
      width: sampleSize,
      height: sampleSize,
      bitsPerComponent: 8,
      bytesPerRow: sampleSize * 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ), let cgImage = cgImage else { return nil }

    context.interpolationQuality = .low
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

    // bucket the colours so near-identical shades count as one
    var buckets: [Int: (count: Int, r: Int, g: Int, b: Int)] = [:]
    let step = 4 * 4 // 4 bytes per pixel, sample every 4th pixel
    var index = 0
    while index + 3 < pixels.count {
      let r = Int(pixels[index])
      let g = Int(pixels[index + 1])
      let b = Int(pixels[index + 2])
      index += step
      // skip transparent and near-black/near-white pixels, they dominate photos
      let brightness = (r * 299 + g * 587 + b * 114) / 1000
      if brightness < 24 || brightness > 232 { continue }
      let key = (r / 32) << 10 | (g / 32) << 5 | (b / 32)
      if var existing = buckets[key] {
        existing.count += 1
        existing.r += r
        existing.g += g
        existing.b += b
        buckets[key] = existing
      } else {
        buckets[key] = (1, r, g, b)
      }
    }

    let sorted = buckets.values.sorted { $0.count > $1.count }
    guard !sorted.isEmpty else { return nil }

    let colors = sorted.prefix(max).map { bucket -> UIColor in
      UIColor(
        red: CGFloat(bucket.r / bucket.count) / 255.0,
        green: CGFloat(bucket.g / bucket.count) / 255.0,
        blue: CGFloat(bucket.b / bucket.count) / 255.0,
        alpha: 1.0
      )
    }
    // a gradient needs at least two stops
    if colors.count == 1, let only = colors.first {
      return [only, .systemBackground]
    }
    return colors
  }
}
