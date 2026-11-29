import AVFoundation
import AVKit
import Photos
import SwiftUI

/// Keeps downloaded chat attachments in memory.
final class AttachmentCache: @unchecked Sendable {
    static let shared = AttachmentCache()
    private let cache = NSCache<NSString, NSData>()

    init() { cache.totalCostLimit = 80 * 1024 * 1024 }

    func data(for key: String) -> Data? { cache.object(forKey: key as NSString) as Data? }
    func store(_ data: Data, for key: String) { cache.setObject(data as NSData, forKey: key as NSString, cost: data.count) }
}

/// Downloads a message's attachment, from its direct link, from the chat's storage
/// or from the sender's media gallery (screenshots shared from a console).
@MainActor
func loadAttachment(_ message: PSNMessage, groupID: String) async throws -> Data {
    let key = message.resourceID ?? message.ugcID ?? message.mediaURL?.absoluteString ?? message.id
    if let cached = AttachmentCache.shared.data(for: key) { return cached }
    let client = SocialStore.shared.client
    let data: Data
    if let url = message.mediaURL {
        data = try await client.fetch(url).0
    } else if let resource = message.resourceID {
        data = try await client.resource(groupID: groupID, resourceID: resource)
    } else if let ugc = message.ugcID {
        let links = try await client.mediaLinks(ugc)
        guard let url = links.image ?? links.poster else { throw PSNError.server("No image link") }
        data = try await client.fetch(url).0
    } else {
        throw PSNError.server("No attachment")
    }
    AttachmentCache.shared.store(data, for: key)
    return data
}

/// What a downloaded file is, from its first bytes, so it gets a file name the players accept.
private func fileExtension(for data: Data, mimeType: String?) -> String {
    let head = Array(data.prefix(12))
    if head.count >= 12, String(decoding: head[4..<8], as: UTF8.self) == "ftyp" {
        let brand = String(decoding: head.dropFirst(8).prefix(4), as: UTF8.self)
        return brand == "qt  " ? "mov" : "mp4"
    }
    if String(decoding: data.prefix(7), as: UTF8.self) == "#EXTM3U" { return "m3u8" }
    switch mimeType {
    case "video/quicktime": return "mov"
    case "audio/mp4", "audio/aac", "audio/x-m4a": return "m4a"
    default: return "mp4"
    }
}

/// Finds where a video message's clip can be played from: a streamable link when PSN gives one,
/// otherwise a downloaded copy.
@MainActor
func clipSource(for message: PSNMessage, groupID: String) async throws -> URL {
    let client = SocialStore.shared.client
    if let ugc = message.ugcID {
        let links = try await client.mediaLinks(ugc)
        if let video = links.video { return video }
    }
    if let url = message.mediaURL { return url }
    if let resource = message.resourceID {
        let data = try await client.resource(groupID: groupID, resourceID: resource)
        return try saveClip(data, mimeType: nil, name: message.id)
    }
    LogStore.shared.add("Video message has no clip link", level: 2)
    throw PSNError.server("No clip")
}

/// Downloads a clip into a temporary file (used when streaming fails, and for saving to Photos).
@MainActor
func downloadClip(_ url: URL, name: String) async throws -> URL {
    if url.isFileURL { return url }
    let (data, mime) = try await SocialStore.shared.client.fetch(url)
    return try saveClip(data, mimeType: mime, name: name)
}

private func saveClip(_ data: Data, mimeType: String?, name: String) throws -> URL {
    let ext = fileExtension(for: data, mimeType: mimeType)
    if ext == "m3u8" { throw PSNError.server("This clip can only be streamed") }
    let safe = name.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-\(safe.isEmpty ? UUID().uuidString : safe).\(ext)")
    try data.write(to: url, options: .atomic)
    return url
}

/// Shows the right view for a non-text message.
struct AttachmentView: View {
    let message: PSNMessage
    let groupID: String

