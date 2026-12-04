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
/// `CPListImageRowItem(text:elements:allowsMultipleLines:)`, which show a title under
/// each image. On iOS 17 the row is built from plain `CPListItem`s instead, so the
/// entries appear as a vertical list with the same images and titles.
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

/// Builds CarPlay section items for an image row.
///
/// iOS 26 renders the real image grid. iOS 17 has no image row that also carries a
/// title per image, so the entries become regular list items there.
@MainActor
enum CarPlayImageRowCompat {
  /// Items for a section.
  /// - Parameters:
  ///   - rowHandler: called when the row's own text is tapped (iOS 26 only).
  ///   - elementHandler: called with the tapped element's index.
  static func makeItems(
    text: String?,
    elements: [CarPlayImageRowElement],
    allowsMultipleLines: Bool,
    rowHandler: ((CPListTemplateItem, @escaping () -> ()) -> ())? = nil,
    elementHandler: @escaping (Int, @escaping () -> ()) -> ()
  )
    -> [CPListTemplateItem] {
    if #available(iOS 26.0, macCatalyst 26.0, *) {
      let rowElements = elements.map {
        CPListImageRowItemRowElement(
          image: $0.image,
          title: $0.title,
          subtitle: $0.subtitle
        )
      }
      let row = CPListImageRowItem(
        text: text,
        elements: rowElements,
        allowsMultipleLines: allowsMultipleLines
      )
      if let rowHandler {
        row.handler = { item, completion in rowHandler(item, completion) }
      }
      row.listImageRowHandler = { _, index, completion in
        elementHandler(index, completion)
      }
      return [row]
    }

    // iOS 17: one plain list item per element
    return elements.enumerated().map { index, element in
      let item = CPListItem(
        text: element.title ?? text ?? "",
        detailText: element.subtitle,
        image: element.image
      )
      item.handler = { _, completion in
        elementHandler(index, completion)
      }
      return item
    }
  }

  /// Whether `makeItems` returns a single image row (`true`) or a list of plain items.
  static var usesImageGrid: Bool {
    if #available(iOS 26.0, macCatalyst 26.0, *) { return true } else { return false }
  }
}
