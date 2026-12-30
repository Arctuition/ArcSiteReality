//
//  ARFenceDebugRecorder.swift
//  ArcSite
//
//  Created by Joey Zhu on 2026/8/20.
//  Copyright © 2026 Arctuition, Inc. All rights reserved.
//

import Foundation
import simd
import UIKit

// One JSONL line per event, written synchronously so the file survives a crash; one file per ARFenceViewModel lifetime.
final class ARFenceDebugRecorder {
    static let diagnosticsEnabledDefaultsKey = "ARFenceDiagnosticsEnabled"

    // Single switch for recorder + debug controls: always on in DEBUG, defaults-key enabled per device in Release; the Augmented Reality menu's release preview turns it off to show what ships.
    static var isDiagnosticsEnabled: Bool {
        guard !UserDefaults.standard.bool(forKey: Constants.ARFence.releasePreviewKey) else { return false }
#if DEBUG
        return true
#else
        // TODO: Migrate to ARUserPrivileges.
        return UserDefaults.standard.bool(forKey: diagnosticsEnabledDefaultsKey)
#endif
    }

    private static let retainedSessionFiles = 10

    let isEnabled: Bool
    private let sessionStart = Date()
    private var sessionFileURL: URL?
    private var fileHandle: FileHandle?
    private var memoryWarningObserver: NSObjectProtocol?

    init(isEnabled: Bool = ARFenceDebugRecorder.isDiagnosticsEnabled) {
        self.isEnabled = isEnabled
        guard isEnabled, let directory = Self.logDirectory() else { return }
        Self.pruneSessionFiles(in: directory, keeping: Self.retainedSessionFiles - 1)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let fileURL = directory.appendingPathComponent("arfence-\(formatter.string(from: sessionStart)).jsonl")
        FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        sessionFileURL = fileURL
        fileHandle = try? FileHandle(forWritingTo: fileURL)
        record("session", Self.deviceMeta)
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main,
        ) { [weak self] _ in
            self?.record("memoryWarning")
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
        try? fileHandle?.close()
    }

    func record(_ event: String, _ detail: [String: Any]? = nil) {
        guard isEnabled else { return }
        var line: [String: Any] = [
            "t": (Date().timeIntervalSince(sessionStart) * 1000).rounded() / 1000,
            "e": event,
        ]
        if let detail, !detail.isEmpty {
            line["d"] = detail
        }
        write(line)
    }

    func recordOperations(from old: [ARFenceCore.Operation], to new: [ARFenceCore.Operation]) {
        guard isEnabled else { return }
        let oldById = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newIds = Set(new.map(\.id))
        for operation in old where !newIds.contains(operation.id) {
            record("op.remove", Self.payload(operation))
        }
        for operation in new {
            if let previous = oldById[operation.id] {
                if previous != operation {
                    record("op.update", Self.payload(operation))
                }
            } else {
                record("op.append", Self.payload(operation))
            }
        }
    }

