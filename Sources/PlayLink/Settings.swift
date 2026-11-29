import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = Store.shared
    @State private var showSignIn = false
    @State private var confirmSignOut = false

    var body: some View {
        NavigationStack {
            Form {
                videoSection
                enhancementsSection
                sessionSection
                controlsSection
                accountSection
                helpSection
            }
            .themedList()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $showSignIn) { PSNSocialSignInView() }
        }
    }

    // MARK: Video

    private var videoSection: some View {
        Section {
            ForEach(StreamSettings.Preset.allCases) { preset in
                Button {
                    if preset == .custom {
                        store.settings.preset = .custom
                    } else {
                        store.settings.apply(preset)
                    }
                    Theme.haptic()
                } label: {
                    HStack(spacing: 12) {
                        IconBadge(systemName: preset.icon, color: store.settings.preset == preset ? Theme.violet : .gray)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.label).foregroundStyle(.white)
                            Text(preset.detail).font(.caption).foregroundStyle(Theme.secondaryText)
                        }
                        Spacer()
                        if store.settings.preset == preset {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                        }
                    }
                }
            }

            if store.settings.preset == .custom {
                Picker("Resolution", selection: $store.settings.resolution) {
                    ForEach(StreamSettings.Resolution.allCases) { Text($0.label).tag($0) }
                }
                Picker("Frame rate", selection: $store.settings.fps) {
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                }
                Picker("Codec", selection: $store.settings.codec) {
                    ForEach(StreamSettings.Codec.allCases) { Text($0.label).tag($0) }
                }
                VStack(alignment: .leading) {
                    HStack {
                        Text("Bitrate")
                        Spacer()
                        Text(store.settings.bitrate == 0 ? "Auto" : "\(store.settings.bitrate / 1000) Mbps")
                            .foregroundStyle(Theme.secondaryText)
                            .monospacedDigit()
                    }
                    Slider(value: Binding(
                        get: { Double(store.settings.bitrate) },
                        set: { store.settings.bitrate = Int($0 / 1000) * 1000 }),
                           in: 0...50000, step: 1000)
                }
            }
        } header: {
            Text("Video quality")
        } footer: {
            Text("HEVC and HDR need a PS5 (PS4 always uses H.264). HDR turns off frame generation and upscaling. If the picture stutters, pick a lower preset.")
        }
    }

    // MARK: Enhancements

    private var enhancementsSection: some View {
        Section {
            Toggle(isOn: $store.settings.frameGeneration) {
                SettingLabel(title: "Frame generation", icon: "film.stack", color: Theme.violet)
            }
            .disabled(!Capabilities.frameInterpolation)
            Toggle(isOn: $store.settings.upscaling) {
                SettingLabel(title: "Upscaling (2x)", icon: "arrow.up.left.and.arrow.down.right", color: Theme.accent)
            }
            .disabled(!Capabilities.superResolution && !Capabilities.frameInterpolation)
            Toggle(isOn: $store.settings.showStats) {
                SettingLabel(title: "Performance overlay", icon: "speedometer", color: .green)
            }
            Toggle(isOn: $store.settings.fillScreen) {
                SettingLabel(title: "Fill screen (crop)", icon: "rectangle.expand.vertical", color: .orange)
            }
        } header: {
            Text("Enhancements & display")
        } footer: {
            Text("Frame generation doubles the frame rate (60 → 120 fps on ProMotion) using Apple's on-device frame interpolation, adding about half a frame of delay. Upscaling doubles the resolution. With both on, 720p works best. You can also switch these during play.")
        }
    }

    // MARK: Session

    private var sessionSection: some View {
        Section {
            Toggle(isOn: $store.settings.wakeOnConnect) {
                SettingLabel(title: "Wake on connect", icon: "power", color: Theme.standby)
            }
            Picker(selection: $store.settings.exitAction) {
                ForEach(StreamSettings.ExitAction.allCases) { Text($0.label).tag($0) }
            } label: {
                SettingLabel(title: "When you disconnect", icon: "rectangle.portrait.and.arrow.right", color: .red)
            }
            Toggle(isOn: $store.settings.unstableNetworkMode) {
                SettingLabel(title: "Unstable Wi-Fi mode", icon: "wifi.exclamationmark", color: .yellow)
            }
            Toggle(isOn: $store.settings.audioEnabled) {
                SettingLabel(title: "Game audio", icon: "speaker.wave.2.fill", color: .blue)
            }
        } header: {
            Text("Session")
        } footer: {
            Text("Unstable Wi-Fi mode tolerates more packet loss before lowering quality.")
        }
    }

    // MARK: Controls

    private var controlsSection: some View {
        Section {
            NavigationLink {
                ControlsSettingsView()
            } label: {
                SettingLabel(title: "Controllers & touch controls", icon: "gamecontroller.fill", color: .pink)
            }
        } header: {
            Text("Controls")
        }
    }

    // MARK: Account

    private var accountSection: some View {
        Section {
            if let id = store.accountIDBase64 {
                LabeledContent {
                    Text(id).font(.caption.monospaced()).foregroundStyle(Theme.secondaryText)
                } label: {
                    SettingLabel(title: "Signed in", icon: "person.crop.circle.fill.badge.checkmark", color: Theme.ready)
                }
                Button("Sign out", role: .destructive) { confirmSignOut = true }
            } else {
                Button {
                    showSignIn = true
                } label: {
                    SettingLabel(title: "Sign in to PSN", icon: "person.crop.circle.badge.plus", color: .blue)
                }
            }
        } header: {
            Text("PSN account")
        } footer: {
            Text("PlayLink keeps only your account ID, which the console needs for pairing. It never stores your password.")
        }
        .confirmationDialog("Sign out of PSN?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await SocialStore.shared.signOut() } }
        } message: {
            Text("You'll need to sign in again to pair or play.")
        }
    }

    // MARK: Help

    private var helpSection: some View {
        Section {
            NavigationLink {
                HelpView()
            } label: {
                SettingLabel(title: "Setup & troubleshooting", icon: "questionmark.circle.fill", color: .teal)
            }
            NavigationLink {
                SystemCheckView()
            } label: {
                SettingLabel(title: "Diagnostics", icon: "stethoscope", color: .indigo)
            }
            NavigationLink {
                LogsView()
            } label: {
                SettingLabel(title: "Logs", icon: "doc.text.magnifyingglass", color: .gray)
            }
            NavigationLink {
                AboutView()
            } label: {
                SettingLabel(title: "About PlayLink", icon: "info.circle.fill", color: Theme.accent)
            }
        } header: {
            Text("Help")
        }
    }
}

