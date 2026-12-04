//
//  NetworkProbe.swift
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

import Foundation
import Network
import UIKit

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
      await probeDataTask(urlString: "http://ocr.wanshengcloud.com:8000")
      await probeDataTask(urlString: "https://www.apple.com/library/test/success.html")
      await probeDownloadTask(urlString: "http://ocr.wanshengcloud.com:8000")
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
    let candidates: [URL] = [
      URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(reportName),
      FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
        .appendingPathComponent(reportName),
      URL(fileURLWithPath: "/var/mobile/Library/Logs/\(reportName)"),
    ].compactMap { $0 }
    for url in candidates {
      if (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil {
        return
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
      var resumed = false
      monitor.pathUpdateHandler = { path in
        guard !resumed else { return }
        resumed = true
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
      var resumed = false
      let finish: (String) -> () = { text in
        guard !resumed else { return }
        resumed = true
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