    // The current session is always included in full; already-exported old sessions are skipped unless includingExported (the recovery path for a lost transfer).
    func exportURLs(summary: [String: Any], includingExported: Bool = false) -> [URL] {
        guard isEnabled, let directory = Self.logDirectory() else { return [] }
        record("export")
        try? fileHandle?.synchronize()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let exportDirectory = Self.freshExportDirectory(stamp: stamp)
        var full = Self.deviceMeta
        full["exportedAt"] = ISO8601DateFormatter().string(from: Date())
        full.merge(summary) { _, new in new }
        var urls = [URL]()
        if JSONSerialization.isValidJSONObject(full),
           let data = try? JSONSerialization.data(withJSONObject: full, options: [.prettyPrinted, .sortedKeys]) {
            let summaryURL = exportDirectory.appendingPathComponent("arfence-\(stamp)-summary.json")
            if (try? data.write(to: summaryURL)) != nil {
                urls.append(summaryURL)
            }
        }
        let alreadyExported = includingExported ? [] : Self.exportedSessionNames(in: directory)
        // Compare by file name: directory-listing URLs may differ from the constructed one in path normalization (/var vs /private/var).
        let currentName = sessionFileURL?.lastPathComponent
        var includedNames = Set<String>()
        for url in Self.sessionFileURLs(in: directory) {
            let isCurrent = url.lastPathComponent == currentName
            guard isCurrent || !alreadyExported.contains(url.lastPathComponent) else { continue }
            let sessionStamp = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "arfence-", with: "")
            let destination = exportDirectory.appendingPathComponent("arfence-\(stamp)-session-\(sessionStamp).jsonl")
            if (try? FileManager.default.copyItem(at: url, to: destination)) != nil {
                urls.append(destination)
                includedNames.insert(url.lastPathComponent)
            }
        }
        Self.markSessionsExported(includedNames, in: directory)
        return urls
    }

    private static let exportedManifestName = "exported-sessions.json"

    private static func exportedSessionNames(in directory: URL) -> Set<String> {
        let url = directory.appendingPathComponent(exportedManifestName)
        guard let data = try? Data(contentsOf: url),
              let names = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(names)
    }

    private static func markSessionsExported(_ names: Set<String>, in directory: URL) {
        let retained = Set(sessionFileURLs(in: directory).map(\.lastPathComponent))
        let merged = exportedSessionNames(in: directory).union(names).intersection(retained)
        guard let data = try? JSONEncoder().encode(merged.sorted()) else { return }
        try? data.write(to: directory.appendingPathComponent(exportedManifestName))
    }

    private static func freshExportDirectory(stamp: String) -> URL {
        let base = FileManager.default.temporaryDirectory
        let prefix = "ARFenceDebugExport-"
        if let existing = try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) {
            for url in existing where url.lastPathComponent.hasPrefix(prefix) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        let directory = base.appendingPathComponent(prefix + stamp, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    // MARK: - Serialization

    private func write(_ object: [String: Any]) {
        guard let fileHandle,
              JSONSerialization.isValidJSONObject(object),
              var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        data.append(0x0A)
        try? fileHandle.write(contentsOf: data)
    }

    private static func payload(_ operation: ARFenceCore.Operation) -> [String: Any] {
        switch operation {
        case .placePost(let id, let position):
            return ["op": "placePost", "id": id.uuidString, "position": vector(position)]
        case .placeGate(let id, let spec):
            return ["op": "placeGate", "id": id.uuidString, "spec": gateSpec(spec)]
        case .closePath(let id, let startPostId):
            return ["op": "closePath", "id": id.uuidString, "startPostId": startPostId.uuidString]
        case .startNewRun(let id):
            return ["op": "startNewRun", "id": id.uuidString]
        case .takePhoto(let id, let photoId, let cameraTransform, _):
            return ["op": "takePhoto", "id": id.uuidString, "photoId": photoId.uuidString, "cameraTransform": matrix(cameraTransform)]
        case .movePost(let id, let postId, let to):
            return ["op": "movePost", "id": id.uuidString, "postId": postId.uuidString, "to": vector(to)]
        case .setSegmentOverride(let id, let key, let override):
            var payload: [String: Any] = ["op": "setSegmentOverride", "id": id.uuidString, "key": segmentKey(key)]
            if let override {
                payload["override"] = segmentOverride(override)
            }
            return payload
        case .setGateConfig(let id, let gateId, let patch):
            return ["op": "setGateConfig", "id": id.uuidString, "gateId": gateId.uuidString, "patch": gatePatch(patch)]
        case .deleteSegment(let id, let key):
            return ["op": "deleteSegment", "id": id.uuidString, "key": segmentKey(key)]
        }
    }

    private static func gateSpec(_ spec: ARFenceCore.GateSpec) -> [String: Any] {
        [
            "startPostId": spec.startPostId.uuidString,
            "endPostId": spec.endPostId.uuidString,
            "placement": gatePlacement(spec.placement),
            "gateWidth": round4(spec.gateWidth),
            "leaf": "\(spec.leaf)",
            "facingFlipped": spec.facingFlipped,
            "hingeFlipped": spec.hingeFlipped,
        ]
    }

    private static func gatePlacement(_ placement: ARFenceCore.GatePlacement) -> String {
        switch placement {
        case .flushStart: return "flushStart"
        case .flushEnd: return "flushEnd"
        case .offsetFromStart(let center): return "offset:\(round4(center))"
        }
    }

    private static func gatePatch(_ patch: ARFenceCore.GatePatch) -> [String: Any] {
        var payload = [String: Any]()
        if let value = patch.placement { payload["placement"] = gatePlacement(value) }
        if let value = patch.gateWidth { payload["gateWidth"] = round4(value) }
        if let value = patch.leaf { payload["leaf"] = "\(value)" }
        if let value = patch.facingFlipped { payload["facingFlipped"] = value }
        if let value = patch.hingeFlipped { payload["hingeFlipped"] = value }
        return payload
    }

    private static func segmentOverride(_ override: ARFenceCore.SegmentOverride) -> [String: Any] {
        var payload: [String: Any] = ["facingFlipped": override.facingFlipped]
        if let value = override.styleBundleName { payload["styleBundleName"] = value }
        if let value = override.panelWidth { payload["panelWidth"] = round4(value) }
        if let value = override.panelHeight { payload["panelHeight"] = round4(value) }
        return payload
    }

    private static func segmentKey(_ key: ARFenceCore.SegmentKey) -> [String: Any] {
        ["startPostId": key.startPostId.uuidString, "endPostId": key.endPostId.uuidString]
    }

    private static func vector(_ value: SIMD3<Float>) -> [Float] {
        [round4(value.x), round4(value.y), round4(value.z)]
    }

    private static func matrix(_ value: simd_float4x4) -> [Float] {
        [value.columns.0, value.columns.1, value.columns.2, value.columns.3].flatMap {
            [round4($0.x), round4($0.y), round4($0.z), round4($0.w)]
        }
    }

    private static func round4(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        return (value * 10000).rounded() / 10000
    }

    // MARK: - Files

    private static var deviceMeta: [String: Any] {
        [
            "device": UIDevice.current.model,
            "systemVersion": UIDevice.current.systemVersion,
            "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            "appBuild": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
            // Tells same-version builds apart; bump on render changes.
            "pipeline": "releaseEdit-3",
        ]
    }

    private static func logDirectory() -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let directory = caches.appendingPathComponent("ARFenceDebug", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func sessionFileURLs(in directory: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls
            .filter { $0.pathExtension == "jsonl" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private static func pruneSessionFiles(in directory: URL, keeping count: Int) {
        for url in sessionFileURLs(in: directory).dropFirst(count) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
