//
//  CarPlayLyricsExtension.swift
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
import CarPlay
import CoreMedia
import Foundation
import UIKit

// MARK: - CarPlaySceneDelegate + Lyrics

extension CarPlaySceneDelegate {
  /// Number of lyric lines shown at once. CarPlay lists cannot scroll to a given row,
  /// so the visible excerpt is always windowed around the current line.
  static var lyricsWindowSize: Int { 5 }

  static let lyricsTemplateTitle = NSLocalizedString(
    "Lyrics",
    comment: "Title of the CarPlay lyrics template"
  )

  /// Creates the lyrics template and shows the current state.
  func createLyricsTemplate() -> CPListTemplate {
    let template = CPListTemplate(
      title: Self.lyricsTemplateTitle,
      sections: createLyricsSections()
    )
    return template
  }

  /// Pushes the lyrics template, reusing the existing one so the last rendered
  /// window is shown immediately.
  func displayLyrics() {
    let template = lyricsTemplate ?? createLyricsTemplate()
    lyricsTemplate = template
    updateLyricsSections(force: true)
    interfaceController?.pushTemplate(template, animated: true, completion: nil)
  }

  /// Rebuilds the template content. Cheap when the visible line did not change.
  func updateLyricsSections(force: Bool = false) {
    guard let template = lyricsTemplate else { return }
    // only refresh while the lyrics template is actually visible
    guard force || interfaceController?.topTemplate === template else { return }
    template.updateSections(createLyricsSections())
  }

  func createLyricsSections() -> [CPListSection] {
    let windowSize = Self.lyricsWindowSize

    guard let window = lyricsProvider.visibleLines(windowSize: windowSize) else {
      let emptyItem = CPListItem(text: "No Lyrics", detailText: nil)
      return [CPListSection(items: [emptyItem])]
    }

    var items = [CPListItem]()
    for (offset, line) in window.lines.enumerated() {
      // empty lines (instrumental breaks) would look like a loading failure
      if line.value.isEmpty { continue }
      let isCurrentLine = (offset == window.currentOffset)
      let item = CPListItem(
        text: line.value,
        detailText: nil,
        image: nil,
        accessoryImage: nil,
        accessoryType: .none
      )
      // the system's own "now playing" indicator looks much closer to a real player
      // than a custom image or a highlighted row
      if isCurrentLine {
        item.isPlaying = true
        item.playingIndicatorLocation = .trailing
      }

      // tapping a synced line jumps to its time, like in the phone's lyrics view
      if lyricsProvider.isSeekable, line.start != nil {
        item.handler = { [weak self] _, completion in
          guard let self else { completion(); return }
          let targetSeconds = line.startTime.seconds
          self.appDelegate.player.seek(toSecond: targetSeconds)
          self.lyricsProvider.updateCurrentLine(
            time: CMTime(seconds: targetSeconds, preferredTimescale: 1_000)
          )
          self.updateLyricsSections(force: true)
          self.interfaceController?.popTemplate(animated: true) { _, _ in
            completion()
          }
        }
      }

      items.append(item)
    }

    let header = lyricsHeaderText()
    return [CPListSection(items: items, header: header, sectionIndexTitle: nil)]
  }

  /// "Title — Artist", plus a note when the lyrics are not time-synced.
  private func lyricsHeaderText() -> String? {
    guard let playable = appDelegate.player.currentlyPlaying else { return nil }
    var header = playable.title
    if !playable.creatorName.isEmpty {
      header += " — \(playable.creatorName)"
    }
    if let lyrics = lyricsProvider.lyrics, !lyrics.synced {
      header += " (\(NSLocalizedString("unsynced", comment: "Note that lyrics are not time synced")))"
    }
    return header
  }
}

// MARK: - CarPlaySceneDelegate + Lyrics time updates

extension CarPlaySceneDelegate {
  /// Called on every song change. Reloads the lyrics and refreshes the template.
  func refreshLyricsForCurrentSong() {
    lyricsProvider.loadLyrics(for: appDelegate.player.currentlyPlaying) { [weak self] in
      guard let self else { return }
      self.lyricsProvider.updateCurrentLine(
        time: CMTime(
          seconds: self.appDelegate.player.elapsedTime,
          preferredTimescale: 1_000
        )
      )
      self.updateLyricsSections(force: true)
      self.updateNowPlayingLyricLine()
    }
  }

  /// Called from `didLyricsTimeChange` (10 Hz). Only rebuilds the template when the
  /// highlighted line actually changed.
  func handleLyricsTimeChange(time: CMTime) {
    guard lyricsProvider.updateCurrentLine(time: time) else { return }
    updateNowPlayingLyricLine()
    updateLyricsSections()
  }

  /// The lyric line matching the current playback time, or nil.
  var currentLyricLineText: String? {
    guard let lyrics = lyricsProvider.lyrics, lyrics.synced,
          let index = lyricsProvider.currentLineIndex,
          lyrics.line.indices.contains(index)
    else { return nil }
    let text = lyrics.line[index].value.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
  }

  /// The next non-empty lyric line after the current one, or nil.
  var nextLyricLineText: String? {
    guard let lyrics = lyricsProvider.lyrics, lyrics.synced,
          let index = lyricsProvider.currentLineIndex
    else { return nil }
    var i = index + 1
    while i < lyrics.line.count {
      let text = lyrics.line[i].value.trimmingCharacters(in: .whitespacesAndNewlines)
      if !text.isEmpty { return text }
      i += 1
    }
    return nil
  }

  /// Mirrors the current + next lyric lines into the system Now Playing metadata so
  /// CarPlay's Now Playing screen (and the dashboard widget's two text lines) show them,
  /// the way the official music apps do.
  func updateNowPlayingLyricLine() {
    appDelegate.player.setNowPlayingLyricLines(currentLyricLineText, nextLyricLineText)
  }
}