// MARK: - Controls

struct ControlsSettingsView: View {
    @ObservedObject private var store = Store.shared
    @State private var showEditor = false

    var body: some View {
        Form {
            Section {
                Button {
                    showEditor = true
                } label: {
                    SettingLabel(title: "Edit layout", icon: "square.and.pencil", color: Theme.violet)
                }
                Picker(selection: Binding(
                    get: { store.controls.activeLayout.id },
                    set: { store.controls.activeLayoutID = $0 })) {
                    ForEach(store.controls.layouts) { Text($0.name).tag($0.id) }
                } label: {
                    SettingLabel(title: "Layout", icon: "square.3.layers.3d", color: .indigo)
                }
                Picker(selection: $store.controls.touchMode) {
                    ForEach(ControlSettings.TouchMode.allCases) { Text($0.label).tag($0) }
                } label: {
                    SettingLabel(title: "Show on-screen controls", icon: "hand.tap.fill", color: .pink)
                }
                VStack(alignment: .leading) {
                    Text("Opacity: \(Int(store.controls.touchOpacity * 100))%")
                    Slider(value: $store.controls.touchOpacity, in: 0.2...1)
                }
                VStack(alignment: .leading) {
                    Text("Size: \(Int(store.controls.touchScale * 100))%")
                    Slider(value: $store.controls.touchScale, in: 0.7...1.3)
                }
                Toggle("Vibrate on button press", isOn: $store.controls.touchHaptics)
                Picker(selection: Binding(
                    get: { store.controls.activeLayout.stickMode },
                    set: { mode in
                        var layout = store.controls.activeLayout
                        layout.stickMode = mode
                        store.controls.activeLayout = layout
                    })) {
                    ForEach(StickMode.allCases) { Text($0.label).tag($0) }
                } label: {
                    SettingLabel(title: "Sticks", icon: "l.joystick.fill", color: .teal)
                }
                if store.controls.activeLayout.stickMode == .floating {
                    VStack(alignment: .leading) {
                        Text("Recenter zone: \(Int(store.controls.stickRecenter * 100))%")
                        Slider(value: $store.controls.stickRecenter, in: 0...0.4, step: 0.01)
                    }
                }
            } header: {
                Text("On-screen controller")
            } footer: {
                if store.controls.activeLayout.stickMode == .floating {
                    Text("Floating sticks appear wherever your thumb lands in the lower left or right of the screen (resize the areas in Edit layout). While your thumb stays inside the recenter zone, the stick gives no input and slowly recenters under it. Double-tap a stick area to click L3/R3. Swipe the touchpad to move a finger; tap it to click.")
                } else {
                    Text("Tap a stick to click it (L3/R3). Swipe the touchpad to move a finger; tap it to click.")
                }
            }

            Section {
                Toggle(isOn: $store.controls.rumble) {
                    SettingLabel(title: "Vibration", icon: "waveform.path", color: .purple)
                }
                if store.controls.rumble {
                    VStack(alignment: .leading) {
                        Text("Strength: \(Int(store.controls.rumbleStrength * 100))%")
                        Slider(value: $store.controls.rumbleStrength, in: 0.2...2)
                    }
                }
                Toggle(isOn: $store.controls.adaptiveTriggers) {
                    SettingLabel(title: "Adaptive triggers", icon: "l2.button.roundedtop.horizontal", color: Theme.violet)
                }
                Toggle(isOn: $store.controls.lightBar) {
                    SettingLabel(title: "Light bar color", icon: "lightbulb.fill", color: .blue)
                }
                Toggle(isOn: $store.controls.motion) {
                    SettingLabel(title: "Motion controls (gyro)", icon: "gyroscope", color: .orange)
                }
            } header: {
                Text("DualSense & DualShock")
            } footer: {
                Text("Vibration uses the controller's motors, or your iPhone's haptics when you play with touch controls. PS5 haptics are played as rumble. Motion controls are experimental.")
            }

            Section {
                Toggle("Swap ✕ and ○ (Xbox / Nintendo layout)", isOn: $store.controls.swapConfirm)
                Toggle("Invert right stick Y", isOn: $store.controls.invertRightY)
                VStack(alignment: .leading) {
                    Text("Stick dead zone: \(Int(store.controls.deadzone * 100))%")
                    Slider(value: $store.controls.deadzone, in: 0...0.3)
                }
                Toggle("Button shortcuts", isOn: $store.controls.chords)
            } header: {
                Text("Buttons & sticks")
            } footer: {
                Text("Shortcuts: press L3 + R3 together to open the stream menu. On controllers without a home button, Options + Share acts as the PS button.")
            }
        }
        .themedList()
        .navigationTitle("Controls")
        .fullScreenCover(isPresented: $showEditor) {
            LayoutEditorView(restorePortrait: true)
        }
    }
}

