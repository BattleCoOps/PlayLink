import Foundation
import Security
import SwiftUI
import WebKit

// Unofficial PSN account & social services, as used by the PlayStation App and
// documented by the open-source psn-api / psnawp projects.

// MARK: - Tokens

struct PSNTokens: Codable {
    var accessToken: String
    var refreshToken: String
    var expiry: Date
}

enum PSNSocialAuth {
    static let clientID = "09515159-7237-4370-9b40-3806e67c0891"
    static let basicAuth = "Basic MDk1MTUxNTktNzIzNy00MzcwLTliNDAtMzgwNmU2N2MwODkxOnVjUGprYTV0bnRCMktxc1A="
    static let redirect = "com.scee.psxandroid.scecompcall://redirect"
    static let scope = "psn:mobile.v2.core psn:clientapp"
    static let tokenURL = URL(string: "https://ca.account.sony.com/api/authz/v3/oauth/token")!

    static var loginURL: URL {
        var c = URLComponents(string: "https://ca.account.sony.com/api/authz/v3/oauth/authorize")!
        c.queryItems = [
            .init(name: "access_type", value: "offline"),
            .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: scope),
        ]
        return c.url!
    }

    static func exchange(code: String) async throws -> PSNTokens {
        try await requestTokens([
            .init(name: "code", value: code),
            .init(name: "redirect_uri", value: redirect),
            .init(name: "grant_type", value: "authorization_code"),
            .init(name: "token_format", value: "jwt"),
        ])
    }

    static func refresh(_ tokens: PSNTokens) async throws -> PSNTokens {
        try await requestTokens([
            .init(name: "refresh_token", value: tokens.refreshToken),
            .init(name: "grant_type", value: "refresh_token"),
            .init(name: "token_format", value: "jwt"),
            .init(name: "scope", value: scope),
        ])
    }

    private static func requestTokens(_ form: [URLQueryItem]) async throws -> PSNTokens {
        var body = URLComponents()
        body.queryItems = form
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue(basicAuth, forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data((body.percentEncodedQuery ?? "").utf8)
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access_token"] as? String,
              let refresh = json["refresh_token"] as? String else {
            throw PSNError.server("Sign-in failed: \(String(decoding: data.prefix(200), as: UTF8.self))")
        }
        let expiresIn = (json["expires_in"] as? Double) ?? 3600
        return PSNTokens(accessToken: access, refreshToken: refresh, expiry: Date().addingTimeInterval(expiresIn - 60))
    }

    // Keychain, one entry per profile.
    private static func key(_ profile: UUID) -> String { "psn.social.\(profile.uuidString)" }

    static func loadTokens(for profile: UUID) -> PSNTokens? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key(profile),
            kSecReturnData as String: true,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(PSNTokens.self, from: data)
    }

    static func saveTokens(_ tokens: PSNTokens, for profile: UUID) {
        guard let data = try? JSONEncoder().encode(tokens) else { return }
        deleteTokens(for: profile)
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key(profile),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data,
        ]
        SecItemAdd(item as CFDictionary, nil)
    }

    static func deleteTokens(for profile: UUID) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key(profile),
        ]
        SecItemDelete(query as CFDictionary)
    }
}

enum PSNError: LocalizedError {
    case notSignedIn
    case server(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Connect your PSN account first."
        case .server(let text): return text
        }
    }
}

// MARK: - Models

struct PSNUser: Identifiable, Equatable, Hashable {
    let id: String // accountId
    var onlineId: String
    var avatarURL: URL?
    var aboutMe: String = ""
    var isPlus = false
    var presence: Presence = Presence()

    struct Presence: Equatable, Hashable {
        var online = false
        var platform: String?
        var game: String?
        var gameStatus: String?
        var lastOnline: Date?

        var label: String {
            if online {
                if let game { return "Playing \(game)" }
                return "Online\(platform.map { " on \($0)" } ?? "")"
            }
            if let lastOnline {
                return "Last online " + lastOnline.formatted(.relative(presentation: .named))
            }
            return "Offline"
        }
    }
}

struct PSNMessage: Identifiable, Equatable {
    enum Kind: Equatable {
        case text, image, sticker, voice, video, other(Int)
    }

