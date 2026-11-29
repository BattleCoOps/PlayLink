import AVFoundation
import AVKit
import SwiftUI

/// Keeps downloaded chat attachments in memory.
final class AttachmentCache: @unchecked Sendable {
    static let shared = AttachmentCache()
    private let cache = NSCache<NSString, NSData>()

    init() { cache.totalCostLimit = 80 * 1024 * 1024 }

    func data(for key: String) -> Data? { cache.object(forKey: key as NSString) as Data? }
    func store(_ data: Data, for key: String) { cache.setObject(data as NSData, forKey: key as NSString, cost: data.count) }
}

/// Downloads a message's attachment, from its direct link or from PSN.
@MainActor
func loadAttachment(_ message: PSNMessage, groupID: String) async throws -> Data {
    let key = message.resourceID ?? message.mediaURL?.absoluteString ?? message.id
    if let cached = AttachmentCache.shared.data(for: key) { return cached }
    let data: Data
    if let url = message.mediaURL {
        data = try await URLSession.shared.data(from: url).0
    } else if let resource = message.resourceID {
        data = try await SocialStore.shared.client.resource(groupID: groupID, resourceID: resource)
    } else {
        throw PSNError.server("No attachment")
    }
    AttachmentCache.shared.store(data, for: key)
    return data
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
    @State private var fileURL: URL?
    @State private var loading = false
    @State private var failed = false
    @State private var show = false

    var body: some View {
        Button {
            open()
        } label: {
            HStack(spacing: 10) {
                if loading { ProgressView() } else { Image(systemName: failed ? "exclamationmark.triangle" : "play.rectangle.fill") }
                Text(failed ? "Video couldn't load" : "Video clip")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .fullScreenCover(isPresented: $show) {
            if let fileURL {
                ZStack(alignment: .topLeading) {
                    VideoPlayer(player: AVPlayer(url: fileURL)).ignoresSafeArea()
                    CloseButton()
                }
            }
        }
    }

    private func open() {
        if fileURL != nil { show = true; return }
        loading = true
        Task {
            defer { loading = false }
            do {
                let data = try await loadAttachment(message, groupID: groupID)
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(abs(message.id.hashValue)).mp4")
                try data.write(to: url)
                fileURL = url
                show = true
            } catch {
                failed = true
            }
        }
    }
}

private struct CloseButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button { dismiss() } label: { Image(systemName: "xmark") }
            .buttonStyle(GlassButtonStyle())
            .padding()
    }
}
