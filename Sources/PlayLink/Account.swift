import SwiftUI

/// Account tab: PSN profile, local profiles and recently played games.
struct AccountView: View {
    @ObservedObject private var store = Store.shared
    @ObservedObject private var social = SocialStore.shared
    @State private var showSettings = false
    @State private var showNewProfile = false
    @State private var newProfileName = ""
    @State private var renaming: Profile?
    @State private var renameText = ""
    @State private var confirmSignOut = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if social.signedIn {
                        profileHeader
                    } else {
                        ConnectPSNPrompt(title: "Your PlayStation profile",
                                         detail: "Connect your PSN account to see your profile, friends, messages and recently played games.")
                            .listRowInsets(EdgeInsets())
                    }
                }
                .listRowBackground(Color.clear)

                if !social.games.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(social.games) { game in
                                    GameTile(game: game)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    } header: {
                        Text("Recently played")
                    } footer: {
                        Text("Remote Play shows your console's home screen. Start a game from there once you're connected.")
                    }
                }

                Section {
                    ForEach(store.profiles) { profile in
                        Button {
                            store.switchProfile(to: profile.id)
                            Theme.haptic()
                        } label: {
                            HStack(spacing: 12) {
                                AvatarView(url: profile.avatarURL.flatMap(URL.init(string:)), name: profile.name, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.name).foregroundStyle(.white)
                                    Text(profileDetail(profile)).font(.caption).foregroundStyle(Theme.secondaryText)
                                }
                                Spacer()
                                if profile.id == store.activeProfileID {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                                }
                            }
                        }
                        .swipeActions {
                            if profile.id != store.activeProfileID {
                                Button("Delete", role: .destructive) { store.deleteProfile(profile.id) }
                            }
                            Button("Rename") {
                                renameText = profile.name
                                renaming = profile
                            }
                            .tint(.blue)
                        }
                        .listRowBackground(Color.white.opacity(0.04))
                    }
                    Button {
                        newProfileName = ""
                        showNewProfile = true
                    } label: {
                        Label("Add profile", systemImage: "person.crop.circle.badge.plus")
                    }
                    .listRowBackground(Color.white.opacity(0.04))
                } header: {
                    Text("Profiles")
                } footer: {
                    Text("Each profile has its own PSN account and paired consoles. Swipe a profile to rename or delete it.")
                }

                Section {
                    Button {
                        showSettings = true
                    } label: {
                        SettingLabel(title: "Settings", icon: "gearshape.fill", color: .gray)
                    }
                    if social.signedIn {
                        Button(role: .destructive) {
                            confirmSignOut = true
                        } label: {
                            SettingLabel(title: "Disconnect PSN account", icon: "rectangle.portrait.and.arrow.right", color: .red)
                        }
                    }
                }
                .listRowBackground(Color.white.opacity(0.04))
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle("Account")
            .refreshable { await social.refreshAll() }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .alert("New profile", isPresented: $showNewProfile) {
                TextField("Name", text: $newProfileName)
                Button("Create") { store.addProfile(named: newProfileName.trimmingCharacters(in: .whitespaces)) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You'll sign in to PSN and pair consoles for the new profile.")
            }
            .alert("Rename profile", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $renameText)
                Button("Save") {
                    if let renaming { store.renameProfile(renaming.id, to: renameText.trimmingCharacters(in: .whitespaces)) }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .confirmationDialog("Disconnect PSN account?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { Task { await social.signOut() } }
            } message: {
                Text("Friends and messages will be hidden. Your paired consoles stay.")
            }
        }
    }

    private func profileDetail(_ profile: Profile) -> String {
        let consoles = profile.consoles.count == 1 ? "1 console" : "\(profile.consoles.count) consoles"
        if let online = profile.onlineId { return "\(online) · \(consoles)" }
        return profile.accountID == nil ? "Not signed in · \(consoles)" : consoles
    }

    @ViewBuilder
    private var profileHeader: some View {
        VStack(spacing: 12) {
            if let me = social.me {
                AvatarView(url: me.avatarURL, name: me.onlineId, size: 96, online: me.presence.online)
                HStack(spacing: 8) {
                    Text(me.onlineId).font(.title2.weight(.bold)).foregroundStyle(.white)
                    if me.isPlus {
                        Label("PS Plus", systemImage: "plus.circle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.yellow)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.yellow.opacity(0.15), in: Capsule())
                    }
                }
                StatusPill(text: me.presence.label, color: me.presence.online ? Theme.ready : .white.opacity(0.6))
                if !me.aboutMe.isEmpty {
                    Text(me.aboutMe)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.secondaryText)
                }
                HStack(spacing: 10) {
                    stat("\(social.friends.count)", "Friends")
                    stat("\(social.friends.filter(\.presence.online).count)", "Online")
                    stat("\(social.games.count)", "Games")
                }
                .padding(.top, 4)
            } else if social.loading {
                ProgressView().tint(Theme.accent).padding(30)
            } else {
                Text(social.error ?? "Couldn't load your profile.")
                    .foregroundStyle(Theme.secondaryText)
                Button("Try again") { Task { await social.refreshAll() } }
                    .buttonStyle(GlassButtonStyle())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline).foregroundStyle(.white)
            Text(label).font(.caption).foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .card(padding: 10)
    }
}

private struct GameTile: View {
    let game: PSNGame

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AsyncImage(url: game.imageURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                ZStack {
                    Theme.heroGradient
                    Image(systemName: "gamecontroller.fill").foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(width: 120, height: 120)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(game.name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .frame(width: 120, alignment: .leading)
            if let last = game.lastPlayed {
                Text(last, format: .relative(presentation: .named))
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }
}
