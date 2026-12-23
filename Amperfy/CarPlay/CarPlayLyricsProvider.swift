//
//  CarPlayLyricsProvider.swift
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
import CoreMedia
import Foundation
import UIKit

// MARK: - CarPlayLyricsProvider

/// Loads and tracks the lyrics of the currently playing song for CarPlay.
///
/// The heavy lifting (fetching, parsing, time -> line mapping) lives here so the
/// CarPlay delegate only has to render. `@MainActor` because every caller
/// (`CarPlaySceneDelegate` and the `MusicPlayable` callbacks) already runs on the main
/// actor, and it keeps the 10 Hz `didLyricsTimeChange` path free of actor hops.
@MainActor
final class CarPlayLyricsProvider {
  /// Lyrics of the current song, or `nil` while they are not loaded yet.
  private(set) var lyrics: StructuredLyrics?
  /// Index of the line matching the last known playback time.
  private(set) var currentLineIndex: Int?
  /// Set while a fetch/parse is in flight, so a 10 Hz callback cannot start a second one.
  private var isLoading = false
  /// The song the current `lyrics` belong to. Used to drop stale async results.
  private var loadedSongID: String?

  /// Playable that the visible lyrics belong to, to detect song changes.
  private(set) var loadedPlayableUniqueID: String?

  private var appDelegate: AppDelegate { (UIApplication.shared.delegate as! AppDelegate) }

  /// Resets all state, e.g. when the song changes.
  func reset() {
    lyrics = nil
    currentLineIndex = nil
    loadedSongID = nil
    loadedPlayableUniqueID = nil
    isLoading = false
  }

  /// Starts loading the lyrics of `playable` if they are not loaded yet.
  /// Returns immediately; the caller re-renders once `onUpdate` fires.
  func loadLyrics(
    for playable: AbstractPlayable?,
    onUpdate: @escaping @MainActor () -> ()
  ) {
    guard let song = playable?.asSong else {
      reset()
      return
    }
    // same song -> nothing to do
    if loadedPlayableUniqueID == song.uniqueID, lyrics != nil { return }
    guard !isLoading else { return }

    reset()
    loadedPlayableUniqueID = song.uniqueID
    loadedSongID = song.uniqueID
    isLoading = true

    Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.isLoading = false }

      // lyrics are only cached locally; fetch them once when online
      if song.lyricsRelFilePath == nil,
         !self.appDelegate.storage.settings.user.isOfflineMode,
         let account = song.account {
        do {
          try await self.appDelegate.getMeta(account.info).librarySyncer.sync(song: song)
        } catch {
          self.appDelegate.eventLogger.report(topic: "Song Info", error: error)
        }
      }

      // the song may have changed while syncing
      guard self.loadedSongID == song.uniqueID,
            let lyricsRelFilePath = song.lyricsRelFilePath,
            let account = song.account
      else {
        onUpdate()
        return
      }

      do {
        let lyricsList = try await self.appDelegate.getMeta(account.info).librarySyncer
          .parseLyrics(relFilePath: lyricsRelFilePath)
        guard self.loadedSongID == song.uniqueID else { return }
        self.lyrics = lyricsList.getFirstSyncedLyricsOrUnsyncedAsDefault()
      } catch {
        self.lyrics = nil
      }
      onUpdate()
    }
  }

  /// Updates `currentLineIndex` for `time`. Returns `true` when the visible line changed,
  /// so the caller can skip rebuilding the template on every tick.
  @discardableResult
  func updateCurrentLine(time: CMTime) -> Bool {
    guard let lyrics, lyrics.synced, !lyrics.line.isEmpty else { return false }

    let newIndex: Int?
    if let indexOfNextLine = lyrics.line.firstIndex(where: { $0.startTime >= time }) {
      newIndex = max(indexOfNextLine - 1, 0)
    } else {
      // past the last line: no line is highlighted anymore
      newIndex = nil
    }

    guard newIndex != currentLineIndex else { return false }
    currentLineIndex = newIndex
    return true
  }

  /// The lines to display, windowed around `currentLineIndex`.
  /// Returns `nil` when there are no lyrics at all.
  func visibleLines(windowSize: Int) -> (lines: [LyricsLine], currentOffset: Int?)? {
    guard let lyrics, !lyrics.line.isEmpty else { return nil }
    // unsynced lyrics are shown from the beginning without a highlighted line
    guard lyrics.synced, let currentLineIndex else {
      let prefix = Array(lyrics.line.prefix(windowSize))
      return (prefix, nil)
    }

    let half = windowSize / 2
    var start = max(currentLineIndex - half, 0)
    let end = min(start + windowSize, lyrics.line.count)
    // keep a full window when close to the end
    start = max(end - windowSize, 0)
    let slice = Array(lyrics.line[start ..< end])
    return (slice, currentLineIndex - start)
  }

  /// Whether the current lyrics support tapping a line to seek.
  var isSeekable: Bool {
    guard let lyrics else { return false }
    return lyrics.synced
  }
}

