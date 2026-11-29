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
    /// Address to use away from home (VPN IP, Tailscale IP or a forwarded hostname).
    var remoteHost: String = ""
    var lastPlayed: Date?

    init(name: String, host: String, ps5: Bool, mac: Data, registKey: Data, rpKey: Data) {
        self.name = name
        self.host = host
        self.ps5 = ps5
        self.mac = mac
        self.registKey = registKey
        self.rpKey = rpKey
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        host = try c.decode(String.self, forKey: .host)
        ps5 = try c.decodeIfPresent(Bool.self, forKey: .ps5) ?? true
        mac = try c.decodeIfPresent(Data.self, forKey: .mac) ?? Data()
        registKey = try c.decode(Data.self, forKey: .registKey)
        rpKey = try c.decode(Data.self, forKey: .rpKey)
        remoteHost = try c.decodeIfPresent(String.self, forKey: .remoteHost) ?? ""
        lastPlayed = try c.decodeIfPresent(Date.self, forKey: .lastPlayed)
    }

    var modelName: String { ps5 ? "PlayStation 5" : "PlayStation 4" }
}

/// Video, enhancement and session options.
struct StreamSettings: Codable, Equatable {
    enum Resolution: Int, Codable, CaseIterable, Identifiable {
        case p360 = 1, p540 = 2, p720 = 3, p1080 = 4
        var id: Int { rawValue }
        var label: String {
            switch self {
            case .p360: return "360p"
            case .p540: return "540p"
            case .p720: return "720p"
            case .p1080: return "1080p"
            }
        }
    }

    enum Codec: Int, Codable, CaseIterable, Identifiable {
        case h264 = 0, hevc = 1, hevcHDR = 2
        var id: Int { rawValue }
        var label: String {
            switch self {
            case .h264: return "H.264"
            case .hevc: return "HEVC"
            case .hevcHDR: return "HEVC HDR"
            }
        }
    }

    enum Preset: String, Codable, CaseIterable, Identifiable {
        case lowLatency, balanced, quality, ultra, dataSaver, custom
        var id: String { rawValue }
        var label: String {
            switch self {
            case .lowLatency: return "Low latency"
            case .balanced: return "Balanced"
            case .quality: return "High quality"
            case .ultra: return "Ultra"
            case .dataSaver: return "Data saver"
            case .custom: return "Custom"
            }
        }
        var detail: String {
            switch self {
            case .lowLatency: return "720p · 60 fps · H.264 · 8 Mbps"
            case .balanced: return "1080p · 60 fps · HEVC · 12 Mbps"
            case .quality: return "1080p · 60 fps · HEVC · 20 Mbps"
            case .ultra: return "1080p · 60 fps · HEVC · 30 Mbps"
            case .dataSaver: return "540p · 30 fps · HEVC · 3 Mbps"
            case .custom: return "Your own settings"
            }
        }
        var icon: String {
            switch self {
            case .lowLatency: return "bolt.fill"
            case .balanced: return "dial.medium.fill"
            case .quality: return "sparkles"
            case .ultra: return "crown.fill"
            case .dataSaver: return "leaf.fill"
            case .custom: return "slider.horizontal.3"
            }
        }
    }

    enum ExitAction: String, Codable, CaseIterable, Identifiable {
        case ask, keepOn, rest
        var id: String { rawValue }
        var label: String {
            switch self {
            case .ask: return "Ask every time"
            case .keepOn: return "Leave console on"
            case .rest: return "Put console in rest mode"
            }
        }
    }

    var preset: Preset = .balanced
    var resolution: Resolution = .p1080
    var fps: Int = 60
    var codec: Codec = .hevc
    /// kbps; 0 = console default for the resolution
    var bitrate: Int = 12000
    var frameGeneration = false
    var upscaling = false
    var showStats = true
    var fillScreen = false
    var audioEnabled = true
    var unstableNetworkMode = false
    var wakeOnConnect = true
    var exitAction: ExitAction = .ask

    mutating func apply(_ preset: Preset) {
        self.preset = preset
        switch preset {
        case .lowLatency: resolution = .p720; fps = 60; codec = .h264; bitrate = 8000
        case .balanced: resolution = .p1080; fps = 60; codec = .hevc; bitrate = 12000
        case .quality: resolution = .p1080; fps = 60; codec = .hevc; bitrate = 20000
        case .ultra: resolution = .p1080; fps = 60; codec = .hevc; bitrate = 30000
        case .dataSaver: resolution = .p540; fps = 30; codec = .hevc; bitrate = 3000
        case .custom: break
        }
    }