    let id: String
    let body: String
    let senderID: String
    let senderName: String
    let date: Date
    var kind: Kind = .text
    /// Attachment stored on PSN (download with PSNClient.resource).
    var resourceID: String?
    /// Media-gallery item (clips and screenshots shared from a console). Look up with PSNClient.mediaLinks.
    var ugcID: String?
    /// Direct link to the attachment, when PSN provides one (e.g. stickers).
    var mediaURL: URL?
    /// Preview image for video clips, when PSN provides one.
    var posterURL: URL?

    /// Short text for chat lists.
    var preview: String {
        switch kind {
        case .text: return body
        case .image: return "📷 Photo"
        case .sticker: return "Sticker"
        case .voice: return "🎤 Voice message"
        case .video: return "🎬 Video"
        case .other: return body.isEmpty ? "Attachment" : body
        }
    }
}

struct PSNGroup: Identifiable, Equatable {
    let id: String
    var name: String
    var memberIDs: [String]
    var latest: PSNMessage?
    var unread: Bool
}

struct PSNGame: Identifiable, Equatable {
    let id: String
    let name: String
    let imageURL: URL?
    let lastPlayed: Date?
    let playCount: Int
}

// MARK: - API client

/// Authenticated calls to the PSN services. One instance per profile.
actor PSNClient {
    let profileID: UUID
    private var tokens: PSNTokens?
    private(set) var accountID: String?

    init(profileID: UUID) {
        self.profileID = profileID
        tokens = PSNSocialAuth.loadTokens(for: profileID)
    }

    var isSignedIn: Bool { tokens != nil }

    func signIn(code: String) async throws {
        let new = try await PSNSocialAuth.exchange(code: code)
        tokens = new
        PSNSocialAuth.saveTokens(new, for: profileID)
    }

    func signOut() {
        tokens = nil
        accountID = nil
        PSNSocialAuth.deleteTokens(for: profileID)
    }

    private func validToken() async throws -> String {
        guard var current = tokens else { throw PSNError.notSignedIn }
        if current.expiry < Date() {
            current = try await PSNSocialAuth.refresh(current)
            tokens = current
            PSNSocialAuth.saveTokens(current, for: profileID)
        }
        return current.accessToken
    }

    private static let base = "https://m.np.playstation.com/api"

    func call(_ method: String = "GET", _ url: String, query: [String: String] = [:], json: [String: Any]? = nil) async throws -> Any? {
        let data = try await callData(method, url, query: query, json: json)
        return data.isEmpty ? nil : try? JSONSerialization.jsonObject(with: data)
    }

    func callData(_ method: String = "GET", _ url: String, query: [String: String] = [:], json: [String: Any]? = nil) async throws -> Data {
        var components = URLComponents(string: url)!
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("Bearer \(try await validToken())", forHTTPHeaderField: "Authorization")
        request.setValue(Locale.preferredLanguages.first ?? "en-US", forHTTPHeaderField: "Accept-Language")
        request.setValue(Locale.current.region?.identifier ?? "US", forHTTPHeaderField: "Country")
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let text = String(decoding: data.prefix(300), as: UTF8.self)
            LogStore.shared.add("PSN \(method) \(components.path) → \(status): \(text)", level: 2)
            if status == 401 || status == 403 { throw PSNError.server("PSN refused the request (\(status)). Try connecting your account again.") }
            throw PSNError.server("PSN error \(status)")
        }
        return data
    }

    // MARK: Me

    func myAccountID() async throws -> String {
        if let accountID { return accountID }
        let json = try await call("GET", "https://dms.api.playstation.com/api/v1/devices/accounts/me") as? [String: Any]
        guard let id = (json?["accountId"] as? String) ?? (json?["accountId"] as? NSNumber)?.stringValue else {
            throw PSNError.server("Couldn't read your account ID")
        }
        accountID = id
        return id
    }

    func profile(_ accountID: String) async throws -> PSNUser {
        let json = try await call("GET", "\(Self.base)/userProfile/v1/internal/users/\(accountID)/profiles") as? [String: Any] ?? [:]
        return Self.parseProfile(json, id: accountID)
    }

    private static func parseProfile(_ json: [String: Any], id: String) -> PSNUser {
        let avatars = json["avatars"] as? [[String: Any]] ?? []
        let preferred = ["xl", "l", "m", "s"]
        let avatar = preferred.lazy.compactMap { size in
            avatars.first(where: { ($0["size"] as? String) == size })?["url"] as? String
        }.first
        return PSNUser(id: id,
                       onlineId: json["onlineId"] as? String ?? "Player",
                       avatarURL: avatar.flatMap(URL.init(string:)),
                       aboutMe: json["aboutMe"] as? String ?? "",
                       isPlus: json["isPlus"] as? Bool ?? false)
    }

    // MARK: Friends

    func friends() async throws -> [PSNUser] {
        let json = try await call("GET", "\(Self.base)/userProfile/v1/internal/users/me/friends", query: ["limit": "1000"]) as? [String: Any]
        let ids = json?["friends"] as? [String] ?? []
        return try await profilesWithPresence(ids)
    }

    func friendRequests() async throws -> [PSNUser] {
        let json = try await call("GET", "\(Self.base)/userProfile/v1/internal/users/me/friends/receivedRequests") as? [String: Any]
        let ids = (json?["receivedRequests"] as? [[String: Any]] ?? []).compactMap { $0["accountId"] as? String }
        var users: [PSNUser] = []
        for id in ids {
            if let user = try? await profile(id) { users.append(user) }
        }
        return users
    }

    func acceptFriendRequest(_ accountID: String) async throws {
        _ = try await call("PUT", "\(Self.base)/userProfile/v1/internal/users/me/friends/\(accountID)")
    }

    /// Declines a request or removes a friend.
    func removeFriend(_ accountID: String) async throws {
        _ = try await call("DELETE", "\(Self.base)/userProfile/v1/internal/users/me/friends/\(accountID)")
    }

    private func profilesWithPresence(_ ids: [String]) async throws -> [PSNUser] {
        var users: [PSNUser] = []
        await withTaskGroup(of: PSNUser?.self) { group in
            for id in ids.prefix(300) {
                group.addTask { try? await self.profile(id) }
            }
            for await user in group {
                if let user { users.append(user) }
            }
        }
        let presences = (try? await presence(users.map(\.id))) ?? [:]
        for i in users.indices {
            if let p = presences[users[i].id] { users[i].presence = p }
        }
        return users.sorted {
            if $0.presence.online != $1.presence.online { return $0.presence.online }
            return $0.onlineId.lowercased() < $1.onlineId.lowercased()
        }
    }

    func presence(_ ids: [String]) async throws -> [String: PSNUser.Presence] {
        var result: [String: PSNUser.Presence] = [:]
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for chunk in stride(from: 0, to: ids.count, by: 100).map({ Array(ids[$0..<min($0 + 100, ids.count)]) }) {
            let json = try await call("GET", "\(Self.base)/userProfile/v2/internal/users/basicPresences", query: [
                "type": "primary",
                "accountIds": chunk.joined(separator: ","),
                "platforms": "PS4,PS5,MOBILE_APP,PSPC",
                "withOwnGameTitleInfo": "true",
            ]) as? [String: Any]
            for entry in json?["basicPresences"] as? [[String: Any]] ?? [] {
                guard let id = entry["accountId"] as? String else { continue }
                let platform = entry["primaryPlatformInfo"] as? [String: Any]
                let game = (entry["gameTitleInfoList"] as? [[String: Any]])?.first
                let last = (platform?["lastOnlineDate"] as? String) ?? (entry["lastAvailableDate"] as? String)
                result[id] = PSNUser.Presence(
                    online: (platform?["onlineStatus"] as? String) == "online",
                    platform: platform?["platform"] as? String,
                    game: game?["titleName"] as? String,
                    gameStatus: game?["gameStatus"] as? String,
                    lastOnline: last.flatMap { iso.date(from: $0) })
            }
        }
        return result
    }

    // MARK: Messages

    private static let lounge = "\(base)/gamingLoungeGroups/v1"

    func groups() async throws -> [PSNGroup] {
        let me = try await myAccountID()
        let json = try await call("GET", "\(Self.lounge)/members/me/groups", query: [
            "includeFields": "groupName,groupIcon,members,mainThread,joinedTimestamp,modifiedTimestamp,isFavorite,existsNewArrival",
            "limit": "50",
            "offset": "0",
        ]) as? [String: Any]
        return (json?["groups"] as? [[String: Any]] ?? []).compactMap { g in
            guard let id = g["groupId"] as? String else { return nil }
            let members = g["members"] as? [[String: Any]] ?? []
            let others = members.filter { ($0["accountId"] as? String) != me }
            let customName = (g["groupName"] as? [String: Any])?["value"] as? String ?? ""
            let name = customName.isEmpty
                ? others.compactMap { $0["onlineId"] as? String }.joined(separator: ", ")
                : customName
            let thread = g["mainThread"] as? [String: Any]
            let latest = (thread?["latestMessage"] as? [String: Any]).flatMap(Self.parseMessage)
            return PSNGroup(id: id, name: name.isEmpty ? "Group" : name,
                            memberIDs: members.compactMap { $0["accountId"] as? String },
                            latest: latest, unread: g["existsNewArrival"] as? Bool ?? false)
        }
    }

    func messages(in groupID: String) async throws -> [PSNMessage] {
        let json = try await call("GET", "\(Self.lounge)/members/me/groups/\(groupID)/threads/\(groupID)/messages",
                                  query: ["limit": "50"]) as? [String: Any]
        let messages = (json?["messages"] as? [[String: Any]] ?? []).compactMap(Self.parseMessage)
        return messages.sorted { $0.date < $1.date }
    }

    func send(_ text: String, to groupID: String) async throws {
        _ = try await call("POST", "\(Self.lounge)/groups/\(groupID)/threads/\(groupID)/messages",
                           json: ["messageType": 1, "body": text])
    }

    /// Finds the existing one-to-one chat with a friend, or starts a new one.
    func chat(with friendID: String) async throws -> String {
        let me = try await myAccountID()
        if let existing = try? await groups().first(where: { Set($0.memberIDs) == Set([me, friendID]) }) {
            return existing.id
        }
        let json = try await call("POST", "\(Self.lounge)/groups", json: ["invitees": [["accountId": friendID]]]) as? [String: Any]
        guard let id = json?["groupId"] as? String else { throw PSNError.server("Couldn't start the chat") }
        return id
    }

    private static func parseMessage(_ m: [String: Any]) -> PSNMessage? {
        guard let uid = m["messageUid"] as? String else { return nil }
        let sender = m["sender"] as? [String: Any]
        let millis = Double(m["createdTimestamp"] as? String ?? "") ?? 0
        let type = (m["messageType"] as? Int) ?? (m["alternativeMessageType"] as? Int) ?? 1
        let body = m["body"] as? String ?? ""
        let detail = m["messageDetail"]

        let kind: PSNMessage.Kind
        switch type {
        case 1: kind = .text
        case 3: kind = .image
        case 1013: kind = .sticker
        case 1011: kind = .voice
        case 210: kind = .video
        default: kind = .other(type)
        }

        var message = PSNMessage(id: uid, body: body,
                                 senderID: sender?["accountId"] as? String ?? "",
                                 senderName: sender?["onlineId"] as? String ?? "",
                                 date: Date(timeIntervalSince1970: millis / 1000),
                                 kind: kind)
        if kind != .text {
            // Each kind keeps its details under its own key, e.g. videoMessageDetail.ugcId,
            // imageMessageDetail.resourceId and stickerMessageDetail.imageUrl.
            let all = detail as? [String: Any]
            let specificKey: String? = {
                switch kind {
                case .image: return "imageMessageDetail"
                case .video: return "videoMessageDetail"
                case .sticker: return "stickerMessageDetail"
                case .voice: return all?.keys.first { $0.lowercased().contains("audio") || $0.lowercased().contains("voice") }
                default: return nil
                }
            }()
            let scope: Any? = specificKey.flatMap { all?[$0] } ?? detail
            message.resourceID = findValue(in: scope, where: { $0.lowercased() == "resourceid" })
            message.ugcID = findValue(in: scope, where: { $0.lowercased() == "ugcid" })
            let links = urls(in: scope)
            switch kind {
            case .video:
                message.mediaURL = pick(links, prefer: ["downloadurl", "videourl"], containing: ["video", "download", "movie", "stream", "mp4", "m3u8"])
                message.posterURL = pick(links, prefer: ["thumbnailurl", "screenshoturl"], containing: ["thumbnail", "screenshot", "preview", "poster", "image"])
            case .voice:
                message.mediaURL = pick(links, prefer: ["downloadurl", "audiourl"], containing: ["audio", "voice", "download", "sound"])
            default:
                message.mediaURL = pick(links, prefer: ["imageurl", "screenshoturl", "downloadurl"], containing: ["image", "screenshot", "download"])
            }
            if message.resourceID == nil && message.mediaURL == nil && message.ugcID == nil {
                logUnknown(type: type, detail: detail)
            }
        }
        return message
    }

    /// Every web link in an attachment's details, with the (lowercased) name of the field holding it.
    static func urls(in object: Any?) -> [(key: String, url: URL)] {
        var found: [(key: String, url: URL)] = []
        func walk(_ value: Any?, key: String) {
            if let dict = value as? [String: Any] {
                for (k, v) in dict.sorted(by: { $0.key < $1.key }) { walk(v, key: k.lowercased()) }
            } else if let array = value as? [Any] {
                for v in array { walk(v, key: key) }
            } else if let text = value as? String, let url = URL(string: text),
                      let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" {
                found.append((key, url))
            }
        }
        walk(object, key: "")
        return found
    }

    /// Chooses the most suitable link: an exact field name first, then a field or file name containing a hint.
    /// Never picks sticker manifests.
    static func pick(_ links: [(key: String, url: URL)], prefer exact: [String], containing hints: [String]) -> URL? {
        let usable = links.filter { !$0.key.contains("manifest") }
        for name in exact {
            if let match = usable.first(where: { $0.key == name }) { return match.url }
        }
        for hint in hints {
            if let match = usable.first(where: { $0.key.contains(hint) || $0.url.pathExtension.lowercased() == hint }) {
                return match.url
            }
        }
        return nil
    }

    /// Looks through an attachment's details for the first matching string value.
    private static func findValue(in object: Any?, where matches: (String) -> Bool) -> String? {
        if let dict = object as? [String: Any] {
            for (key, value) in dict {
                if matches(key), let text = value as? String, !text.isEmpty { return text }
            }
            for value in dict.values {
                if let found = findValue(in: value, where: matches) { return found }
            }
        } else if let array = object as? [Any] {
            for value in array {
                if let found = findValue(in: value, where: matches) { return found }
            }
        }
        return nil
    }

    nonisolated(unsafe) private static var loggedTypes = Set<Int>()

    private static func logUnknown(type: Int, detail: Any?) {
        guard !loggedTypes.contains(type) else { return }
        loggedTypes.insert(type)
        var text = "nil"
        if let detail, JSONSerialization.isValidJSONObject(detail),
           let data = try? JSONSerialization.data(withJSONObject: detail) {
            text = String(decoding: data.prefix(400), as: UTF8.self)
        }
        LogStore.shared.add("PSN message type \(type) has no attachment link: \(text)", level: 2)
    }

    /// Downloads a chat attachment (photo, sticker, voice message).
    func resource(groupID: String, resourceID: String) async throws -> Data {
        try await callData("GET", "\(Self.lounge)/groups/\(groupID)/resources/\(resourceID)")
    }

    struct MediaLinks {
        var video: URL?
        var image: URL?
        var poster: URL?
        let fetched = Date()
    }

    private var mediaLinkCache: [String: MediaLinks] = [:]
    nonisolated(unsafe) private static var loggedMediaKeys = false

    /// Links for a clip or screenshot shared from a console's media gallery.
    /// PSN signs these links for a limited time, so they're only reused for a few minutes.
    func mediaLinks(_ ugcID: String) async throws -> MediaLinks {
        if let cached = mediaLinkCache[ugcID], Date().timeIntervalSince(cached.fetched) < 300 { return cached }
        let json = try await call("GET", "\(Self.base)/gameMediaService/v2/c2s/ugc/\(ugcID)/url")
        let links = Self.urls(in: json)
        if !Self.loggedMediaKeys {
            Self.loggedMediaKeys = true
            let keys = (json as? [String: Any])?.keys.sorted().joined(separator: ", ") ?? "none"
            LogStore.shared.add("PSN media link fields: \(keys)")
        }
        let result = MediaLinks(
            video: Self.pick(links, prefer: ["downloadurl", "videourl"], containing: ["video", "download", "mp4", "m3u8", "stream"]),
            image: Self.pick(links, prefer: ["screenshoturl", "imageurl"], containing: ["screenshot", "image"]),
            poster: Self.pick(links, prefer: ["thumbnailurl", "screenshoturl"], containing: ["thumbnail", "preview", "poster", "screenshot"])
        )
        if result.video == nil && result.image == nil {
            LogStore.shared.add("PSN media \(ugcID) returned no usable link", level: 2)
            throw PSNError.server("No link for this clip")
        }
        mediaLinkCache[ugcID] = result
        return result
    }

    /// Downloads a signed media link. Tries it as-is first (signed links reject extra sign-in headers),
    /// then once more with the PSN sign-in for Sony-hosted links that ask for it.
    func fetch(_ url: URL) async throws -> (Data, String?) {
        var (data, response) = try await URLSession.shared.data(from: url)
        var status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (status == 401 || status == 403), Self.isSonyHost(url) {
            var request = URLRequest(url: url)
            request.setValue("Bearer \(try await validToken())", forHTTPHeaderField: "Authorization")
            (data, response) = try await URLSession.shared.data(for: request)
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
        }
        guard (200..<300).contains(status) else {
            LogStore.shared.add("Attachment download from \(url.host ?? "?") → \(status)", level: 2)
            throw PSNError.server("Download failed (\(status))")
        }
        return (data, (response as? HTTPURLResponse)?.mimeType)
    }

    private static func isSonyHost(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return ["playstation.com", "playstation.net", "sony.com", "sonyentertainmentnetwork.com"]
            .contains { host == $0 || host.hasSuffix("." + $0) }
    }

    // MARK: Games

    func recentGames() async throws -> [PSNGame] {
        let me = try await myAccountID()
        let json = try await call("GET", "\(Self.base)/gamelist/v2/users/\(me)/titles",
                                  query: ["categories": "ps4_game,ps5_native_game", "limit": "30", "offset": "0"]) as? [String: Any]
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        return (json?["titles"] as? [[String: Any]] ?? []).compactMap { t in
            guard let id = t["titleId"] as? String else { return nil }
            let last = t["lastPlayedDateTime"] as? String
            return PSNGame(id: id, name: t["name"] as? String ?? id,
                           imageURL: (t["imageUrl"] as? String).flatMap(URL.init(string:)),
                           lastPlayed: last.flatMap { iso.date(from: $0) ?? plain.date(from: $0) },
                           playCount: t["playCount"] as? Int ?? 0)
        }
    }
}