// MARK: - NowPlayingLyricsTracker

/// Keeps the system Now Playing metadata in sync with the lyrics of the playing song
/// even when CarPlay is not connected (e.g. plain Bluetooth).
///
/// A car connected over Bluetooth reads the same Now Playing metadata (AVRCP /
/// MediaRemote), so the same two-line trick as for CarPlay works there: the title
/// line is the current lyric line, the artist line is the next lyric line.
@MainActor
final class NowPlayingLyricsTracker: MusicPlayable {
  static let shared = NowPlayingLyricsTracker()

  private let provider = CarPlayLyricsProvider()
  private var isStarted = false

  private var appDelegate: AppDelegate { (UIApplication.shared.delegate as! AppDelegate) }

  func start() {
    guard !isStarted else { return }
    isStarted = true
    appDelegate.player.addNotifier(notifier: self)
    if appDelegate.player.currentlyPlaying != nil {
      loadLyricsForCurrentSong()
    }
  }

  /// The lyric line matching the current playback time, or nil.
  private var currentLyricLineText: String? {
    guard let lyrics = provider.lyrics, lyrics.synced,
          let index = provider.currentLineIndex,
          lyrics.line.indices.contains(index)
    else { return nil }
    let text = lyrics.line[index].value.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
  }

  /// The next non-empty lyric line after the current one, or nil.
  private var nextLyricLineText: String? {
    guard let lyrics = provider.lyrics, lyrics.synced,
          let index = provider.currentLineIndex
    else { return nil }
    var i = index + 1
    while i < lyrics.line.count {
      let text = lyrics.line[i].value.trimmingCharacters(in: .whitespacesAndNewlines)
      if !text.isEmpty { return text }
      i += 1
    }
    return nil
  }

  private func updateNowPlayingLyricLines() {
    appDelegate.player.setNowPlayingLyricLines(currentLyricLineText, nextLyricLineText)
  }

  private func loadLyricsForCurrentSong() {
    provider.loadLyrics(for: appDelegate.player.currentlyPlaying) { [weak self] in
      guard let self else { return }
      self.provider.updateCurrentLine(
        time: CMTime(seconds: self.appDelegate.player.elapsedTime, preferredTimescale: 1_000)
      )
      self.updateNowPlayingLyricLines()
    }
  }

  // MARK: MusicPlayable

  func didStartPlaying() {
    provider.reset()
    appDelegate.player.setNowPlayingLyricLines(nil, nil)
    loadLyricsForCurrentSong()
  }

  func didLyricsTimeChange(time: CMTime) {
    if provider.updateCurrentLine(time: time) {
      updateNowPlayingLyricLines()
    }
  }

  func didStopPlaying() {
    provider.reset()
    appDelegate.player.setNowPlayingLyricLines(nil, nil)
  }

  func didStartPlayingFromBeginning() {}
  func didPause() {}
  func didElapsedTimeChange() {}
  func didPlaylistChange() {}
  func didArtworkChange() {}
  func didShuffleChange() {}
  func didRepeatChange() {}
  func didPlaybackRateChange() {}
}
