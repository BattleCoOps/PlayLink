import AVFoundation
import ChiakiLib
import SwiftUI

/// Full-screen Remote Play player with the in-stream HUD.
struct StreamView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session: StreamSession
    @ObservedObject private var store = Store.shared
    @State private var showHUD = true
    @State private var loginPIN = ""
    @State private var confirmExit = false
    @State private var hudTask: Task<Void, Never>?
    @State private var showLayoutEditor = false

    init(console: Console) {
        _session = StateObject(wrappedValue: StreamSession(console: console))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoLayerView(layer: session.displayLayer)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { toggleHUD() }

            if session.status == .streaming && session.showTouchControls {
                VirtualControllerOverlay(pad: session.virtualPad,
                                         layout: store.controls.activeLayout,
                                         opacity: store.controls.touchOpacity,
                                         scale: store.controls.touchScale,
                                         recenter: store.controls.stickRecenter)
                    .ignoresSafeArea()
            }

            if session.status != .streaming {
                ConnectionCard(session: session) { close(rest: false) }
            }

            if store.settings.showStats && session.status == .streaming {
                StatsOverlay(stats: session.stats)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, session.showTouchControls ? 150 : 14)
                    .padding(.top, 10)
                    .allowsHitTesting(false)
            }

            if session.status == .streaming && showHUD {
                HUDBar(session: session, onMenu: {
                    hudTask?.cancel()
                    session.showMenu = true
                }, onScreenshot: {
                    session.takeScreenshot()
                    scheduleHUDHide()
                }, onClose: requestExit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 8)
                    .transition(.opacity)
            } else if session.status == .streaming {
                // A faint handle stays at the top so the bar is easy to bring back.
                HUDHandle { revealHUD() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
            }

            if let toast = session.toast {
                Text(toast)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 70)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: toast) {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        withAnimation { session.toast = nil }
                    }
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        // Swipes from the screen edges need a second swipe, so iOS doesn't hold back touches
        // on controls near the edges while it checks for a Home or Control Center swipe.
        .defersSystemGestures(on: .all)
        .onAppear {
            Orientation.set(.landscape)
            session.start()
            scheduleHUDHide()
        }
        .onDisappear {
            session.stop()
            Orientation.set(.portrait)
        }
        .onChange(of: session.status) { _, status in
            if case .streaming = status { scheduleHUDHide() }
        }
        .onChange(of: session.showMenu) { _, open in
            if open { hudTask?.cancel() } else { scheduleHUDHide() }
        }
        .sheet(isPresented: $session.showMenu) {
            StreamMenu(session: session, onDisconnect: { rest in
                session.showMenu = false
                close(rest: rest)
            }, onEditLayout: {
                session.showMenu = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showLayoutEditor = true }
            })
            .presentationDetents([.medium, .large])
            .presentationBackground(.ultraThinMaterial)
            .preferredColorScheme(.dark)
        }
        .fullScreenCover(isPresented: $showLayoutEditor) {
            LayoutEditorView(restorePortrait: false)
        }
        .confirmationDialog("Leave \(session.console.name)?", isPresented: $confirmExit, titleVisibility: .visible) {
            Button("Disconnect") { close(rest: false) }
            Button("Disconnect and put in rest mode") { close(rest: true) }
            Button("Keep playing", role: .cancel) {}
        }
        .alert(session.loginPINWasWrong ? "Wrong passcode" : "Console passcode", isPresented: $session.needsLoginPIN) {
            SecureField("Passcode", text: $loginPIN)
                .keyboardType(.numberPad)
            Button("Send") { session.submitLoginPIN(loginPIN); loginPIN = "" }
            Button("Cancel", role: .cancel) { close(rest: false) }
        } message: {
            Text("Your PlayStation user has a login passcode. Enter it to continue.")
        }
    }

    private func toggleHUD() {
        if showHUD {
            hudTask?.cancel()
            withAnimation(.easeInOut(duration: 0.25)) { showHUD = false }
        } else {
            revealHUD()
        }
    }

    private func revealHUD() {
        withAnimation(.easeInOut(duration: 0.25)) { showHUD = true }
        scheduleHUDHide()
    }

    /// Fades the bar out after a few seconds without use (not while the menu is open).
    private func scheduleHUDHide() {
        hudTask?.cancel()
        hudTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, case .streaming = session.status, !session.showMenu else { return }
            withAnimation(.easeInOut(duration: 0.5)) { showHUD = false }
        }
    }

    private func requestExit() {
        guard case .streaming = session.status else { close(rest: false); return }
        switch store.settings.exitAction {
        case .ask: confirmExit = true
        case .keepOn: close(rest: false)
        case .rest: close(rest: true)
        }
    }

    private func close(rest: Bool) {
        session.disconnect(rest: rest)
        DispatchQueue.main.asyncAfter(deadline: .now() + (rest ? 0.7 : 0)) { dismiss() }
    }
}

