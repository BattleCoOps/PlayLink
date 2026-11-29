import SwiftUI

/// Main tabs: Play, Social, Account.
struct MainTabView: View {
    @ObservedObject private var store = Store.shared
    @ObservedObject private var social = SocialStore.shared

    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("Play", systemImage: "play.circle.fill") }
            SocialView()
                .tabItem { Label("Social", systemImage: "person.2.fill") }
                .badge(social.requests.count)
            AccountView()
                .tabItem { Label("Account", systemImage: "person.crop.circle.fill") }
        }
        .onChange(of: store.activeProfileID) { _, _ in
            SocialStore.shared.syncProfile()
            Task { await SocialStore.shared.refreshAll() }
        }
        .task { await SocialStore.shared.refreshAll() }
    }
}

// MARK: - Shared pieces

struct AvatarView: View {
    let url: URL?
    let name: String
    var size: CGFloat = 44
    var online = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                ZStack {
                    Theme.heroGradient
                    Text(String(name.prefix(1)).uppercased())
                        .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.15), lineWidth: 1))

            if online {
                Circle()
                    .fill(Theme.ready)
                    .frame(width: size * 0.28, height: size * 0.28)
                    .overlay(Circle().stroke(Theme.navy, lineWidth: 2))
            }
        }
    }
}

/// Shown when no PSN account is connected to the active profile.
struct ConnectPSNPrompt: View {
    let title: String
    let detail: String
    @State var showSignIn = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.2.circle.fill")
                .font(.system(size: 56))
                .foregroundStyle(Theme.accentGradient)
            Text(title).font(.title3.weight(.bold)).foregroundStyle(.white)
            Text(detail)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryText)
            Button("Sign in to PSN") { showSignIn = true }
                .buttonStyle(PrimaryButtonStyle())
            Text("Uses Sony's own sign-in page. PlayLink stores a sign-in token in your iPhone's Keychain, never your password.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(24)
        .card(padding: 20)
        .padding(20)
        .sheet(isPresented: $showSignIn) { PSNSocialSignInView() }
    }
}

// MARK: - Social tab

struct SocialView: View {
    @ObservedObject private var social = SocialStore.shared
    @State private var section = 0

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                if social.signedIn {
                    content
                } else {
                    ScrollView {
                        ConnectPSNPrompt(title: "Friends & messages",
                                         detail: "Connect your PSN account to see who's online, chat with friends and answer friend requests.")
                    }
                }
            }
            .navigationTitle("Social")
        }
    }

    private var content: some View {
        List {
            Section {
                Picker("Section", selection: $section) {
                    Text("Friends").tag(0)
                    Text("Messages").tag(1)
                    Text(social.requests.isEmpty ? "Requests" : "Requests (\(social.requests.count))").tag(2)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
            }

            if let error = social.error {
                Text(error).font(.footnote).foregroundStyle(.orange)
                    .listRowBackground(Color.white.opacity(0.04))
            }

            switch section {
            case 0: friendsSection
            case 1: messagesSection
            default: requestsSection
            }
        }
        .scrollContentBackground(.hidden)
        .refreshable { await social.refreshAll() }
        .overlay {
            if social.loading && social.friends.isEmpty { ProgressView().tint(Theme.accent) }
        }
    }

    private var friendsSection: some View {
        Section {
            if social.friends.isEmpty && !social.loading {
                Text("No friends to show.").foregroundStyle(Theme.secondaryText)
            }
            ForEach(social.friends) { friend in
                NavigationLink {
                    FriendDetailView(friend: friend)
                } label: {
                    FriendRow(user: friend)
                }
                .listRowBackground(Color.white.opacity(0.04))
            }
        } header: {
            let online = social.friends.filter(\.presence.online).count
            Text("\(online) online · \(social.friends.count) friends")
        }
    }

    private var messagesSection: some View {
        Section {
            if social.groups.isEmpty && !social.loading {
                Text("No conversations yet.").foregroundStyle(Theme.secondaryText)
            }
            ForEach(social.groups) { group in
                NavigationLink {
                    ChatView(groupID: group.id, title: group.name)
                } label: {
                    HStack(spacing: 12) {
                        AvatarView(url: nil, name: group.name, size: 44)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(group.name).font(.headline).foregroundStyle(.white).lineLimit(1)
                                Spacer()
                                if let date = group.latest?.date {
                                    Text(date, format: .relative(presentation: .named))
                                        .font(.caption2).foregroundStyle(Theme.secondaryText)
                                }
                            }
                            HStack {
                                Text(group.latest.map { "\($0.senderName): \($0.preview)" } ?? "")
                                    .font(.subheadline).foregroundStyle(Theme.secondaryText).lineLimit(1)
                                Spacer()
                                if group.unread {
                                    Circle().fill(Theme.accent).frame(width: 8, height: 8)
                                }
                            }
                        }
                    }
                }
                .listRowBackground(Color.white.opacity(0.04))
            }
        } header: {
            Text("Messages")
        }
    }

    private var requestsSection: some View {
        Section {
            if social.requests.isEmpty {
                Text("No friend requests.").foregroundStyle(Theme.secondaryText)
            }
            ForEach(social.requests) { user in
                HStack(spacing: 12) {
                    AvatarView(url: user.avatarURL, name: user.onlineId)
                    Text(user.onlineId).font(.headline).foregroundStyle(.white)
                    Spacer()
                    Button {
                        Task { await social.accept(user) }
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.headline)
                            .foregroundStyle(Theme.navy)
                            .frame(width: 36, height: 36)
                            .background(Theme.accentGradient, in: Circle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        Task { await social.decline(user) }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .listRowBackground(Color.white.opacity(0.04))
            }
        } header: {
            Text("Friend requests")
        }
    }
}

private struct FriendRow: View {
    let user: PSNUser

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(url: user.avatarURL, name: user.onlineId, online: user.presence.online)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(user.onlineId).font(.headline).foregroundStyle(.white)
                    if user.isPlus {
                        Image(systemName: "plus.circle.fill").font(.caption).foregroundStyle(.yellow)
                    }
                }
                Text(user.presence.label)
                    .font(.caption)
                    .foregroundStyle(user.presence.online ? Theme.ready : Theme.secondaryText)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Friend detail

struct FriendDetailView: View {
    let friend: PSNUser
    @ObservedObject var social = SocialStore.shared
    @Environment(\.dismiss) var dismiss
    @State var chat: ChatTarget?
    @State var opening = false
    @State var confirmRemove = false

    struct ChatTarget: Identifiable, Hashable {
        let id: String
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                AvatarView(url: friend.avatarURL, name: friend.onlineId, size: 110, online: friend.presence.online)
                    .padding(.top, 20)
                HStack(spacing: 8) {
                    Text(friend.onlineId).font(.title.weight(.bold))
                    if friend.isPlus {
                        Image(systemName: "plus.circle.fill").foregroundStyle(.yellow)
                    }
                }
                StatusPill(text: friend.presence.label, color: friend.presence.online ? Theme.ready : .white.opacity(0.6))
                if let status = friend.presence.gameStatus, !status.isEmpty {
                    Text(status).font(.subheadline).foregroundStyle(Theme.secondaryText).multilineTextAlignment(.center)
                }
                if !friend.aboutMe.isEmpty {
                    Text(friend.aboutMe)
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card()
                }
                Button {
                    openChat()
                } label: {
                    if opening { ProgressView().tint(Theme.navy) } else { Label("Message", systemImage: "message.fill") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(opening)

                Button("Remove friend", role: .destructive) { confirmRemove = true }
                    .buttonStyle(GlassButtonStyle())
            }
            .padding(20)
            .foregroundStyle(.white)
        }
        .background(AppBackground())
        .navigationTitle(friend.onlineId)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $chat) { target in
            ChatView(groupID: target.id, title: friend.onlineId)
        }
        .confirmationDialog("Remove \(friend.onlineId) as a friend?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove friend", role: .destructive) {
                Task {
                    await social.removeFriend(friend)
                    dismiss()
                }
            }
        }
    }

    private func openChat() {
        opening = true
        Task {
            do {
                let id = try await social.client.chat(with: friend.id)
                chat = ChatTarget(id: id)
            } catch {
                social.error = error.localizedDescription
            }
            opening = false
        }
    }
}

