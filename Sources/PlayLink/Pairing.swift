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

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let id = store.accountIDBase64 {
                        LabeledContent("PSN account", value: id)
                    } else {
                        Button("Sign in to PSN (required once)") { showSignIn = true }
                    }
                } footer: {
                    Text("The PlayStation only pairs with a PSN account ID. PlayLink signs in once to look it up and keeps only the ID.")
                }

                Section {
                    TextField("Console IP, e.g. 192.168.1.50", text: $host)
                        .keyboardType(.decimalPad)
                    Picker("Console", selection: $ps5) {
                        Text("PS5").tag(true)
                        Text("PS4").tag(false)
                    }
                    .pickerStyle(.segmented)
                    TextField("8-digit PIN from the TV", text: $pin)
                        .keyboardType(.numberPad)
                        .font(.title3.monospacedDigit())
                } footer: {
                    Text(ps5
                         ? "On the PS5: Settings > System > Remote Play > Pair Device. Keep that screen open."
                         : "On the PS4: Settings > Remote Play Connection Settings > Add Device. Keep that screen open.")
                }

                Section {
                    Button {
                        guard let account = store.accountID, let code = UInt32(pin) else { return }
                        model.start(host: host.trimmingCharacters(in: .whitespaces), ps5: ps5, pin: code, accountID: account)
                    } label: {
                        HStack {
                            Text("Pair")
                            if model.state == .pairing {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(store.accountID == nil || host.isEmpty || pin.count != 8 || model.state == .pairing)

                    switch model.state {
                    case .success(let name):
                        Label("Paired with \(name)", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    case .failed(let message):
                        Text(message).foregroundStyle(.red)
                    default:
                        EmptyView()
                    }
                }
            }
            .navigationTitle("Pair a console")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showSignIn) { PSNSignInView() }
        }
    }
}