// MARK: - Social state for the active profile

@MainActor
final class SocialStore: ObservableObject {
    static let shared = SocialStore()

    @Published private(set) var signedIn = false
    @Published private(set) var me: PSNUser?
    @Published private(set) var friends: [PSNUser] = []
    @Published private(set) var requests: [PSNUser] = []
    @Published private(set) var groups: [PSNGroup] = []
    @Published private(set) var games: [PSNGame] = []
    @Published private(set) var loading = false
    @Published var error: String?

    private(set) var client: PSNClient
    private var loadedProfile: UUID

    private init() {
        let id = Store.shared.activeProfile.id
        loadedProfile = id
        client = PSNClient(profileID: id)
        signedIn = PSNSocialAuth.loadTokens(for: id) != nil
    }

    /// Call when the active profile may have changed.
    func syncProfile() {
        let id = Store.shared.activeProfile.id
        guard id != loadedProfile else { return }
        loadedProfile = id
        client = PSNClient(profileID: id)
        signedIn = PSNSocialAuth.loadTokens(for: id) != nil
        me = nil
        friends = []
        requests = []
        groups = []
        games = []
    }

    func signIn(code: String) async {
        do {
            try await client.signIn(code: code)
            signedIn = true
            // One sign-in covers everything: save the account ID used for pairing right away.
            if let id = try? await client.myAccountID(), let value = UInt64(id) {
                let bytes = withUnsafeBytes(of: value.littleEndian) { Data($0) }
                Store.shared.updateActiveIdentity(onlineId: nil, avatarURL: nil, accountID: bytes)
                LogStore.shared.add("PSN signed in")
            }
            await refreshAll()
        } catch {
            self.error = error.localizedDescription
            LogStore.shared.add("PSN sign-in failed: \(error.localizedDescription)", level: 1)
        }
    }

