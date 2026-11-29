import ChiakiLib
import Foundation

/// Polls paired consoles so the home screen can show whether each one is on,
/// in rest mode or unreachable, and what's playing.
@MainActor
final class ConsoleMonitor: ObservableObject {
    enum State: Equatable {
        case checking
        case ready(game: String?, remote: Bool)
        case standby(remote: Bool)
        case offline

        var label: String {
            switch self {
            case .checking: return "Checking…"
            case .ready(_, let remote): return remote ? "Ready · Remote" : "Ready"
            case .standby(let remote): return remote ? "Rest mode · Remote" : "Rest mode"
            case .offline: return "Not found"
            }
        }

        var game: String? {
            if case .ready(let game, _) = self { return game }
            return nil
        }
    }

    static let shared = ConsoleMonitor()

    @Published private(set) var states: [UUID: State] = [:]
    private var task: Task<Void, Never>?

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    func state(for console: Console) -> State {
        states[console.id] ?? .checking
    }

    func refresh() async {
        for console in Store.shared.consoles {
            let state = await Task.detached { Self.check(console) }.value
            states[console.id] = state
        }
    }

    nonisolated private static func check(_ console: Console) -> State {
        func probe(_ host: String, remote: Bool) -> State? {
            guard let info = try? Discovery.search(ip: host, ps5: console.ps5, attempts: 1, timeoutMs: 700) else { return nil }
            if info.code == 620 { return .standby(remote: remote) }
            return .ready(game: info.fields["running-app-name"], remote: remote)
        }
        if let local = probe(console.host, remote: false) { return local }
        let remote = console.remoteHost.trimmingCharacters(in: .whitespaces)
        if !remote.isEmpty, let state = probe(remote, remote: true) { return state }
        return .offline
    }

    /// Sends a wake-up packet to wherever the console was last seen.
    func wake(_ console: Console) {
        let state = self.state(for: console)
        var host = console.host
        if case .standby(true) = state { host = console.remoteHost }
        states[console.id] = .checking
        let key = console.registKey
        let ps5 = console.ps5
        Task.detached {
            let result = key.withUnsafeBytes { raw in
                host.withCString { pl_wakeup($0, raw.bindMemory(to: UInt8.self).baseAddress, ps5) }
            }
            LogStore.shared.add("Wake-up sent to \(host): \(String(cString: pl_error_string(result)))")
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            await self?.refresh()
        }
    }
}