// MARK: - Chat

struct ChatView: View {
    let groupID: String
    let title: String
    @ObservedObject var social = SocialStore.shared
    @State var messages: [PSNMessage] = []
    @State var draft = ""
    @State var sending = false
    @State var myID: String?
    @State var loadError: String?

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if let loadError {
                            Text(loadError).font(.footnote).foregroundStyle(.orange)
                        }
                        ForEach(messages) { message in
                            bubble(message).id(message.id)
                        }
                    }
                    .padding()
                }
                .onChange(of: messages) { _, list in
                    if let last = list.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }

            HStack(spacing: 10) {
                TextField("Message", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                Button {
                    send()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.headline)
                        .foregroundStyle(Theme.navy)
                        .frame(width: 38, height: 38)
                        .background(Theme.accentGradient, in: Circle())
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
                .opacity(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)
        }
        .background(AppBackground())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            myID = try? await social.client.myAccountID()
            // Refresh while the chat is open.
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            }
        }
    }

    private func bubble(_ message: PSNMessage) -> some View {
        let mine = message.senderID == myID
        return HStack {
            if mine { Spacer(minLength: 50) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                if !mine {
                    Text(message.senderName).font(.caption2.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                }
                if message.kind == .text {
                    Text(message.body)
                        .foregroundStyle(mine ? Theme.navy : .white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background {
                            if mine {
                                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.accentGradient)
                            } else {
                                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.1))
                            }
                        }
                } else {
                    AttachmentView(message: message, groupID: groupID)
                }
                Text(message.date, format: .dateTime.hour().minute())
                    .font(.caption2).foregroundStyle(Theme.secondaryText)
            }
            if !mine { Spacer(minLength: 50) }
        }
    }

    private func load() async {
        do {
            let list = try await social.client.messages(in: groupID)
            if list != messages { messages = list }
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        sending = true
        Task {
            do {
                try await social.client.send(text, to: groupID)
                draft = ""
                Theme.haptic()
                await load()
                await social.refreshGroups()
            } catch {
                loadError = error.localizedDescription
            }
            sending = false
        }
    }
}