    /// Signs the active profile out of PSN entirely (Remote Play and social).
    func signOut() async {
        Store.shared.signOutActive()
        await client.signOut()
        signedIn = false
        me = nil
        friends = []
        requests = []
        groups = []
        games = []
    }

    func refreshAll() async {
        guard signedIn else { return }
        loading = true
        defer { loading = false }
        do {
            let id = try await client.myAccountID()
            var profile = try await client.profile(id)
            if let presence = try? await client.presence([id])[id] { profile.presence = presence }
            me = profile
            let bytes = UInt64(id).map { value in withUnsafeBytes(of: value.littleEndian) { Data($0) } }
            Store.shared.updateActiveIdentity(onlineId: profile.onlineId, avatarURL: profile.avatarURL?.absoluteString, accountID: bytes)
            error = nil
        } catch {
            self.error = error.localizedDescription
            return
        }
        let client = self.client
        async let friendsTask = client.friends()
        async let requestsTask = client.friendRequests()
        async let groupsTask = client.groups()
        async let gamesTask = client.recentGames()
        friends = (try? await friendsTask) ?? friends
        requests = (try? await requestsTask) ?? requests
        groups = (try? await groupsTask) ?? groups
        games = (try? await gamesTask) ?? games
    }

    func refreshGroups() async {
        if let g = try? await client.groups() { groups = g }
    }

