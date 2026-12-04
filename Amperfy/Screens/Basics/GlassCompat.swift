//
//  GlassCompat.swift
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

import UIKit

// MARK: - GlassCompat

/// iOS 26 introduced Liquid Glass (`UIGlassEffect`) and `UICornerConfiguration`.
/// Neither exists on iOS 17, where a system blur material is used instead.
/// Every call site goes through this helper so the availability checks live in one place.
@MainActor
public enum GlassCompat {
  /// Fallback material for iOS 17, chosen as the closest match to
  /// `UIGlassEffect(style: .regular)` in terms of transparency.
  public static let legacyBlurStyle: UIBlurEffect.Style = .systemThinMaterial

  /// Whether Liquid Glass is available on the running system.
  public static var isLiquidGlassAvailable: Bool {
    if #available(iOS 26.0, macCatalyst 26.0, *) { return true } else { return false }
  }

  /// Configures a `UIVisualEffectView` as a glass-like container.
  /// - Parameters:
  ///   - container: the visual effect view to configure.
  ///   - tintColor: optional tint. On iOS 17 it is applied to the content view, because
  ///     `UIBlurEffect` has no tint of its own.
  ///   - cornerRadius: rounding applied through `cornerConfiguration` on iOS 26 and
  ///     through the layer on iOS 17. Pass `nil` to leave the corners untouched.
  public static func applyGlass(
    to container: UIVisualEffectView,
    tintColor: UIColor? = nil,
    cornerRadius: CGFloat? = nil
  ) {
    if #available(iOS 26.0, macCatalyst 26.0, *) {
      let glassEffect = UIGlassEffect(style: .regular)
      glassEffect.isInteractive = false
      if let tintColor {
        glassEffect.tintColor = tintColor
      }
      container.effect = glassEffect
      if let cornerRadius {
        container.cornerConfiguration = .corners(
          radius: UICornerRadius(floatLiteral: cornerRadius)
        )
      }
    } else {
      container.effect = UIBlurEffect(style: legacyBlurStyle)
      if let cornerRadius {
        container.layer.cornerRadius = cornerRadius
        container.clipsToBounds = true
      }
      if let tintColor {
        container.contentView.backgroundColor = tintColor
      }
    }
  }

  /// Rounds a plain view. iOS 26 uses `cornerConfiguration`, older systems the layer.
  public static func applyCorners(to view: UIView, radius: CGFloat) {
    if #available(iOS 26.0, macCatalyst 26.0, *) {
      view.cornerConfiguration = .corners(radius: UICornerRadius(floatLiteral: radius))
    } else {
      view.layer.cornerRadius = radius
      view.clipsToBounds = true
    }
  }

  /// Same as above for buttons, which expose `cornerConfiguration` themselves on iOS 26.
  public static func applyCorners(to button: UIButton, radius: CGFloat) {
    if #available(iOS 26.0, macCatalyst 26.0, *) {
      button.cornerConfiguration = .corners(radius: UICornerRadius(floatLiteral: radius))
    } else {
      button.layer.cornerRadius = radius
      button.clipsToBounds = true
    }
  }

  /// `UIButton.Configuration.glass()` / `.prominentGlass()` are iOS 26 only.
  /// iOS 17 falls back to the closest built-in configuration.
  public static func buttonConfiguration(isProminent: Bool) -> UIButton.Configuration {
    if #available(iOS 26.0, macCatalyst 26.0, *) {
      return isProminent ? .prominentGlass() : .glass()
    } else {
      return isProminent ? .borderedProminent() : .bordered()
    }
  }
}
