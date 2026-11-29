import ChiakiLib
import SwiftUI

/// Runs chiaki's pairing (registration) with the PIN shown on the TV.
@MainActor
final class PairingModel: ObservableObject {
    enum State: Equatable {
        case idle
        case pairing
        case success(String)
        case failed(String)
    }

    @Published var state: State = .idle
    private var regist: OpaquePointer?
    private var host = ""
    private var ps5 = true

    func start(host: String, ps5: Bool, pin: UInt32, accountID: Data) {
        guard state != .pairing else { return }
        self.host = host
        self.ps5 = ps5
        state = .pairing
        LogStore.shared.add("Pairing with \(host)…")

        let context = Unmanaged.passRetained(self).toOpaque()
        let started: OpaquePointer? = host.withCString { hostPtr in
            accountID.withUnsafeBytes { raw in
                pl_regist_start(hostPtr, ps5, raw.bindMemory(to: UInt8.self).baseAddress, pin,
                                plLogCallback, pairingCallback, context)
            }
        }
        if let started {
            regist = started
        } else {
            Unmanaged<PairingModel>.fromOpaque(context).release()
            state = .failed("Couldn't start pairing. Check the IP address.")
        }
    }

    fileprivate func finish(paired: (name: String, mac: Data, registKey: Data, rpKey: Data)?, canceled: Bool) {
        freeRegist()
        if let paired {
            let name = paired.name.isEmpty ? (ps5 ? "PS5" : "PS4") : paired.name
            Store.shared.add(Console(name: name, host: host, ps5: ps5, mac: paired.mac,
                                     registKey: paired.registKey, rpKey: paired.rpKey))
            LogStore.shared.add("Paired with \(name)")
            state = .success(name)
        } else if canceled {
            state = .idle
        } else {
            state = .failed("Pairing failed. Check the IP and the PIN, and keep the Pair Device screen open on the PS5. See Logs for details.")
        }
    }

    private func freeRegist() {
        guard let regist else { return }
        self.regist = nil
        DispatchQueue.global().async { pl_regist_free(regist) }
    }
}

/// Called by chiaki on its own thread when pairing ends.
private let pairingCallback: PLRegistCb = { result, hostPtr, user in
    guard let user else { return }
    let model = Unmanaged<PairingModel>.fromOpaque(user).takeRetainedValue()
    var paired: (name: String, mac: Data, registKey: Data, rpKey: Data)?
    if Int(result) == Int(PL_REGIST_SUCCESS), let h = hostPtr?.pointee {
        let name = withUnsafeBytes(of: h.nickname) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        paired = (
            name,
            withUnsafeBytes(of: h.mac) { Data($0) },
            withUnsafeBytes(of: h.regist_key) { Data($0) },
            withUnsafeBytes(of: h.rp_key) { Data($0) }
        )
    }
    let canceled = Int(result) == Int(PL_REGIST_CANCELED)
    let result = paired
    Task { @MainActor in
        model.finish(paired: result, canceled: canceled)
    }
}

struct PairView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = Store.shared
    @StateObject private var model = PairingModel()
    @AppStorage("consoleIP") private var host = ""
    @AppStorage("isPS5") private var ps5 = true
    @State private var pin = ""
    @State private var showSignIn = false
    @State private var scanning = false
    @State private var found: [Discovery.Found] = []
    @State private var scanned = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let id = store.accountIDBase64 {
                        LabeledContent {
                            Text(id).font(.caption.monospaced()).foregroundStyle(Theme.secondaryText)
                        } label: {
                            SettingLabel(title: "PSN account", icon: "person.crop.circle.fill.badge.checkmark", color: Theme.ready)
                        }
                    } else {
                        Button {
                            showSignIn = true
                        } label: {
                            SettingLabel(title: "Sign in to PSN (required once)", icon: "person.crop.circle.badge.plus", color: .blue)
                        }
                    }
                } header: {
                    Text("1 · Account")
                } footer: {
                    Text("The console only pairs with a PSN account ID. PlayLink signs in once to look it up and keeps only the ID.")
                }

                Section {
                    Button {
                        scan()
                    } label: {
                        HStack {
                            SettingLabel(title: scanning ? "Searching…" : "Search this network", icon: "dot.radiowaves.left.and.right", color: Theme.violet)
                            if scanning {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(scanning)

                    ForEach(found) { console in
                        Button {
                            host = console.ip
                            ps5 = console.ps5
                            Theme.haptic()
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(console.name).foregroundStyle(.white)
                                    Text("\(console.ip) · \(console.ps5 ? "PS5" : "PS4") · \(console.ready ? "On" : "Rest mode")")
                                        .font(.caption).foregroundStyle(Theme.secondaryText)
                                }
                                Spacer()
                                if host == console.ip {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                                }
                            }
                        }
                    }
                    if scanned && found.isEmpty && !scanning {
                        Text("No consoles answered. Make sure it's on (or in rest mode with network features enabled) and allow Local Network access, or type the IP below.")
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }

                    TextField("Console IP, e.g. 192.168.1.50", text: $host)
                        .keyboardType(.decimalPad)
                    Picker("Console", selection: $ps5) {
                        Text("PS5").tag(true)
                        Text("PS4").tag(false)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("2 · Console")
                }

                Section {
                    TextField("8-digit PIN", text: $pin)
                        .keyboardType(.numberPad)
                        .font(.system(.title2, design: .monospaced).weight(.semibold))
                } header: {
                    Text("3 · PIN")
                } footer: {
                    Text(ps5
                         ? "On the PS5: Settings → System → Remote Play → Pair Device. Keep that screen open while pairing."
                         : "On the PS4: Settings → Remote Play Connection Settings → Add Device. Keep that screen open while pairing.")
                }

                Section {
                    Button {
                        guard let account = store.accountID, let code = UInt32(pin) else { return }
                        model.start(host: host.trimmingCharacters(in: .whitespaces), ps5: ps5, pin: code, accountID: account)
                    } label: {
                        HStack {
                            Text("Pair").font(.headline)
                            if model.state == .pairing {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(store.accountID == nil || host.isEmpty || pin.count != 8 || model.state == .pairing)

                    switch model.state {
                    case .success(let name):
                        Label("Paired with \(name). You're ready to play!", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Theme.ready)
                    case .failed(let message):
                        Text(message).foregroundStyle(.red)
                    default:
                        EmptyView()
                    }
                }
            }
            .themedList()
            .navigationTitle("Pair a console")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showSignIn) { PSNSocialSignInView() }
            .onChange(of: model.state) { _, state in
                if case .success = state {
                    Store.shared.onboardingDone = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        dismiss()
                    }
                }
            }
            .task { if found.isEmpty { scan() } }
        }
    }

    private func scan() {
        scanning = true
        Task {
            let results = await Task.detached { Discovery.scanSubnet() }.value
            found = results
            scanned = true
            scanning = false
            if host.isEmpty, let first = results.first {
                host = first.ip
                ps5 = first.ps5
            }
        }
    }
}