    var body: some View {
        switch message.kind {
        case .image, .sticker:
            ImageAttachment(message: message, groupID: groupID, sticker: message.kind == .sticker)
        case .voice:
            VoiceAttachment(message: message, groupID: groupID)
        case .video:
            VideoAttachment(message: message, groupID: groupID)
        case .text, .other:
            Label(message.preview, systemImage: "paperclip")
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }
}

private struct ImageAttachment: View {
    let message: PSNMessage
    let groupID: String
    let sticker: Bool
    @State private var image: UIImage?
    @State private var failed = false
    @State private var showFull = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: sticker ? 120 : 230, maxHeight: sticker ? 120 : 280)
                    .clipShape(RoundedRectangle(cornerRadius: sticker ? 0 : 16, style: .continuous))
                    .onTapGesture { if !sticker { showFull = true } }
            } else if failed {
                Label(sticker ? "Sticker" : "Photo couldn't load", systemImage: sticker ? "face.smiling" : "photo")
                    .font(.subheadline)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: sticker ? 100 : 200, height: sticker ? 100 : 150)
                    .overlay(ProgressView())
            }
        }
        .task {
            guard image == nil else { return }
            do {
                let data = try await loadAttachment(message, groupID: groupID)
                if let decoded = UIImage(data: data) { image = decoded } else { failed = true }
            } catch {
                failed = true
            }
        }
        .fullScreenCover(isPresented: $showFull) {
            if let image { PhotoViewer(image: image) }
        }
    }
}

private struct PhotoViewer: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @State private var saved = false

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .scaleEffect(zoom)
                .gesture(MagnifyGesture().onChanged { zoom = max(1, min(4, $0.magnification)) }
                    .onEnded { _ in withAnimation { zoom = 1 } })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(GlassButtonStyle())
                Spacer()
                Button {
                    UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                    saved = true
                    Theme.haptic()
                } label: {
                    Label(saved ? "Saved" : "Save", systemImage: saved ? "checkmark" : "square.and.arrow.down")
                }
                .buttonStyle(GlassButtonStyle())
            }
            .padding()
        }
        .preferredColorScheme(.dark)
    }
}

private struct VoiceAttachment: View {
    let message: PSNMessage
    let groupID: String
    @State private var player: AVAudioPlayer?
    @State private var playing = false
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        Button {
            toggle()
        } label: {
            HStack(spacing: 10) {
                Group {
                    if loading {
                        ProgressView()
                    } else {
                        Image(systemName: failed ? "exclamationmark.triangle" : (playing ? "pause.fill" : "play.fill"))
                    }
                }
                .frame(width: 24)
                Image(systemName: "waveform")
                Text(failed ? "Can't play" : durationText)
                    .font(.caption.monospacedDigit())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
        .onDisappear { player?.stop() }
    }

    private var durationText: String {
        guard let duration = player?.duration, duration > 0 else { return "Voice message" }
        return String(format: "%d:%02d", Int(duration) / 60, Int(duration) % 60)
    }

    private func toggle() {
        if let player {
            if player.isPlaying { player.pause(); playing = false } else { player.play(); playing = true }
            return
        }
        loading = true
        Task {
            defer { loading = false }
            do {
                let data = try await loadAttachment(message, groupID: groupID)
                try? AVAudioSession.sharedInstance().setCategory(.playback)
                try? AVAudioSession.sharedInstance().setActive(true)
                let newPlayer = try AVAudioPlayer(data: data)
                player = newPlayer
                newPlayer.play()
                playing = true
                let duration = newPlayer.duration
                try? await Task.sleep(nanoseconds: UInt64((duration + 0.2) * 1_000_000_000))
                if !(player?.isPlaying ?? false) { playing = false }
            } catch {
                failed = true
            }
        }
    }
}

private struct VideoAttachment: View {
    let message: PSNMessage
    let groupID: String
    @State private var poster: UIImage?
    @State private var loading = false
    @State private var failed = false
    @State private var source: URL?
    @State private var show = false

    var body: some View {
        Button {
            open()
        } label: {
            ZStack {
                if let poster {
                    Image(uiImage: poster)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 230, height: 130)
                        .clipped()
                } else {
                    LinearGradient(colors: [Color.white.opacity(0.12), Color.white.opacity(0.04)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .frame(width: 230, height: 130)
                }
                Circle()
                    .fill(.black.opacity(0.45))
                    .frame(width: 48, height: 48)
                    .overlay {
                        if loading {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: failed ? "exclamationmark.triangle.fill" : "play.fill")
                                .font(.title3)
                                .foregroundStyle(.white)
                        }
                    }
                VStack {
                    Spacer()
                    HStack {
                        Label(failed ? "Couldn't load \u{2014} tap to retry" : "Video clip", systemImage: "film")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.5), in: Capsule())
                        Spacer()
                    }
                    .padding(8)
                }
            }
            .frame(width: 230, height: 130)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .task { await loadPoster() }
        .fullScreenCover(isPresented: $show, onDismiss: { source = nil }) {
            if let source { ClipPlayerView(source: source, name: message.id) }
        }
    }

