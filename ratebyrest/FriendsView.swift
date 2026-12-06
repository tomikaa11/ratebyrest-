import SwiftUI

struct FriendsView: View {
    @Environment(AppModel.self) private var model

    @State private var usernameDraft = ""
    @State private var query = ""
    @State private var match: FriendProfile?
    @State private var searched = false
    @State private var isWorking = false
    @State private var message: String?

    private var requests: [FriendLink] {
        model.friends.filter { $0.incoming }
    }

    private var waiting: [FriendLink] {
        model.friends.filter { $0.status == .pending && !$0.incoming }
    }

    private var accepted: [FriendLink] {
        model.friends.filter { $0.status == .accepted }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !model.friendsReady {
                    Text("Friend lists are not connected yet. Run supabase/schema.sql in the Supabase SQL Editor, then come back.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.ink)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 18))
                }

                usernameCard
                addCard

                if !requests.isEmpty {
                    section(title: "Requests") {
                        ForEach(requests) { link in
                            friendRow(link, actionTitle: "Accept", destructive: false) {
                                Task { await accept(link) }
                            }
                        }
                    }
                }

                section(title: "Friends") {
                    if accepted.isEmpty {
                        Text("Friends show up here after you both connect.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.muted)
                    } else {
                        ForEach(accepted) { link in
                            friendRow(link, actionTitle: "Remove", destructive: true) {
                                Task { await remove(link) }
                            }
                        }
                    }
                }

                if !waiting.isEmpty {
                    section(title: "Waiting for them") {
                        ForEach(waiting) { link in
                            friendRow(link, actionTitle: "Cancel", destructive: true) {
                                Task { await remove(link) }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("Friends")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await model.refreshFriends()
            if usernameDraft.isEmpty, let username = model.username {
                usernameDraft = username
            }
        }
        .alert("Friends", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private var usernameCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your username")
                .font(.headline.weight(.bold))
                .foregroundStyle(Theme.ink)
            Text("This is what other people type to add you. A friendship only starts when the other person accepts.")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                TextField("for example, anna_buda", text: $usernameDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(isWorking ? "Saving…" : "Save") {
                    Task { await saveUsername() }
                }
                .font(.subheadline.weight(.bold))
                .disabled(isWorking || Backend.normalizedUsername(usernameDraft) == nil)
            }
            .padding(12)
            .background(Color(white: 0.96), in: RoundedRectangle(cornerRadius: 12))
        }
        .padding(16)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 18))
    }

    private var addCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add a friend")
                .font(.headline.weight(.bold))
                .foregroundStyle(Theme.ink)
            HStack(spacing: 8) {
                TextField("Their username", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Find") {
                    Task { await search() }
                }
                .font(.subheadline.weight(.bold))
                .disabled(isWorking || Backend.normalizedUsername(query) == nil)
            }
            .padding(12)
            .background(Color(white: 0.96), in: RoundedRectangle(cornerRadius: 12))

            if let match {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("@\(match.username)")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Theme.ink)
                        Text(statusText(for: match))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    if let link = existing(match), link.incoming {
                        Button("Accept") { Task { await accept(link) } }
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Theme.accent)
                    } else if existing(match) == nil {
                        Button("Add") { Task { await add(match) } }
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Theme.accent)
                            .disabled(model.username == nil)
                    }
                }
            } else if searched {
                Text("No one is using that username yet.")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
            }
        }
        .padding(16)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 18))
    }

    private func section<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline.weight(.bold))
                .foregroundStyle(Theme.ink)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 18))
    }

    private func friendRow(
        _ link: FriendLink,
        actionTitle: String,
        destructive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("@\(link.username)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.ink)
                Text(link.incoming ? "Wants to be friends" : (link.status == .accepted ? "Friends" : "Request sent"))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
            Spacer()
            Button(actionTitle, action: action)
                .font(.caption.weight(.bold))
                .foregroundStyle(destructive ? Color.red : Theme.accent)
        }
    }

    private func existing(_ profile: FriendProfile) -> FriendLink? {
        model.friends.first { $0.userID == profile.userID }
    }

    private func statusText(for profile: FriendProfile) -> String {
        guard let link = existing(profile) else {
            return model.username == nil ? "Save a username before you can add them." : "Not connected yet."
        }
        if link.status == .accepted { return "You're already friends." }
        return link.incoming ? "They already asked you." : "You already sent a request."
    }

    private func saveUsername() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await model.saveUsername(usernameDraft)
            message = "Username saved. Other people can add you with it."
        } catch {
            message = error.localizedDescription
        }
    }

    private func search() async {
        isWorking = true
        defer { isWorking = false }
        searched = true
        match = nil
        do {
            match = try await Backend.searchFriend(username: query)
        } catch {
            message = error.localizedDescription
        }
    }

    private func add(_ profile: FriendProfile) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await model.sendFriendRequest(to: profile.userID)
            message = "Request sent. You're friends once @\(profile.username) accepts."
        } catch {
            message = error.localizedDescription
        }
    }

    private func accept(_ link: FriendLink) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await model.acceptFriend(link.id)
        } catch {
            message = error.localizedDescription
        }
    }

    private func remove(_ link: FriendLink) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await model.removeFriend(link.id)
        } catch {
            message = error.localizedDescription
        }
    }
}
