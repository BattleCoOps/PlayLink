import ChiakiLib
import SwiftUI

struct HomeView: View {
    @ObservedObject private var store = Store.shared
    @State private var showPair = false
    @State private var playing: PlayTarget?

    struct PlayTarget: Identifiable {
        let console: Console
        let wake: Bool
        var id: UUID { console.id }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if store.consoles.isEmpty {
                        Text("No consoles yet. Pair your PS5 while you're on the same Wi-Fi.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.consoles) { console in
                        Button {
                            playing = PlayTarget(console: console, wake: false)
                        } label: {
                            HStack {
                                Image(systemName: "playstation.logo")
                                    .font(.title2)
                                VStack(alignment: .leading) {
                                    Text(console.name).font(.headline)
                                    Text(console.host).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "play.fill")
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button("Wake & play") {
                                playing = PlayTarget(console: console, wake: true)
                            }
                            .tint(.blue)
                        }
                        .contextMenu {
                            Button("Play") { playing = PlayTarget(console: console, wake: false) }
                            Button("Wake from rest mode & play") { playing = PlayTarget(console: console, wake: true) }
                            Button("Forget console", role: .destructive) {
                                store.consoles.removeAll { $0.id == console.id }
                            }
                        }
                    }
                    .onDelete { store.consoles.remove(atOffsets: $0) }

                    Button {
                        showPair = true
                    } label: {
                        Label("Pair a console", systemImage: "plus.circle")
                    }
                } header: {
                    Text("Consoles")
                } footer: {
                    Text("Tap to play. If the console is in rest mode, long-press and choose Wake.")
                }

                Section {
                    NavigationLink("Stream settings") { SettingsView() }
                    NavigationLink("System check") { SystemCheckView() }
                    NavigationLink("Logs") { LogsView() }
                }
            }
            .navigationTitle("PlayLink")
            .sheet(isPresented: $showPair) { PairView() }
            .fullScreenCover(item: $playing) { target in
                StreamView(console: target.console, wake: target.wake)
            }
        }
    }
}

struct SettingsView: View {
    @ObservedObject private var store = Store.shared

    var body: some View {
        Form {
            Section {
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
                Picker("Bitrate", selection: $store.settings.bitrate) {
                    Text("Default").tag(0)
                    Text("10 Mbps").tag(10000)
                    Text("15 Mbps").tag(15000)
                    Text("20 Mbps").tag(20000)
                    Text("30 Mbps").tag(30000)
                }
            } footer: {
                Text("HEVC looks better at the same bitrate (PS5 only). Lower the bitrate if the picture stutters.")
            }

            Section {
                Toggle("Frame generation (2x)", isOn: $store.settings.frameGeneration)
                    .disabled(!Capabilities.frameInterpolation)
                Toggle("Upscaling (2x)", isOn: $store.settings.upscaling)
                    .disabled(!Capabilities.superResolution && !Capabilities.frameInterpolation)
                Toggle("Show frame rate", isOn: $store.settings.showStats)
            } header: {
                Text("Enhancements")
            } footer: {
                Text("Frame generation turns 60 fps into 120 fps on ProMotion screens. It adds about half a frame of delay. Upscaling doubles the resolution on your iPhone; with both on, 720p works best.")
            }

            Section("PSN account") {
                if let id = store.accountIDBase64 {
                    LabeledContent("Account ID", value: id)
                    Button("Remove account ID", role: .destructive) { store.accountID = nil }
                } else {
                    Text("Not signed in. You'll be asked when pairing.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Stream settings")
    }
}

struct LogsView: View {
    @State private var lines: [String] = []

    var body: some View {
        List(lines.indices.reversed(), id: \.self) { index in
            Text(lines[index])
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
        .navigationTitle("Logs")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = lines.joined(separator: "\n")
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