    var summary: String {
        "\(resolution.label) · \(fps) fps · \(codec.label) · \(bitrate == 0 ? "Auto" : "\(bitrate / 1000) Mbps")"
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = StreamSettings()
        preset = try c.decodeIfPresent(Preset.self, forKey: .preset) ?? .custom
        resolution = try c.decodeIfPresent(Resolution.self, forKey: .resolution) ?? d.resolution
        fps = try c.decodeIfPresent(Int.self, forKey: .fps) ?? d.fps
        codec = try c.decodeIfPresent(Codec.self, forKey: .codec) ?? d.codec
        bitrate = try c.decodeIfPresent(Int.self, forKey: .bitrate) ?? d.bitrate
        frameGeneration = try c.decodeIfPresent(Bool.self, forKey: .frameGeneration) ?? d.frameGeneration
        upscaling = try c.decodeIfPresent(Bool.self, forKey: .upscaling) ?? d.upscaling
        showStats = try c.decodeIfPresent(Bool.self, forKey: .showStats) ?? d.showStats
        fillScreen = try c.decodeIfPresent(Bool.self, forKey: .fillScreen) ?? d.fillScreen
        audioEnabled = try c.decodeIfPresent(Bool.self, forKey: .audioEnabled) ?? d.audioEnabled
        unstableNetworkMode = try c.decodeIfPresent(Bool.self, forKey: .unstableNetworkMode) ?? d.unstableNetworkMode
        wakeOnConnect = try c.decodeIfPresent(Bool.self, forKey: .wakeOnConnect) ?? d.wakeOnConnect
        exitAction = try c.decodeIfPresent(ExitAction.self, forKey: .exitAction) ?? d.exitAction
    }
}

/// Controller and on-screen control options.
struct ControlSettings: Codable, Equatable {
    enum TouchMode: String, Codable, CaseIterable, Identifiable {
        case auto, always, never
        var id: String { rawValue }
        var label: String {
            switch self {
            case .auto: return "When no controller"
            case .always: return "Always"
            case .never: return "Never"
            }
        }
    }

    var touchMode: TouchMode = .auto
    var touchOpacity: Double = 0.7
    var touchScale: Double = 1.0
    var touchHaptics = true
    var rumble = true
    var rumbleStrength: Double = 1.0
    var adaptiveTriggers = true
    var lightBar = true
    var motion = false
    var swapConfirm = false
    var invertRightY = false
    var deadzone: Double = 0.06
    var chords = true
    /// Floating sticks: how far (fraction of the stick's travel) the thumb can be from the
    /// stick's center before it counts as input. Inside it, the stick slowly recenters on the thumb.
    var stickRecenter: Double = 0.15
    var layouts: [ControllerLayout] = [.standard()]
    var activeLayoutID: UUID?

    /// The on-screen layout in use.
    var activeLayout: ControllerLayout {
        get { (layouts.first(where: { $0.id == activeLayoutID }) ?? layouts.first ?? .standard()).normalized() }
        set {
            if let index = layouts.firstIndex(where: { $0.id == newValue.id }) {
                layouts[index] = newValue
            } else {
                layouts.append(newValue)
            }
            activeLayoutID = newValue.id
        }
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ControlSettings()
        touchMode = try c.decodeIfPresent(TouchMode.self, forKey: .touchMode) ?? d.touchMode
        touchOpacity = try c.decodeIfPresent(Double.self, forKey: .touchOpacity) ?? d.touchOpacity
        touchScale = try c.decodeIfPresent(Double.self, forKey: .touchScale) ?? d.touchScale
        touchHaptics = try c.decodeIfPresent(Bool.self, forKey: .touchHaptics) ?? d.touchHaptics
        rumble = try c.decodeIfPresent(Bool.self, forKey: .rumble) ?? d.rumble
        rumbleStrength = try c.decodeIfPresent(Double.self, forKey: .rumbleStrength) ?? d.rumbleStrength
        adaptiveTriggers = try c.decodeIfPresent(Bool.self, forKey: .adaptiveTriggers) ?? d.adaptiveTriggers
        lightBar = try c.decodeIfPresent(Bool.self, forKey: .lightBar) ?? d.lightBar
        motion = try c.decodeIfPresent(Bool.self, forKey: .motion) ?? d.motion
        swapConfirm = try c.decodeIfPresent(Bool.self, forKey: .swapConfirm) ?? d.swapConfirm
        invertRightY = try c.decodeIfPresent(Bool.self, forKey: .invertRightY) ?? d.invertRightY
        deadzone = try c.decodeIfPresent(Double.self, forKey: .deadzone) ?? d.deadzone
        chords = try c.decodeIfPresent(Bool.self, forKey: .chords) ?? d.chords
        stickRecenter = try c.decodeIfPresent(Double.self, forKey: .stickRecenter) ?? d.stickRecenter
        layouts = try c.decodeIfPresent([ControllerLayout].self, forKey: .layouts) ?? d.layouts
        if layouts.isEmpty { layouts = [.standard()] }
        activeLayoutID = try c.decodeIfPresent(UUID.self, forKey: .activeLayoutID)
    }
}

/// A player profile: its own PSN account and paired consoles.
struct Profile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var accountID: Data?
    var consoles: [Console] = []
    var onlineId: String?
    var avatarURL: String?

    init(name: String, accountID: Data? = nil, consoles: [Console] = []) {
        self.name = name
        self.accountID = accountID
        self.consoles = consoles
    }
}