// MARK: - HUD

/// Small pill at the top edge that brings the bar back.
private struct HUDHandle: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Capsule()
                .fill(Color.white.opacity(0.35))
                .frame(width: 44, height: 5)
                .frame(width: 96, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show stream controls")
    }
}

private struct HUDBar: View {
    @ObservedObject var session: StreamSession
    let onMenu: () -> Void
    let onScreenshot: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            hudButton("xmark", action: onClose)
            hudButton("camera.fill", action: onScreenshot)
            hudButton("slider.horizontal.3", action: onMenu)
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Theme.cardBorder, lineWidth: 1))
    }

    private func hudButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Color.white.opacity(0.08), in: Circle())
        }
    }
}

private struct StatsOverlay: View {
    let stats: StreamStats

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(stats.fpsOut != stats.fpsIn && stats.fpsOut > 0 ? "\(stats.fpsIn)→\(stats.fpsOut) fps" : "\(stats.fpsIn) fps")
                    .foregroundStyle(stats.fpsOut > stats.fpsIn ? Theme.accent : .white)
                Text(String(format: "%.1f Mbps", stats.mbps))
            }
            Text("\(stats.width)×\(stats.height) · \(stats.codec) · \(stats.route)")
                .foregroundStyle(.white.opacity(0.7))
            if !stats.mode.isEmpty {
                Text(stats.mode).foregroundStyle(Theme.accent)
            }
        }
        .font(.system(size: 11, weight: .semibold, design: .monospaced))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Shown while locating, waking, connecting, or after the session ends.
private struct ConnectionCard: View {
    @ObservedObject var session: StreamSession
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            switch session.status {
            case .locating:
                ProgressView().tint(Theme.accent).scaleEffect(1.3)
                Text("Looking for \(session.console.name)…").font(.headline)
            case .waking:
                Image(systemName: "power").font(.system(size: 34, weight: .semibold)).foregroundStyle(Theme.standby)
                    .symbolEffect(.pulse)
                Text("Waking \(session.console.name)…").font(.headline)
                Text("This can take up to 30 seconds.").font(.caption).foregroundStyle(Theme.secondaryText)
            case .connecting:
                ProgressView().tint(Theme.accent).scaleEffect(1.3)
                Text("Connecting…").font(.headline)
                Text(Store.shared.settings.summary).font(.caption).foregroundStyle(Theme.secondaryText)
            case .ended(let reason):
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 34)).foregroundStyle(Theme.standby)
                Text(reason).font(.headline).multilineTextAlignment(.center)
                Text("Logs in Settings have the details.").font(.caption).foregroundStyle(Theme.secondaryText)
            case .streaming:
                EmptyView()
            }
            Button(session.status == .streaming ? "Close" : (isEnded ? "Close" : "Cancel"), action: onClose)
                .buttonStyle(GlassButtonStyle())
        }
        .foregroundStyle(.white)
        .padding(28)
        .frame(maxWidth: 380)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Theme.cardBorder, lineWidth: 1))
    }

    private var isEnded: Bool {
        if case .ended = session.status { return true }
        return false
    }
}

