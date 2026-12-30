//
//  ARFenceStyle.swift
//  ArcSiteRealityKit
//
//  The styles a kit session can change to, and which colour and height go with a style.
//

import Foundation

public struct ARFenceStyle {
    public struct Color {
        public var name: String
        /// "#C9A06B".
        public var swatch: String
        /// One for each of the style's heights, in the same order; names `ARFenceOptions.pictureURL` knows.
        public var pictures: [String]

        public init(name: String, swatch: String, pictures: [String]) {
            self.name = name
            self.swatch = swatch
            self.pictures = pictures
        }
    }

    public var id: String
    public var name: String
    public var heightsFt: [Int]
    public var defaultHeightFt: Int
    /// The default first.
    public var colors: [Color]

    public init(id: String, name: String, heightsFt: [Int], defaultHeightFt: Int, colors: [Color]) {
        self.id = id
        self.name = name
        self.heightsFt = heightsFt
        self.defaultHeightFt = defaultHeightFt
        self.colors = colors
    }
}

/// What a session needs to change its kit for another style's.
struct ARFenceKitStyles {
    let styles: [ARFenceStyle]
    let pictures: ARFenceStylePictures
    let makeKit: @MainActor (_ styleId: String, _ color: String, _ heightFt: Int) async throws -> URL
}

/// What a kit is made for.
struct ARFenceStyleChoice: Equatable {
    var styleId: String
    var color: String
    var heightFt: Int
}

extension ARFenceStyleChoice {
    init(kit: ARFenceKit) {
        self.init(styleId: kit.styleId, color: kit.color, heightFt: Int(kit.heightFt.rounded()))
    }
}

struct ARFenceStyleSelection {
    let styles: [ARFenceStyle]
    private(set) var choice: ARFenceStyleChoice
    // The colour and height last picked by hand. A style without them shows its own; the next one that has them gets them back.
    private var pickedColor: String
    private var pickedHeightFt: Int

    init(styles: [ARFenceStyle], choice: ARFenceStyleChoice) {
        self.styles = styles.filter { !$0.colors.isEmpty && !$0.heightsFt.isEmpty }
        self.choice = choice
        pickedColor = choice.color
        pickedHeightFt = choice.heightFt
    }

    var style: ARFenceStyle? {
        styles.first { $0.id == choice.styleId }
    }

    mutating func pick(style: ARFenceStyle) {
        choice = choice(for: style)
    }

    mutating func pick(color: String) {
        pickedColor = color
        choice.color = color
    }

    mutating func pick(heightFt: Int) {
        pickedHeightFt = heightFt
        choice.heightFt = heightFt
    }

    /// What picking `style` gives.
    func choice(for style: ARFenceStyle) -> ARFenceStyleChoice {
        ARFenceStyleChoice(
            styleId: style.id,
            color: (style.colors.first { $0.name == pickedColor } ?? style.colors[0]).name,
            heightFt: [pickedHeightFt, style.defaultHeightFt].first(where: style.heightsFt.contains) ?? style.heightsFt[0]
        )
    }

    func picture(of style: ARFenceStyle) -> String? {
        let choice = choice(for: style)
        guard let color = style.colors.first(where: { $0.name == choice.color }),
              let index = style.heightsFt.firstIndex(of: choice.heightFt), color.pictures.indices.contains(index) else { return nil }
        return color.pictures[index]
    }
}
