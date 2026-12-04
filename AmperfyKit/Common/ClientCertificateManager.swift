//
//  ClientCertificateManager.swift
//  AmperfyKit
//
//  Created by Jerzy Królak on 08.05.26.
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
import Security

// MARK: - ClientCertificateError

public enum ClientCertificateError: LocalizedError, Equatable {
  case invalidPKCS12Data
  case incorrectPassword
  case keychainError(status: OSStatus)
  case noIdentityFound

  public var errorDescription: String? {
    switch self {
    case .invalidPKCS12Data:
      return "The certificate file is invalid or corrupted."
    case .incorrectPassword:
      return "Incorrect certificate password."
    case let .keychainError(status):
      return "Keychain error: \(status)"
    case .noIdentityFound:
      return "No identity found in the certificate file."
    }
  }
}

// MARK: - ClientCertificateInfo

public struct ClientCertificateInfo: Sendable {
  public let subjectName: String
  public let expirationDate: Date?

  public var isExpired: Bool {
    guard let expirationDate else { return false }
    return expirationDate < Date()
  }

  public var isExpiringSoon: Bool {
    guard let expirationDate else { return false }
    let thirtyDays = TimeInterval(30 * 24 * 60 * 60)
    return !isExpired && expirationDate.timeIntervalSinceNow < thirtyDays
  }

  public var daysUntilExpiry: Int? {
    guard let expirationDate else { return nil }
    return Calendar.current.dateComponents([.day], from: Date(), to: expirationDate).day
  }
}

// MARK: - ClientCertificateManager

/// Keeps one client certificate per tag. The PKCS#12 file and its password are stored as a
/// generic keychain item: unlike a keychain identity, the same certificate can then be stored
/// under several tags (accounts) and moved between them.
public final class ClientCertificateManager: @unchecked Sendable {
  public static let shared = ClientCertificateManager()
  public static let loginTag = "amperfy.mtls.login"

  public static func accountTag(for accountIdent: String) -> String {
    "amperfy.mtls.\(accountIdent)"
  }

  private struct StoredCertificate: Codable {
    let pkcs12: Data
    let password: String
  }

  private init() {}

  private let lock = NSLock()
  /// Identities already loaded from the keychain (`nil` value: tag has no certificate), so that
  /// requests do not query the keychain every time.
  private var identities = [String: SecIdentity?]()
  private var _activeStreamingCertificateAccountIdent: String?

  /// Account ident of the currently streaming account, if any.
  /// Set on the main actor before playback starts and read from the streaming library's
  /// background URLSession delegate queue, so access is lock-protected.
  public var activeStreamingCertificateAccountIdent: String? {
    get { lock.withLock { _activeStreamingCertificateAccountIdent } }
    set { lock.withLock { _activeStreamingCertificateAccountIdent = newValue } }
  }

  /// The `URLCredential` to present for the currently streaming account, or `nil` if no account is
  /// set (e.g. radio). Safe to call from any thread.
  public func activeStreamingCredential() -> URLCredential? {
    guard let ident = activeStreamingCertificateAccountIdent else { return nil }
    return credential(accountIdent: ident)
  }

  /// Validates the PKCS#12 file and stores it under the tag, replacing an existing certificate.
  public func storeCertificate(pkcs12: Data, password: String, tag: String) throws {
    let identity = try Self.importIdentity(pkcs12: pkcs12, password: password)
    let stored = StoredCertificate(pkcs12: pkcs12, password: password)
    try write(JSONEncoder().encode(stored), tag: tag)
    lock.withLock { identities[tag] = identity }
  }

  private func identity(tag: String) -> SecIdentity? {
    lock.withLock { () -> SecIdentity? in
      if let cached = identities[tag] { return cached }
      let loaded = read(tag: tag)
        .flatMap { try? JSONDecoder().decode(StoredCertificate.self, from: $0) }
        .flatMap { try? Self.importIdentity(pkcs12: $0.pkcs12, password: $0.password) }
      identities.updateValue(loaded, forKey: tag)
      return loaded
    }
  }

  /// The client-certificate credential to present for the given account. Without an account
  /// (during login) the login-time certificate is used; an existing account never falls back to it.
  /// Shared by every per-request mTLS path: API requests, downloads, and streaming.
  public func credential(accountIdent: String?) -> URLCredential? {
    identity(tag: accountIdent.map { Self.accountTag(for: $0) } ?? Self.loginTag)
      .map { URLCredential(identity: $0, certificates: nil, persistence: .forSession) }
  }

