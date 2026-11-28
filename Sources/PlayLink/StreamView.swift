import AVFoundation
import SwiftUI

/// Full-screen player for a Remote Play session.
struct StreamView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session: StreamSession
    let wake: Bool
    @State private var showControls = true
    @State private var loginPIN = ""

    init(console: Console, wake: Bool) {
        _session = StateObject(wrappedValue: StreamSession(console: console))
        self.wake = wake
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoLayerView(layer: session.displayLayer)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { withAnimation { showControls.toggle() } }

            if session.status != .streaming {
                statusOverlay
            }

            if !session.stats.isEmpty {
                VStack {
                    HStack {
                        Spacer()
                        Text(session.stats)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.5), in: Capsule())
                    }
                    Spacer()
                }
                .padding(.top, showControls ? 56 : 8)
                .padding(.trailing, 12)
                .allowsHitTesting(false)
            }

            if showControls {
                VStack {
                    HStack {
                        Button {
                            session.stop()
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.headline)
                                .padding(12)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        Spacer()
                        Text(session.controllerName ?? "No controller")
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    Spacer()
                }
                .padding()
                .transition(.opacity)
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            Orientation.set(.landscape)
            session.start(wake: wake)
            Task {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                withAnimation { showControls = false }
            }
        }
        .onDisappear {
            session.stop()
            Orientation.set(.portrait)
        }
        .alert("Console passcode", isPresented: $session.needsLoginPIN) {
            TextField("Passcode", text: $loginPIN)
                .keyboardType(.numberPad)
            Button("Send") { session.submitLoginPIN(loginPIN) }
            Button("Cancel", role: .cancel) {
                session.stop()
                dismiss()
            }
        } message: {
            Text("Your PS5 user has a login passcode. Enter it to continue.")
        }
    }

    @ViewBuilder
    private var statusOverlay: some View {
        VStack(spacing: 12) {
            switch session.status {
            case .connecting:
                ProgressView().tint(.white)
                Text("Connecting to \(session.console.name)…")
            case .waking:
                ProgressView().tint(.white)
                Text("Waking \(session.console.name)…")
            case .ended(let reason):
                Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle)
                Text(reason).multilineTextAlignment(.center)
                Button("Close") { dismiss() }
                    .buttonStyle(.borderedProminent)
            case .streaming:
                EmptyView()
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
        .padding()
    }
}

/// Hosts the AVSampleBufferDisplayLayer.
struct VideoLayerView: UIViewRepresentable {
    let layer: AVSampleBufferDisplayLayer

    func makeUIView(context: Context) -> LayerHostView {
        let view = LayerHostView()
        view.backgroundColor = .black
        view.hostedLayer = layer
        return view
    }

    func updateUIView(_ uiView: LayerHostView, context: Context) {}

    final class LayerHostView: UIView {
        var hostedLayer: CALayer? {
            didSet {
                oldValue?.removeFromSuperlayer()
                if let hostedLayer { layer.addSublayer(hostedLayer) }
                setNeedsLayout()
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            hostedLayer?.frame = bounds
            CATransaction.commit()
        }
    }
}

enum Orientation {
    enum Mode { case portrait, landscape }

    @MainActor
    static func set(_ mode: Mode) {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        let mask: UIInterfaceOrientationMask = mode == .landscape ? .landscape : .portrait
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
            LogStore.shared.add("Orientation: \(error.localizedDescription)", level: 2)
        }
        scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
}