    func accept(_ user: PSNUser) async {
        do {
            try await client.acceptFriendRequest(user.id)
            requests.removeAll { $0.id == user.id }
            if let f = try? await client.friends() { friends = f }
        } catch { self.error = error.localizedDescription }
    }

    func decline(_ user: PSNUser) async {
        do {
            try await client.removeFriend(user.id)
            requests.removeAll { $0.id == user.id }
        } catch { self.error = error.localizedDescription }
    }

    func removeFriend(_ user: PSNUser) async {
        do {
            try await client.removeFriend(user.id)
            friends.removeAll { $0.id == user.id }
        } catch { self.error = error.localizedDescription }
    }
}

// MARK: - Sign-in sheet

/// Sony's sign-in page for PSN social features (profile, friends, messages).
struct PSNSocialSignInView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var showLegacy = false

    var body: some View {
        NavigationStack {
            ZStack {
                SocialWebView(url: PSNSocialAuth.loginURL) { code in
                    working = true
                    Task {
                        await SocialStore.shared.signIn(code: code)
                        dismiss()
                    }
                }
                if working {
                    ProgressView("Connecting…")
                        .padding(24)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .navigationTitle("Sign in to PSN")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Remote Play-only sign-in") { showLegacy = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showLegacy, onDismiss: {
                if Store.shared.accountID != nil { dismiss() }
            }) {
                PSNSignInView()
            }
        }
    }
}

private struct SocialWebView: UIViewRepresentable {
    let url: URL
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let onCode: (String) -> Void
        private var handled = false

        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url,
                  url.absoluteString.hasPrefix(PSNSocialAuth.redirect) else { return .allow }
            if !handled,
               let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                   .queryItems?.first(where: { $0.name == "code" })?.value {
                handled = true
                onCode(code)
            }
            return .cancel
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            // The custom-scheme redirect can surface as a failed load; pull the code from the failing URL.
            let nsError = error as NSError
            guard !handled,
                  let failing = nsError.userInfo[NSURLErrorFailingURLStringErrorKey] as? String,
                  failing.hasPrefix(PSNSocialAuth.redirect),
                  let code = URLComponents(string: failing)?.queryItems?.first(where: { $0.name == "code" })?.value else { return }
            handled = true
            onCode(code)
        }
    }
}