  public func removeCertificate(tag: String) throws {
    let status = SecItemDelete(query(tag: tag) as CFDictionary)
    lock.withLock { _ = identities.removeValue(forKey: tag) }
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw ClientCertificateError.keychainError(status: status)
    }
  }

  public func hasCertificate(tag: String) -> Bool {
    identity(tag: tag) != nil
  }

  public func getCertificateInfo(tag: String) -> ClientCertificateInfo? {
    var certificate: SecCertificate?
    guard let identity = identity(tag: tag),
          SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess,
          let cert = certificate
    else { return nil }
    return ClientCertificateInfo(
      subjectName: SecCertificateCopySubjectSummary(cert) as String? ?? "Unknown",
      expirationDate: Self.expirationDate(of: cert)
    )
  }

  /// `SecCertificateCopyNotValidAfterDate` is iOS 18+, and the macOS-only
  /// `SecCertificateCopyValues` cannot be used either. On iOS 17 the validity period is
  /// therefore read straight from the DER encoded certificate.
  private static func expirationDate(of cert: SecCertificate) -> Date? {
    if #available(iOS 18.0, macCatalyst 18.0, *) {
      return SecCertificateCopyNotValidAfterDate(cert) as Date?
    }
    let der = SecCertificateCopyData(cert) as Data
    return notAfterDate(fromDER: [UInt8](der))
  }

  // MARK: - Minimal DER reader

  /// One DER element: its tag, the range of its value and the index just behind it.
  private struct DERElement {
    let tag: UInt8
    let valueRange: Range<Int>
  }

  private static func readDERElement(_ bytes: [UInt8], _ index: inout Int) -> DERElement? {
    guard index < bytes.count else { return nil }
    let tag = bytes[index]
    var p = index + 1
    guard p < bytes.count else { return nil }

    var length = 0
    let first = bytes[p]
    p += 1
    if first & 0x80 == 0 {
      length = Int(first)
    } else {
      // long form: the low 7 bits are the number of following length bytes
      let byteCount = Int(first & 0x7F)
      guard byteCount > 0, byteCount <= 4, p + byteCount <= bytes.count else { return nil }
      for _ in 0 ..< byteCount {
        length = (length << 8) | Int(bytes[p])
        p += 1
      }
    }
    guard length >= 0, p + length <= bytes.count else { return nil }
    index = p + length
    return DERElement(tag: tag, valueRange: p ..< (p + length))
  }

  private static let derSequenceTag: UInt8 = 0x30
  private static let derIntegerTag: UInt8 = 0x02
  private static let derUTCTimeTag: UInt8 = 0x17
  private static let derGeneralizedTimeTag: UInt8 = 0x18
  /// Context specific [0], used for the optional version field of a certificate
  private static let derVersionTag: UInt8 = 0xA0

  /// Walks `Certificate -> tbsCertificate -> validity` and parses `notAfter`.
  private static func notAfterDate(fromDER bytes: [UInt8]) -> Date? {
    var outerIndex = 0
    // Certificate SEQUENCE
    guard let certificate = readDERElement(bytes, &outerIndex),
          certificate.tag == derSequenceTag
    else { return nil }

    var tbsIndex = certificate.valueRange.lowerBound
    // tbsCertificate SEQUENCE
    guard let tbs = readDERElement(bytes, &tbsIndex),
          tbs.tag == derSequenceTag
    else { return nil }

    var p = tbs.valueRange.lowerBound
    // optional version [0] EXPLICIT
    var probe = p
    if let first = readDERElement(bytes, &probe), first.tag == derVersionTag {
      p = probe
    }
    // serialNumber
    guard let serial = readDERElement(bytes, &p), serial.tag == derIntegerTag else { return nil }
    // signature AlgorithmIdentifier
    guard let signature = readDERElement(bytes, &p), signature.tag == derSequenceTag else {
      return nil
    }
    // issuer Name
    guard let issuer = readDERElement(bytes, &p), issuer.tag == derSequenceTag else { return nil }
    // validity SEQUENCE
    guard let validity = readDERElement(bytes, &p), validity.tag == derSequenceTag else {
      return nil
    }

    var v = validity.valueRange.lowerBound
    // notBefore
    guard readDERElement(bytes, &v) != nil else { return nil }
    // notAfter
    guard let notAfter = readDERElement(bytes, &v) else { return nil }

    let text = String(decoding: bytes[notAfter.valueRange], as: UTF8.self)
    switch notAfter.tag {
    case derUTCTimeTag: return parseUTCTime(text)
    case derGeneralizedTimeTag: return parseGeneralizedTime(text)
    default: return nil
    }
  }

  /// `YYMMDDHHMMSSZ`; years 50-99 belong to the 20th century.
  private static func parseUTCTime(_ text: String) -> Date? {
    let digits = Array(text.prefix(12))
    guard digits.count == 12,
          let year = int(from: digits, 0 ..< 2),
          let month = int(from: digits, 2 ..< 4),
          let day = int(from: digits, 4 ..< 6),
          let hour = int(from: digits, 6 ..< 8),
          let minute = int(from: digits, 8 ..< 10),
          let second = int(from: digits, 10 ..< 12)
    else { return nil }
    return makeDate(
      year: year >= 50 ? 1900 + year : 2000 + year,
      month: month,
      day: day,
      hour: hour,
      minute: minute,
      second: second
    )
  }

  /// `YYYYMMDDHHMMSSZ`
  private static func parseGeneralizedTime(_ text: String) -> Date? {
    let digits = Array(text.prefix(14))
    guard digits.count == 14,
          let year = int(from: digits, 0 ..< 4),
          let month = int(from: digits, 4 ..< 6),
          let day = int(from: digits, 6 ..< 8),
          let hour = int(from: digits, 8 ..< 10),
          let minute = int(from: digits, 10 ..< 12),
          let second = int(from: digits, 12 ..< 14)
    else { return nil }
    return makeDate(
      year: year,
      month: month,
      day: day,
      hour: hour,
      minute: minute,
      second: second
    )
  }

  private static func int(from digits: [Character], _ range: Range<Int>) -> Int? {
    Int(String(digits[range]))
  }

  private static func makeDate(
    year: Int,
    month: Int,
    day: Int,
    hour: Int,
    minute: Int,
    second: Int
  )
    -> Date? {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    components.second = second
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
    return calendar.date(from: components)
  }

  /// Moves the certificate to another tag, e.g. from the login tag to the account after login.
  public func moveCertificate(from sourceTag: String, to destinationTag: String) throws {
    guard let data = read(tag: sourceTag) else { return }
    try write(data, tag: destinationTag)
    try removeCertificate(tag: sourceTag)
  }

  // MARK: - Private

  private func query(tag: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "amperfy.mtls",
      kSecAttrAccount as String: tag,
    ]
  }

  private func read(tag: String) -> Data? {
    var item = query(tag: tag)
    item[kSecReturnData as String] = true
    item[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess else { return nil }
    return result as? Data
  }

  private func write(_ data: Data, tag: String) throws {
    try removeCertificate(tag: tag)
    var item = query(tag: tag)
    item[kSecValueData as String] = data
    item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
    let status = SecItemAdd(item as CFDictionary, nil)
    guard status == errSecSuccess else {
      throw ClientCertificateError.keychainError(status: status)
    }
  }

  private static func importIdentity(pkcs12: Data, password: String) throws -> SecIdentity {
    // Memory only: on the Mac the identity would otherwise also be added to the keychain, and
    // importing the same file again would fail as a duplicate.
    // kSecImportToMemoryOnly is iOS 18+; on iOS 17 the import falls back to the keychain.
    var options: [String: Any] = [kSecImportExportPassphrase as String: password]
    if #available(iOS 18.0, macCatalyst 18.0, *) {
      options[kSecImportToMemoryOnly as String] = true
    }
    var rawItems: CFArray?
    let status = SecPKCS12Import(pkcs12 as CFData, options as CFDictionary, &rawItems)

    guard status == errSecSuccess else {
      throw status == errSecAuthFailed
        ? ClientCertificateError.incorrectPassword
        : ClientCertificateError.invalidPKCS12Data
    }

    guard let items = rawItems as? [[String: Any]],
          let identityRef = items.first?[kSecImportItemIdentity as String]
    else {
      throw ClientCertificateError.noIdentityFound
    }
    // swiftlint:disable:next force_cast
    return identityRef as! SecIdentity
  }
}

// MARK: - ClientCertificateURLSessionDelegate

/// Presents the client certificate when the server asks for one. Everything else, including the
/// validation of the server certificate, is left to the system.
final class ClientCertificateURLSessionDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
  private let credential: URLCredential

  init(credential: URLCredential) {
    self.credential = credential
    super.init()
  }

  func urlSession(
    _ session: URLSession,
    didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> ()
  ) {
    if challenge.protectionSpace
      .authenticationMethod == NSURLAuthenticationMethodClientCertificate {
      completionHandler(.useCredential, credential)
    } else {
      completionHandler(.performDefaultHandling, nil)
    }
  }
}
