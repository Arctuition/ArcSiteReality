//
//  ARFenceLook.swift
//  ArcSiteRealityKit
//
//  The look values that can be tuned in AR (docs/look-tuning.md): their ranges and defaults, and the ones changed.
//

import Foundation

struct ARFenceLook: Equatable {
    enum Key: String, CaseIterable {
        case environmentLight, sun, sunStrength, sunHeading, sunHeight, sunWarmth
        case environmentTexturing, hdrEnvironment, lightEstimation
        case fenceShadow, groundShadow
        case colorBrightness, metal, roughness, specular, clearcoat
        case boardEdges, boardEdgeWidth, woodGrain
        case hdrRendering, cameraGrain, motionBlur
    }

    struct Control {
        enum Kind {
            case toggle
            case slider(ClosedRange<Double>, step: Double, text: (Double) -> String)
        }

        let key: Key
        let title: String
        let kind: Kind
        // A switch is 0 or 1.
        let initial: Double
    }

    struct Section {
        let title: String
        let controls: [Control]
    }

    static let sections = [
        Section(title: "Light", controls: [
            slider(.environmentLight, "Environment light", 2, -2...4, step: 0.1) { "\(number($0, 1)) (×\(number(pow(2, $0), $0 < 0 ? 2 : 1)))" },
            toggle(.sun, "Sun", false),
            slider(.sunStrength, "Sun strength", 3000, 0...10000, step: 100) { "\(number($0, 0)) lux" },
            slider(.sunHeading, "Sun heading", 45, 0...360, step: 1) { "\(number($0, 0))°" },
            slider(.sunHeight, "Sun height", 50, 5...90, step: 1) { "\(number($0, 0))°" },
            slider(.sunWarmth, "Sun colour", 5500, 2500...9000, step: 100) { "\(number($0, 0)) K" },
            toggle(.environmentTexturing, "Reflections from the camera", true),
            toggle(.hdrEnvironment, "HDR reflections", true),
            toggle(.lightEstimation, "Light estimation", true),
        ]),
        Section(title: "Shadow", controls: [
            toggle(.fenceShadow, "Shadow on the fence", true),
            toggle(.groundShadow, "Shadow on the ground", true),
        ]),
        Section(title: "Material", controls: [
            slider(.colorBrightness, "Colour brightness", 1, 0.4...1.6, step: 0.05) { "×\(number($0, 2))" },
            slider(.metal, "Metal", 1, 0...1.5, step: 0.05) { "×\(number($0, 2))" },
            slider(.roughness, "Roughness", 0, -0.6...0.6, step: 0.05) { "\($0 > 0 ? "+" : "")\(number($0, 2))" },
            slider(.specular, "Specular", 0.5, 0...1, step: 0.05) { number($0, 2) },
            slider(.clearcoat, "Clear coat", 0, 0...1, step: 0.05) { number($0, 2) },
        ]),
        Section(title: "Detail", controls: [
            slider(.boardEdges, "Dark board edges", 0, 0...1, step: 0.05) { number($0, 2) },
            slider(.boardEdgeWidth, "Edge width", 12, 2...30, step: 1) { "\(number($0, 0)) mm" },
            slider(.woodGrain, "Wood grain", 0, 0...1, step: 0.05) { number($0, 2) },
        ]),
        Section(title: "Camera picture", controls: [
            toggle(.hdrRendering, "HDR rendering", true),
            toggle(.cameraGrain, "Camera grain", true),
            toggle(.motionBlur, "Motion blur", true),
        ]),
    ]

    private static let controls = Dictionary(uniqueKeysWithValues: sections.flatMap(\.controls).map { ($0.key, $0) })

    private static func toggle(_ key: Key, _ title: String, _ initial: Bool) -> Control {
        Control(key: key, title: title, kind: .toggle, initial: initial ? 1 : 0)
    }

    private static func slider(
        _ key: Key, _ title: String, _ initial: Double, _ range: ClosedRange<Double>, step: Double, text: @escaping (Double) -> String
    ) -> Control {
        Control(key: key, title: title, kind: .slider(range, step: step, text: text), initial: initial)
    }