// MARK: - In-stream menu

private struct StreamMenu: View {
    @ObservedObject var session: StreamSession
    @ObservedObject var store = Store.shared
    let onDisconnect: (Bool) -> Void
    let onEditLayout: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    section("Console buttons") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 10) {
                            tile("PS", icon: "circle.circle") { session.press(CHIAKI_CONTROLLER_BUTTON_PS) }
                            tile("Create", icon: "square.and.arrow.up") { session.press(CHIAKI_CONTROLLER_BUTTON_SHARE) }
                            tile("Options", icon: "line.3.horizontal") { session.press(CHIAKI_CONTROLLER_BUTTON_OPTIONS) }
                            tile("Touchpad", icon: "rectangle.and.hand.point.up.left") { session.press(CHIAKI_CONTROLLER_BUTTON_TOUCHPAD) }
                            tile("Screenshot", icon: "camera.fill") {
                                session.showMenu = false
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { session.takeScreenshot() }
                            }
                        }
                    }

                    section("Enhancements") {
                        VStack(spacing: 0) {
                            Toggle(isOn: $session.frameGeneration) {
                                SettingLabel(title: "Frame generation", icon: "film.stack", color: Theme.violet)
                            }
                            .onChange(of: session.frameGeneration) { _, _ in session.applyEnhancements() }
                            .disabled(!Capabilities.frameInterpolation)
                            Divider().padding(.vertical, 8)
                            Toggle(isOn: $session.upscaling) {
                                SettingLabel(title: "Upscaling", icon: "arrow.up.left.and.arrow.down.right", color: Theme.accent)
                            }
                            .onChange(of: session.upscaling) { _, _ in session.applyEnhancements() }
                            .disabled(!Capabilities.superResolution && !Capabilities.frameInterpolation)
                        }
                        .card(padding: 14)
                    }

                    section("Display") {
                        VStack(spacing: 0) {
                            Toggle(isOn: $session.fillScreen) {
                                SettingLabel(title: "Fill screen", icon: "rectangle.expand.vertical", color: .orange)
                            }
                            Divider().padding(.vertical, 8)
                            Toggle(isOn: $store.settings.showStats) {
                                SettingLabel(title: "Performance overlay", icon: "speedometer", color: .green)
                            }
                            Divider().padding(.vertical, 8)
                            Picker(selection: $store.controls.touchMode) {
                                ForEach(ControlSettings.TouchMode.allCases) { Text($0.label).tag($0) }
                            } label: {
                                SettingLabel(title: "On-screen controls", icon: "hand.tap.fill", color: .pink)
                            }
                            Divider().padding(.vertical, 8)
                            Button(action: onEditLayout) {
                                HStack {
                                    SettingLabel(title: "Edit controller layout", icon: "square.and.pencil", color: Theme.violet)
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(Theme.secondaryText)
                                }
                            }
                            .foregroundStyle(.white)
                        }
                        .card(padding: 14)
                    }

                    if let name = session.controllerName {
                        Label("\(name) connected", systemImage: "gamecontroller.fill")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }

                    VStack(spacing: 10) {
                        Button("Disconnect") { onDisconnect(false) }
                            .buttonStyle(PrimaryButtonStyle())
                        Button("Disconnect & rest mode") { onDisconnect(true) }
                            .buttonStyle(GlassButtonStyle())
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(20)
            }
            .navigationTitle(session.console.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Resume") { session.showMenu = false }
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.secondaryText)
            content()
        }
    }

    private func tile(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 20, weight: .semibold))
                Text(title).font(.caption.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 64)
            .card(padding: 8)
        }
    }
}

// MARK: - Video layer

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