// MARK: - Help

struct HelpView: View {
    var body: some View {
        List {
            tip("Turn on Remote Play", "On the PS5: Settings → System → Remote Play → Enable Remote Play. On PS4: Settings → Remote Play Connection Settings.", "checkmark.seal.fill")
            tip("Allow waking from rest mode", "PS5: Settings → System → Power Saving → Features Available in Rest Mode → Stay Connected to the Internet and Enable Turning On PS5 from Network.", "power")
            tip("Pair once at home", "Pairing needs your iPhone and console on the same network and the 8-digit PIN from Settings → System → Remote Play → Pair Device.", "link")
            tip("Play away from home", "Add a Remote address to the console: a VPN to your home (Tailscale subnet router, WireGuard) or forwarded ports UDP 9295–9297, 9302 and TCP 9295.", "globe")
            tip("Smoothest picture", "Use 5 GHz Wi-Fi or a wired console, try the Balanced preset, then turn on frame generation for 120 fps.", "sparkles")
            tip("No sound?", "Check Game audio in Settings and your iPhone's silent switch. Copy the Logs and look for lines starting with \"Audio\".", "speaker.slash.fill")
            tip("Local Network permission", "If the console is never found, allow PlayLink in iPhone Settings → Privacy & Security → Local Network.", "network")
        }
        .themedList()
        .navigationTitle("Setup & troubleshooting")
    }

    private func tip(_ title: String, _ text: String, _ icon: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconBadge(systemName: icon)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(Color.white.opacity(0.04))
    }
}

// MARK: - About

struct AboutView: View {
    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 34, weight: .black))
                        .foregroundStyle(Theme.navy)
                        .frame(width: 76, height: 76)
                        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    Text("PlayLink").font(.title2.weight(.bold))
                    Text("Version \(version)").font(.subheadline).foregroundStyle(Theme.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            Section("Open source") {
                Link(destination: URL(string: "https://github.com/BattleCoOps/PlayLink")!) {
                    SettingLabel(title: "PlayLink source code", icon: "chevron.left.forwardslash.chevron.right")
                }
                Link(destination: URL(string: "https://github.com/streetpea/chiaki-ng")!) {
                    SettingLabel(title: "chiaki-ng (Remote Play engine)", icon: "cpu", color: .indigo)
                }
            }

            Section {
                Text("PlayLink is free software under the GNU Affero General Public License v3.0. It includes chiaki-ng (AGPL-3.0), nanopb (zlib), Jerasure and GF-Complete (BSD) and Mbed TLS (Apache-2.0). The full source code is available at the link above.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                Text("PlayLink is an unofficial app and is not affiliated with or endorsed by Sony Interactive Entertainment. PlayStation, PS4, PS5, DualShock and DualSense are trademarks of Sony Interactive Entertainment.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            } header: {
                Text("Licenses")
            }
        }
        .themedList()
        .navigationTitle("About")
    }
}
