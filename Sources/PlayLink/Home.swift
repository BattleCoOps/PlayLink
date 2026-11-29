import ChiakiLib
import SwiftUI

// MARK: - Home

struct HomeView: View {
    @ObservedObject private var store = Store.shared
    @ObservedObject private var monitor = ConsoleMonitor.shared
    @State private var showPair = false
    @State private var showSettings = false
    @State private var playing: Console?
    @State private var editing: Console?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header

                    if store.consoles.isEmpty {
                        emptyState
                    } else {
                        ForEach(store.consoles) { console in
                            ConsoleCard(console: console,
                                        state: monitor.state(for: console),
                                        onPlay: { playing = console },
                                        onWake: { monitor.wake(console) },
                                        onEdit: { editing = console })
                        }
                    }

                    Button {
                        showPair = true
                    } label: {
                        Label("Add a console", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(GlassButtonStyle())

                    QuickSettings()
                }
                .padding(20)
            }
            .refreshable { await monitor.refresh() }
            .background(AppBackground())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showPair) { PairView() }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(item: $editing) { console in ConsoleEditView(console: console) }
            .fullScreenCover(item: $playing) { console in
                StreamView(console: console)
            }
            .onAppear { monitor.start() }
            .onChange(of: playing) { _, value in
                if value == nil { monitor.start() } else { monitor.stop() }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("PlayLink")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(greeting)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
        }
        .padding(.top, 8)
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Good morning. Ready to play?"
        case 12..<18: return "Good afternoon. Ready to play?"
        default: return "Good evening. Ready to play?"
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 44))
                .foregroundStyle(Theme.accentGradient)
            Text("No consoles yet")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
            Text("Pair your PS5 or PS4 once while you're on the same Wi-Fi. After that you can play from anywhere you can reach it.")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryText)
            Button("Pair a console") { showPair = true }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .card(padding: 24)
    }
}

// MARK: - Console card

private struct ConsoleCard: View {
    let console: Console
    let state: ConsoleMonitor.State
    let onPlay: () -> Void
    let onWake: () -> Void
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(console.modelName.uppercased())
                        .font(.caption.weight(.bold))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.7))
                    Text(console.name)
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    StatusPill(text: state.label, color: statusColor)
                }
                Spacer()
                Menu {
                    Button { onPlay() } label: { Label("Play", systemImage: "play.fill") }
                    Button { onWake() } label: { Label("Wake from rest mode", systemImage: "power") }
                    Button { onEdit() } label: { Label("Edit console", systemImage: "pencil") }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(Color.white.opacity(0.12), in: Circle())
                }
            }

            if let game = state.game, !game.isEmpty {
                Label(game, systemImage: "gamecontroller")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
            }

            HStack(spacing: 10) {
                Button(action: onPlay) {
                    Label(isStandby ? "Wake & play" : "Play", systemImage: "play.fill")
                }
                .buttonStyle(PrimaryButtonStyle())

                if isStandby {
                    Button(action: onWake) {
                        Image(systemName: "power")
                    }
                    .buttonStyle(GlassButtonStyle())
                }
            }

            HStack(spacing: 14) {
                Label(console.host, systemImage: "house.fill")
                if !console.remoteHost.isEmpty {
                    Label(console.remoteHost, systemImage: "globe")
                }
                Spacer()
                if let last = console.lastPlayed {
                    Text(last, format: .relative(presentation: .named))
                }
            }
            .font(.caption)
            .foregroundStyle(.white.opacity(0.6))
            .lineLimit(1)
        }
        .padding(20)
        .background {
            ZStack {
                Theme.heroGradient
                Image(systemName: "play.fill")
                    .font(.system(size: 160, weight: .black))
                    .foregroundStyle(.white.opacity(0.05))
                    .rotationEffect(.degrees(-12))
                    .offset(x: 110, y: 20)
            }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
        .shadow(color: Theme.violet.opacity(0.35), radius: 24, y: 12)
        .contextMenu {
            Button { onPlay() } label: { Label("Play", systemImage: "play.fill") }
            Button { onWake() } label: { Label("Wake from rest mode", systemImage: "power") }
            Button { onEdit() } label: { Label("Edit console", systemImage: "pencil") }
        }
    }

    private var isStandby: Bool {
        if case .standby = state { return true }
        return false
    }

    private var statusColor: Color {
        switch state {
        case .ready: return Theme.ready
        case .standby: return Theme.standby
        case .checking: return .white.opacity(0.7)
        case .offline: return .white.opacity(0.5)
        }
    }
}

