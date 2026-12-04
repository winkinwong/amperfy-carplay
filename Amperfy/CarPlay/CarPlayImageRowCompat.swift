//
//  CarPlayImageRowCompat.swift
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

import CarPlay
import Foundation
import UIKit

// MARK: - CarPlayImageRowElement

/// A single entry of a CarPlay image row, independent of the OS version.
///
/// iOS 26 added `CPListImageRowItemRowElement` and
/// `CPListImageRowItem(text:elements:allowsMultipleLines:)`, which can show a title
/// under each image. iOS 17 only has `CPListImageRowItem(text:images:)`, so the title
/// is kept here and simply not rendered there.
struct CarPlayImageRowElement: Equatable {
  let image: UIImage
  let title: String?
  let subtitle: String?

  init(image: UIImage, title: String? = nil, subtitle: String? = nil) {
    self.image = image
    self.title = title
    self.subtitle = subtitle
  }

  static func == (lhs: CarPlayImageRowElement, rhs: CarPlayImageRowElement) -> Bool {
    lhs.image === rhs.image && lhs.title == rhs.title && lhs.subtitle == rhs.subtitle
  }
}

// MARK: - CarPlayImageRowCompat

@MainActor
enum CarPlayImageRowCompat {
  /// Builds an image row for the running OS version.
  static func makeRow(
    text: String?,
    elements: [CarPlayImageRowElement],
    allowsMultipleLines: Bool
  )
    -> CPListImageRowItem {
    if #available(iOS 26.0, macCatalyst 26.0, *) {
      let rowElements = elements.map {
        CPListImageRowItemRowElement(
          image: $0.image,
          title: $0.title,
          subtitle: $0.subtitle
        )
      }
      return CPListImageRowItem(
        text: text,
        elements: rowElements,
        allowsMultipleLines: allowsMultipleLines
      )
    } else {
      // iOS 17: images only, no per-image titles
      return CPListImageRowItem(text: text, images: elements.map(\.image))
    }
  }

  /// Replaces the images of an existing row in place.
  static func setElements(_ elements: [CarPlayImageRowElement], on row: CPListImageRowItem) {
    if #available(iOS 26.0, macCatalyst 26.0, *) {
      row.elements = elements.map {
        CPListImageRowItemRowElement(
          image: $0.image,
          title: $0.title,
          subtitle: $0.subtitle
        )
      }
    } else {
      row.images = elements.map(\.image)
    }
  }
}
