import ChiakiLib
import Foundation
import SwiftUI

/// A paired PlayStation.
struct Console: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var host: String
    var ps5: Bool
    var mac: Data
    var registKey: Data // 16 bytes
    var rpKey: Data     // 16 bytes ("morning")
}

/// Video quality options sent to the console.
struct StreamSettings: Codable, Equatable {
    enum Resolution: Int, Codable, CaseIterable, Identifiable {
        case p720 = 3, p1080 = 4
        var id: Int { rawValue }
        var label: String { self == .p720 ? "720p" : "1080p" }
    }

    enum Codec: Int, Codable, CaseIterable, Identifiable {
        case h264 = 0, hevc = 1
        var id: Int { rawValue }
        var label: String { self == .h264 ? "H.264" : "HEVC" }
    }

    var resolution: Resolution = .p1080
    var fps: Int = 60
    var codec: Codec = .hevc
    /// kbps; 0 = console default for the resolution
    var bitrate: Int = 0
    var frameGeneration = false
    var upscaling = false
    var showStats = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        resolution = try c.decodeIfPresent(Resolution.self, forKey: .resolution) ?? .p1080
        fps = try c.decodeIfPresent(Int.self, forKey: .fps) ?? 60
        codec = try c.decodeIfPresent(Codec.self, forKey: .codec) ?? .hevc
        bitrate = try c.decodeIfPresent(Int.self, forKey: .bitrate) ?? 0
        frameGeneration = try c.decodeIfPresent(Bool.self, forKey: .frameGeneration) ?? false
        upscaling = try c.decodeIfPresent(Bool.self, forKey: .upscaling) ?? false
        showStats = try c.decodeIfPresent(Bool.self, forKey: .showStats) ?? true
    }
}

/// App data saved on the device.
@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    @Published var consoles: [Console] = [] { didSet { save(consoles, key: "consoles") } }
    @Published var settings = StreamSettings() { didSet { save(settings, key: "streamSettings") } }
    /// 8-byte PSN account ID used for pairing.
    @Published var accountID: Data? { didSet { UserDefaults.standard.set(accountID, forKey: "psnAccountID") } }

    private init() {
        consoles = load([Console].self, key: "consoles") ?? []
        settings = load(StreamSettings.self, key: "streamSettings") ?? StreamSettings()
        accountID = UserDefaults.standard.data(forKey: "psnAccountID")
    }

    var accountIDBase64: String? { accountID?.base64EncodedString() }

    func add(_ console: Console) {
        if let index = consoles.firstIndex(where: { $0.mac == console.mac && !console.mac.isEmpty }) {
            var updated = console
            updated.id = consoles[index].id
            consoles[index] = updated
        } else {
            consoles.append(console)
        }
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

/// Keeps recent engine log lines so they can be copied and shared for debugging.
final class LogStore: @unchecked Sendable {
    static let shared = LogStore()

    private let lock = NSLock()
    private var lines: [String] = []
    private let maxLines = 500
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    func add(_ message: String, level: Int = 4) {
        let tag: String
        switch level {
        case 1: tag = "E"
        case 2: tag = "W"
        case 16: tag = "D"
        default: tag = "I"
        }
        let line = "\(formatter.string(from: Date())) [\(tag)] \(message)"
        lock.lock()
        lines.append(line)
        if lines.count > maxLines { lines.removeFirst(lines.count - maxLines) }
        lock.unlock()
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }

    func clear() {
        lock.lock()
        lines.removeAll()
        lock.unlock()
    }
}

/// C log callback shared by pairing and streaming.
let plLogCallback: PLLogCb = { level, msg, _ in
    guard let msg else { return }
    LogStore.shared.add(String(cString: msg), level: Int(level))
}