/// App data saved on the device.
@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    /// Consoles of the active profile.
    @Published var consoles: [Console] = [] { didSet { syncActive { $0.consoles = consoles } } }
    @Published var settings = StreamSettings() { didSet { save(settings, key: "streamSettings") } }
    @Published var controls = ControlSettings() { didSet { save(controls, key: "controlSettings") } }
    /// 8-byte PSN account ID of the active profile, used for pairing and streaming.
    @Published var accountID: Data? { didSet { syncActive { $0.accountID = accountID } } }
    @Published var onboardingDone: Bool { didSet { UserDefaults.standard.set(onboardingDone, forKey: "onboardingDone") } }
    @Published private(set) var profiles: [Profile] = [] { didSet { save(profiles, key: "profiles") } }
    @Published private(set) var activeProfileID = UUID() {
        didSet { UserDefaults.standard.set(activeProfileID.uuidString, forKey: "activeProfile") }
    }

    private var switching = false

    private init() {
        onboardingDone = UserDefaults.standard.bool(forKey: "onboardingDone")
        settings = load(StreamSettings.self, key: "streamSettings") ?? StreamSettings()
        controls = load(ControlSettings.self, key: "controlSettings") ?? ControlSettings()

        var loaded = load([Profile].self, key: "profiles") ?? []
        if loaded.isEmpty {
            // First run of a version with profiles: move existing data into "Player 1".
            let legacyConsoles = load([Console].self, key: "consoles") ?? []
            loaded = [Profile(name: "Player 1",
                              accountID: UserDefaults.standard.data(forKey: "psnAccountID"),
                              consoles: legacyConsoles)]
        }
        let savedActive = UserDefaults.standard.string(forKey: "activeProfile").flatMap(UUID.init(uuidString:))
        let active = loaded.first(where: { $0.id == savedActive }) ?? loaded[0]

        switching = true
        profiles = loaded
        activeProfileID = active.id
        consoles = active.consoles
        accountID = active.accountID
        switching = false

        // People who paired before onboarding existed don't need it.
        if loaded.contains(where: { !$0.consoles.isEmpty }) { onboardingDone = true }
    }

    var activeProfile: Profile {
        profiles.first(where: { $0.id == activeProfileID }) ?? profiles[0]
    }

    var accountIDBase64: String? { accountID?.base64EncodedString() }

    private func syncActive(_ change: (inout Profile) -> Void) {
        guard !switching, let index = profiles.firstIndex(where: { $0.id == activeProfileID }) else { return }
        change(&profiles[index])
    }

    // MARK: Profiles

    func switchProfile(to id: UUID) {
        guard id != activeProfileID, let profile = profiles.first(where: { $0.id == id }) else { return }
        switching = true
        activeProfileID = id
        consoles = profile.consoles
        accountID = profile.accountID
        switching = false
        LogStore.shared.add("Switched to profile \(profile.name)")
    }

    /// Adds a profile. It only becomes active when you switch to it.
    @discardableResult
    func addProfile(named name: String, switchTo: Bool = false) -> Profile {
        let profile = Profile(name: name.isEmpty ? "Player \(profiles.count + 1)" : name)
        profiles.append(profile)
        if switchTo { switchProfile(to: profile.id) }
        return profile
    }

    func renameProfile(_ id: UUID, to name: String) {
        guard let index = profiles.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
        profiles[index].name = name
    }

    /// Deletes a profile with its sign-in and paired consoles. Deleting the active
    /// profile switches to another one; deleting the last one leaves a fresh "Player 1".
    func deleteProfile(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        if profiles.count == 1 {
            let fresh = Profile(name: "Player 1")
            switching = true
            profiles = [fresh]
            activeProfileID = fresh.id
            consoles = []
            accountID = nil
            switching = false
        } else {
            if id == activeProfileID, let other = profiles.first(where: { $0.id != id }) {
                switchProfile(to: other.id)
            }
            profiles.removeAll { $0.id == id }
        }
        PSNSocialAuth.deleteTokens(for: id)
        LogStore.shared.add("Deleted a profile")
    }

    /// Saves PSN details (from the social sign-in) on the active profile.
    func updateActiveIdentity(onlineId: String?, avatarURL: String?, accountID: Data?) {
        syncActive {
            if let onlineId { $0.onlineId = onlineId }
            if let avatarURL { $0.avatarURL = avatarURL }
        }
        // The PSN sign-in is the source of truth for the account used to pair and play.
        if let accountID, accountID != self.accountID { self.accountID = accountID }
    }

    /// Signs the active profile out of PSN completely.
    func signOutActive() {
        accountID = nil
        syncActive {
            $0.onlineId = nil
            $0.avatarURL = nil
        }
    }

    // MARK: Consoles

    func add(_ console: Console) {
        if let index = consoles.firstIndex(where: { $0.mac == console.mac && !console.mac.isEmpty }) {
            var updated = console
            updated.id = consoles[index].id
            updated.remoteHost = consoles[index].remoteHost
            consoles[index] = updated
        } else {
            consoles.append(console)
        }
    }

    func update(_ console: Console) {
        if let index = consoles.firstIndex(where: { $0.id == console.id }) {
            consoles[index] = console
        }
    }

    func markPlayed(_ id: UUID) {
        if let index = consoles.firstIndex(where: { $0.id == id }) {
            consoles[index].lastPlayed = Date()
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