    private static func number(_ value: Double, _ digits: Int) -> String {
        String(format: "%.\(digits)f", value)
    }

    // What this device starts with where that is not the same everywhere.
    private let initials: [Key: Double]
    private(set) var changed = [Key: Double]()

    init(initials: [Key: Double] = [:]) {
        self.initials = initials
    }

    func initial(_ key: Key) -> Double {
        initials[key] ?? Self.controls[key]!.initial
    }

    subscript(key: Key) -> Double {
        get { changed[key] ?? initial(key) }
        set {
            guard newValue.isFinite else { return }
            var value = newValue
            switch Self.controls[key]!.kind {
            case .toggle:
                value = value == 0 ? 0 : 1
            case .slider(let range, let step, _):
                let digits = 1 / step  // dividing by it gives 0.4, multiplying by the step 0.40000000000000002
                value = min(max(step < 1 ? (value * digits).rounded() / digits : (value / step).rounded() * step, range.lowerBound), range.upperBound)
            }
            changed[key] = value == initial(key) ? nil : value + 0  // no "-0"
        }
    }

    func isOn(_ key: Key) -> Bool {
        self[key] != 0
    }

    mutating func reset(_ key: Key) {
        changed[key] = nil
    }

    mutating func resetAll() {
        changed = [:]
    }

    func differs(from other: ARFenceLook, in keys: [Key]) -> Bool {
        keys.contains { self[$0] != other[$0] }
    }

    /// Why moving this control would show nothing now, or nil.
    func hint(_ key: Key, kit: ARFenceKit) -> String? {
        switch key {
        case .sunStrength, .sunHeading, .sunHeight, .sunWarmth, .fenceShadow, .groundShadow: isOn(.sun) ? nil : "Needs the sun"
        case .hdrEnvironment: isOn(.environmentTexturing) ? nil : "Needs the reflections"
        case .boardEdges: kit.hasBoards ? nil : "Style has no boards"
        case .boardEdgeWidth: !kit.hasBoards ? "Style has no boards" : self[.boardEdges] > 0 ? nil : "Needs dark edges"
        case .metal: kit.panel.parts.contains { kit.materials[$0.material].metallic > 0 } ? nil : "Metal styles only"
        case .woodGrain: kit.material == "wood" ? nil : "Wood styles only"
        default: nil
        }
    }
}

extension ARFenceKit {
    // Chain link is all tubes and wires, but may have slats.
    var hasBoards: Bool {
        material != "chainlink" || panel.parts.contains { materials[$0.material].mask == nil && materials[$0.material].metallic == 0 }
    }
}

// MARK: - Storing and copying

extension ARFenceLook {
    /// Values it does not know are left out, others brought into range.
    mutating func read(_ stored: [String: Any]) {
        for (name, value) in stored {
            guard let key = Key(rawValue: name), let value = value as? NSNumber else { continue }
            self[key] = value.doubleValue
        }
    }

    var stored: [String: Double] {
        Dictionary(uniqueKeysWithValues: changed.map { ($0.key.rawValue, $0.value) })
    }

    /// The changed values to paste into a message.
    func json(device: String, kit: ARFenceKit?) -> String {
        enum Value: Encodable {
            case toggle(Bool), number(Double)

            func encode(to encoder: Encoder) throws {
                var container = encoder.singleValueContainer()
                switch self {
                case .toggle(let value): try container.encode(value)
                case .number(let value): try container.encode(value)
                }
            }
        }
        struct Report: Encodable {
            let platform = "ios"
            let device: String
            let style: String?
            let color: String?
            let changed: [String: Value]
        }
        let values = changed.map { key, value -> (String, Value) in
            if case .toggle = Self.controls[key]!.kind { return (key.rawValue, .toggle(value != 0)) }
            return (key.rawValue, .number(value))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let report = Report(device: device, style: kit?.styleId, color: kit?.color, changed: .init(uniqueKeysWithValues: values))
        return (try? encoder.encode(report)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}