    private func open() {
        if source != nil { show = true; return }
        loading = true
        failed = false
        Task {
            defer { loading = false }
            do {
                source = try await clipSource(for: message, groupID: groupID)
                show = true
            } catch {
                LogStore.shared.add("Video clip couldn't open: \(error.localizedDescription)", level: 2)
                failed = true
            }
        }
    }

    /// Shows a still from the clip: PSN's preview image, or the clip's first frame.
    private func loadPoster() async {
        if let cached = PosterCache.shared.object(forKey: message.id as NSString) { poster = cached; return }
        let client = SocialStore.shared.client
        var image: UIImage?
        var posterURL = message.posterURL
        var clipURL = message.mediaURL
        if let ugc = message.ugcID, let links = try? await client.mediaLinks(ugc) {
            posterURL = posterURL ?? links.poster ?? links.image
            clipURL = clipURL ?? links.video
        }
        if let posterURL, let data = try? await client.fetch(posterURL).0 {
            image = UIImage(data: data)
        }
        if image == nil, let clipURL {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: clipURL))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 460, height: 260)
            if let frame = try? await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image {
                image = UIImage(cgImage: frame)
            }
        }
        if let image {
            PosterCache.shared.setObject(image, forKey: message.id as NSString)
            poster = image
        }
    }
}

private enum PosterCache {
    static let shared = NSCache<NSString, UIImage>()
}

/// Plays a clip, streaming it when possible and falling back to a downloaded copy.
@MainActor
private final class ClipPlayerModel: ObservableObject {
    let player = AVPlayer()
    @Published var error: String?
    @Published var preparing = true
    @Published var saveState: SaveState = .idle
    private(set) var current: URL?
    private var triedDownload = false
    private var statusObserver: NSKeyValueObservation?
    private let name: String

    enum SaveState { case idle, saving, saved, failed }

    init(source: URL, name: String) {
        self.name = name
        play(source)
    }

    private func play(_ url: URL) {
        current = url
        preparing = true
        let item = AVPlayerItem(url: url)
        statusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            let message = item.error?.localizedDescription
            Task { @MainActor in self?.statusChanged(status, message: message) }
        }
        player.replaceCurrentItem(with: item)
        player.play()
    }

    private func statusChanged(_ status: AVPlayerItem.Status, message: String?) {
        switch status {
        case .readyToPlay:
            preparing = false
        case .failed:
            LogStore.shared.add("Clip playback failed: \(message ?? "unknown error")", level: 2)
            guard let current, !current.isFileURL, !triedDownload else {
                preparing = false
                error = "This clip couldn't be played."
                return
            }
            triedDownload = true
            Task {
                do {
                    play(try await downloadClip(current, name: name))
                } catch {
                    preparing = false
                    self.error = "This clip couldn't be played."
                }
            }
        default:
            break
        }
    }

    func save() {
        guard let current, saveState != .saving else { return }
        saveState = .saving
        Task {
            do {
                let file = try await downloadClip(current, name: name)
                try await PHPhotoLibrary.shared().performChanges {
                    _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: file)
                }
                saveState = .saved
                Theme.haptic()
            } catch {
                LogStore.shared.add("Saving clip failed: \(error.localizedDescription)", level: 2)
                saveState = .failed
            }
        }
    }

    func stop() {
        player.pause()
        statusObserver = nil
    }
}

private struct ClipPlayerView: View {
    @StateObject private var model: ClipPlayerModel
    @Environment(\.dismiss) private var dismiss

    init(source: URL, name: String) {
        _model = StateObject(wrappedValue: ClipPlayerModel(source: source, name: name))
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            VideoPlayer(player: model.player).ignoresSafeArea()
            if model.preparing && model.error == nil {
                ProgressView().tint(.white).controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let error = model.error {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle)
                    Text(error).font(.headline)
                    Text("Details are in Settings \u{203A} Logs.").font(.footnote).foregroundStyle(.secondary)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Button { model.stop(); dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(GlassButtonStyle())
                Spacer()
                Button { model.save() } label: {
                    switch model.saveState {
                    case .idle: Label("Save", systemImage: "square.and.arrow.down")
                    case .saving: Label("Saving\u{2026}", systemImage: "arrow.down.circle")
                    case .saved: Label("Saved", systemImage: "checkmark")
                    case .failed: Label("Couldn't save", systemImage: "exclamationmark.triangle")
                    }
                }
                .buttonStyle(GlassButtonStyle())
                .disabled(model.saveState == .saving || model.saveState == .saved || model.error != nil)
            }
            .padding()
        }
        .preferredColorScheme(.dark)
        .onDisappear { model.stop() }
    }
}
