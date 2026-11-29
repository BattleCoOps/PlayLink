import GameController
import SwiftUI
import VideoToolbox

@main
struct PlayLinkApp: App {
    init() {
        _ = Engine.isReady
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

/// Shows onboarding the first time, then the home screen.
struct RootView: View {
    @ObservedObject private var store = Store.shared

    var body: some View {
        if store.onboardingDone {
            MainTabView()
        } else {
            OnboardingView()
        }
    }
}

/// Checks that the engine, frame gen / upscaling, controllers and the
/// local network all work on this iPhone.
struct SystemCheckView: View {
    @AppStorage("consoleIP") private var consoleIP = ""
    @AppStorage("isPS5") private var isPS5 = true
    @State private var result: String?
    @State private var searching = false
    @State private var controllers: [String] = []

    var body: some View {
            List {
                Section {
                    CheckRow(title: "Remote Play engine", ok: Engine.isReady)
                    if !Engine.isReady {
                        Text(Engine.initResult).font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Engine")
                } footer: {
                    Text("chiaki-ng, the open-source Remote Play engine (home network streaming).")
                }

                Section {
                    CheckRow(title: "Frame generation", ok: Capabilities.frameInterpolation)
                    CheckRow(title: "Upscaling (super resolution)", ok: Capabilities.superResolution)
                } header: {
                    Text("Frame gen & upscaling")
                } footer: {
                    Text("Apple's low-latency VideoToolbox effects (iOS 26 or later).")
                }

                Section("Controllers") {
                    if controllers.isEmpty {
                        Text("None connected. Pair a DualSense in Settings > Bluetooth.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(controllers, id: \.self) { name in
                            Label(name, systemImage: "gamecontroller.fill")
                        }
                    }
                }

                Section {
                    TextField("Console IP, e.g. 192.168.1.50", text: $consoleIP)
                        .keyboardType(.decimalPad)
                        .autocorrectionDisabled()
                    Picker("Console", selection: $isPS5) {
                        Text("PS5").tag(true)
                        Text("PS4").tag(false)
                    }
                    .pickerStyle(.segmented)
                    Button {
                        findConsole()
                    } label: {
                        HStack {
                            Text("Find console")
                            if searching {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(consoleIP.isEmpty || searching)

                    if let result {
                        Text(result)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                    }
                } header: {
                    Text("PlayStation")
                } footer: {
                    Text("Find the IP on your console: Settings > Network > Connection Status. Remote Play must be on: Settings > System > Remote Play.")
                }
            }
            .navigationTitle("Diagnostics")
            .themedList()
        .onAppear(perform: refreshControllers)
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in refreshControllers() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in refreshControllers() }
    }

    private func refreshControllers() {
        controllers = GCController.controllers().map { controller in
            "\(controller.vendorName ?? "Controller") (\(controller.productCategory))"
        }
    }

    private func findConsole() {
        searching = true
        result = nil
        let ip = consoleIP.trimmingCharacters(in: .whitespaces)
        let ps5 = isPS5
        Task {
            let text = await Task.detached { () -> String in
                do {
                    return try Discovery.search(ip: ip, ps5: ps5).summary
                } catch {
                    return "❌ \(error.localizedDescription)"
                }
            }.value
            result = text
            searching = false
        }
    }
}

struct CheckRow: View {
    let title: String
    let ok: Bool

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(ok ? Color.green : Color.red)
        }
    }
}

enum Capabilities {
    static var frameInterpolation: Bool {
        if #available(iOS 26.0, *) {
            return VTLowLatencyFrameInterpolationConfiguration.isSupported
        }
        return false
    }

    static var superResolution: Bool {
        if #available(iOS 26.0, *) {
            return VTLowLatencySuperResolutionScalerConfiguration.isSupported
        }
        return false
    }
}