// MARK: - Quick settings

private struct QuickSettings: View {
    @ObservedObject private var store = Store.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("QUICK SETTINGS")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.secondaryText)

            Menu {
                ForEach(StreamSettings.Preset.allCases.filter { $0 != .custom }) { preset in
                    Button {
                        store.settings.apply(preset)
                    } label: {
                        Label("\(preset.label) — \(preset.detail)", systemImage: preset.icon)
                    }
                }
            } label: {
                HStack {
                    IconBadge(systemName: store.settings.preset.icon, color: Theme.violet)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Quality: \(store.settings.preset.label)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Text(store.settings.summary)
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .foregroundStyle(Theme.secondaryText)
                }
                .card(padding: 14)
            }

            HStack(spacing: 10) {
                chip("Frame gen", icon: "film.stack", isOn: $store.settings.frameGeneration,
                     enabled: Capabilities.frameInterpolation)
                chip("Upscale", icon: "arrow.up.left.and.arrow.down.right", isOn: $store.settings.upscaling,
                     enabled: Capabilities.superResolution || Capabilities.frameInterpolation)
                chip("Stats", icon: "speedometer", isOn: $store.settings.showStats, enabled: true)
            }
        }
    }

    private func chip(_ title: String, icon: String, isOn: Binding<Bool>, enabled: Bool) -> some View {
        Button {
            isOn.wrappedValue.toggle()
            Theme.haptic()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                Text(title).font(.caption.weight(.semibold))
            }
            .foregroundStyle(isOn.wrappedValue ? Theme.navy : .white)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background {
                if isOn.wrappedValue {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.accentGradient)
                } else {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.cardBorder, lineWidth: 1))
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}

// MARK: - Edit console

struct ConsoleEditView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = Store.shared
    @State private var console: Console
    @State private var confirmForget = false
    @State private var showPair = false

    init(console: Console) {
        _console = State(initialValue: console)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Name", text: $console.name)
                }
                Section {
                    TextField("Home IP, e.g. 192.168.1.50", text: $console.host)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Home address")
                } footer: {
                    Text("Find it on the console: Settings → Network → Connection Status. Setting a fixed IP on your router stops it from changing.")
                }
                Section {
                    TextField("Optional, e.g. 100.64.0.5 or myhome.ddns.net", text: $console.remoteHost)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Remote address")
                } footer: {
                    Text("Used when the console isn't on your current Wi-Fi. Works with a VPN to your home (e.g. a Tailscale subnet router or WireGuard) or forwarded ports (UDP 9295–9297 and 9302, TCP 9295).")
                }
                Section {
                    LabeledContent("Model", value: console.modelName)
                    if !console.mac.isEmpty {
                        LabeledContent("MAC", value: console.mac.map { String(format: "%02X", $0) }.joined(separator: ":"))
                    }
                }
                Section {
                    Button("Pair again") { showPair = true }
                    Button("Forget console", role: .destructive) { confirmForget = true }
                }
            }
            .themedList()
            .navigationTitle("Edit console")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        console.host = console.host.trimmingCharacters(in: .whitespaces)
                        console.remoteHost = console.remoteHost.trimmingCharacters(in: .whitespaces)
                        store.update(console)
                        dismiss()
                    }
                    .disabled(console.name.isEmpty || console.host.isEmpty)
                }
            }
            .confirmationDialog("Forget \(console.name)?", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Forget", role: .destructive) {
                    store.consoles.removeAll { $0.id == console.id }
                    dismiss()
                }
            } message: {
                Text("You'll need to pair again with a PIN to play on it.")
            }
            .sheet(isPresented: $showPair) { PairView() }
        }
    }
}

// MARK: - Logs

struct LogsView: View {
    @State private var lines: [String] = []

    var body: some View {
        List(lines.indices.reversed(), id: \.self) { index in
            Text(lines[index])
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .listRowBackground(Color.white.opacity(0.04))
        }
        .themedList()
        .navigationTitle("Logs")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: lines.joined(separator: "\n")) {
                    Image(systemName: "square.and.arrow.up")
                }
                Button {
                    UIPasteboard.general.string = lines.joined(separator: "\n")
                    Theme.haptic()
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                Button {
                    lines = LogStore.shared.snapshot()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                Button(role: .destructive) {
                    LogStore.shared.clear()
                    lines = []
                } label: {
                    Image(systemName: "trash")
                }
            }
        }
        .onAppear { lines = LogStore.shared.snapshot() }
    }
}
