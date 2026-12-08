import SwiftUI

struct AccountView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var isPresented

    @State private var isSignUp = false
    @State private var firstName = ""
    @State private var lastName = ""
    @State private var username = ""
    @State private var birthDate = Calendar.current.date(byAdding: .year, value: -18, to: Date()) ?? Date()
    @State private var email = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var isWorking = false
    @State private var message: String?
    @State private var confirmDelete = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if model.schema == .missing {
                    SchemaBanner()
                        .padding(.horizontal)
                }

                if model.isSignedIn {
                    signedInContent
                } else {
                    signedOutContent
                }
            }
            .padding(.vertical, 16)
        }
        .background(Theme.background)
        .navigationTitle(model.isSignedIn ? "Profile" : "Account")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isPresented {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Theme.muted)
                    }
                }
            }
        }
        .alert("Account", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        .confirmationDialog("Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete account and data", role: .destructive) {
                Task { await deleteAccount() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cannot be undone. Your ratings, dishes, favorites, and friends will be deleted.")
        }
    }

    private var signedInContent: some View {
        VStack(spacing: 16) {
            profileHeaderCard
            tierCareerCard
            statsRowCard
            favoritesCard
            friendsCard
            accountSettingsCard
            dataPrivacyNote
        }
        .padding(.horizontal, 16)
    }

    private var profileHeaderCard: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(Theme.accent.gradient)
                    .frame(width: 60, height: 60)
                Text(avatarMonogram)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(model.profileName ?? model.userEmail ?? "Signed in")
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                if model.profileName != nil, let email = model.userEmail {
                    Text(email)
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
                if let username = model.username {
                    Text("@\(username)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                if let born = formattedBirthDate {
                    Text("Born \(born)")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 7, height: 7)
                    Text("what i eat member")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.muted)
                }
            }
            Spacer()
        }
        .padding(16)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var tierCareerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("LEVEL")
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(Theme.gold)
                        .tracking(1)
                    Text(model.tier.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                }
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "flame.fill")
                        .font(.subheadline)
                        .foregroundStyle(Theme.gold)
                    Text("\(model.tier.level)")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.12))
                .clipShape(Capsule())
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.15))
                        .frame(height: 8)
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: max(12, geo.size.width * tierProgressRatio), height: 8)
                }
            }
            .frame(height: 8)

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.footnote)
                    .foregroundStyle(Theme.gold)
                    .padding(.top, 2)
                Text(model.tier.nextHint)
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.85))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 12))

            VStack(spacing: 8) {
                unlockRow(
                    title: "Rate and vote",
                    status: "On for every restaurant",
                    unlocked: true
                )
                unlockRow(
                    title: "Suggest a new dish",
                    status: model.tier.canAddDish ? "Unlocked at level 3" : "Locked until level 3",
                    unlocked: model.tier.canAddDish
                )
                unlockRow(
                    title: "Add a missing restaurant",
                    status: model.tier.canAddRestaurant ? "Unlocked at level 4" : "Locked until level 4",
                    unlocked: model.tier.canAddRestaurant
                )
            }
        }
        .padding(18)
        .background(Color(red: 0.12, green: 0.12, blue: 0.14))
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    private func unlockRow(title: String, status: String, unlocked: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: unlocked ? "checkmark.circle.fill" : "lock.circle.fill")
                .foregroundStyle(unlocked ? Color.green : Color.white.opacity(0.35))
                .font(.subheadline)
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white)
            Spacer()
            Text(status)
                .font(.caption2)
                .foregroundStyle(unlocked ? Color.white.opacity(0.7) : Color.white.opacity(0.4))
                .multilineTextAlignment(.trailing)
        }
    }

    private var tierProgressRatio: CGFloat {
        switch model.tier.level {
        case 0:
            min(1, max(0.05, CGFloat(model.tier.ratingCount) / 3))
        case 1:
            min(1, max(0.1, CGFloat(model.tier.ratingCount) / 10))
        case 2:
            min(1, max(0.2, CGFloat(model.tier.ratingCount) / 20))
        case 3:
            min(1, max(0.3, CGFloat(model.tier.ratingCount) / 40))
        default:
            1
        }
    }

    private var statsRowCard: some View {
        HStack(spacing: 0) {
            statColumn(value: "\(model.tier.ratingCount)", label: "Ratings", icon: "star.fill")
            Divider().frame(height: 36)
            statColumn(value: "\(model.tier.goodRatingCount)", label: "Good", icon: "hand.thumbsup.fill")
            Divider().frame(height: 36)
            statColumn(
                value: "\(model.tier.favoriteCountryCount)/\(model.tier.maxFavoriteCountries)",
                label: "Countries",
                icon: "flag.fill"
            )
        }
        .padding(.vertical, 14)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func statColumn(value: String, label: String, icon: String) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2)
                    .foregroundStyle(Theme.accent)
                Text(value)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Theme.ink)
            }
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
    }

    private var favoritesCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Saved favorites")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Theme.ink)

            VStack(alignment: .leading, spacing: 8) {
                Text("Favorite countries")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                if let countries = model.favorite?.countries, !countries.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(countries) { country in
                                HStack(spacing: 6) {
                                    Text(flagEmoji(for: country.code))
                                    Text(country.name)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(Theme.ink)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Theme.peach)
                                .clipShape(Capsule())
                            }
                        }
                    }
                } else {
                    Text("No favorite countries yet.")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Favorite restaurant")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                if let place = model.favorite?.restaurant {
                    HStack(spacing: 12) {
                        Image(systemName: "heart.fill")
                            .font(.title3)
                            .foregroundStyle(Theme.accent)
                            .padding(8)
                            .background(Theme.accent.opacity(0.1))
                            .clipShape(Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(place.name)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Theme.ink)
                            Text(place.city)
                                .font(.caption)
                                .foregroundStyle(Theme.muted)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .background(Theme.peach)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    Text("Tap the heart on a restaurant to save it here.")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
            }
        }
        .padding(16)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var friendsCard: some View {
        let count = model.friends.filter { $0.status == .accepted }.count
        let requests = model.friends.filter(\.incoming).count
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Friends")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text(count == 1 ? "1 friend" : "\(count) friends")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.muted)
            }
            Text(requests == 0
                 ? "Add someone by username. You're friends after they accept."
                 : (requests == 1 ? "1 person wants to be friends." : "\(requests) people want to be friends."))
                .font(.caption)
                .foregroundStyle(Theme.muted)
            NavigationLink {
                FriendsView()
            } label: {
                HStack {
                    Image(systemName: "person.badge.plus")
                    Text("Add friends")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                }
                .foregroundStyle(Theme.ink)
                .padding(12)
                .background(Theme.peach, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var accountSettingsCard: some View {
        VStack(spacing: 12) {
            Button {
                Task { await signOut() }
            } label: {
                HStack {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                    Text("Sign out")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                }
                .foregroundStyle(Theme.ink)
                .padding(14)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line, lineWidth: 1))
            }
            Button {
                confirmDelete = true
            } label: {
                HStack {
                    Image(systemName: "trash")
                    Text("Delete account")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                }
                .foregroundStyle(Color.red)
                .padding(14)
                .background(Color.red.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    private var dataPrivacyNote: some View {
        Text("Your name, date of birth, ratings, dishes, favorites, friends, and level are stored on your account. Your location is only used for directions and is not saved.")
            .font(.caption2)
            .foregroundStyle(Theme.muted)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .padding(.top, 4)
    }

    private var signedOutContent: some View {
        VStack(spacing: 18) {
            heroCard
            benefitsCard
            formCard
            Text("Sign-in is handled by Supabase. This app does not use another sign-in method.")
                .font(.caption2)
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
        }
        .padding(.horizontal, 16)
    }

    private var heroCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "fork.knife.circle.fill")
                .font(.system(size: 46))
                .foregroundStyle(Theme.accent)
                .padding(.top, 4)
            Text("Join what i eat")
                .font(.title3.weight(.bold))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            Text("Vote on the best dishes, unlock levels, and save the places you like.")
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    private var benefitsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("WHY JOIN")
                .font(.caption2.weight(.heavy))
                .foregroundStyle(Theme.muted)
                .tracking(0.8)
            benefitRow(
                icon: "hand.thumbsup.fill",
                color: Theme.accent,
                title: "Vote on the top dishes",
                desc: "Help people find the dishes worth ordering."
            )
            benefitRow(
                icon: "flame.fill",
                color: Theme.gold,
                title: "Levels, then your own dishes",
                desc: "From level 3 you can suggest a new dish for others to vote on."
            )
            benefitRow(
                icon: "heart.fill",
                color: Theme.accent,
                title: "Favorites on your account",
                desc: "Your favorite countries and restaurant stay with you."
            )
        }
        .padding(18)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func benefitRow(icon: String, color: Color, title: String, desc: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.headline)
                .foregroundStyle(color)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
        }
    }

    private var formCard: some View {
        VStack(spacing: 16) {
            Picker("Account mode", selection: $isSignUp) {
                Text("Sign in").tag(false)
                Text("Create account").tag(true)
            }
            .pickerStyle(.segmented)

            VStack(spacing: 12) {
                if isSignUp {
                    entryField(icon: "person.fill", placeholder: "First name", text: $firstName, contentType: .givenName)
                    entryField(icon: "person.fill", placeholder: "Last name", text: $lastName, contentType: .familyName)
                    entryField(
                        icon: "at",
                        placeholder: "Username",
                        text: $username,
                        contentType: .username,
                        capitalization: .never
                    )
                    statusLine(
                        ok: Backend.normalizedUsername(username) != nil,
                        text: "3–20 letters, numbers, or underscores"
                    )
                    DatePicker(
                        "Date of birth",
                        selection: $birthDate,
                        in: birthDateRange,
                        displayedComponents: .date
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .padding(14)
                    .background(Theme.peach)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                HStack(spacing: 12) {
                    Image(systemName: "envelope.fill")
                        .foregroundStyle(Theme.muted)
                        .frame(width: 20)
                    TextField("Email", text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .padding(14)
                .background(Theme.peach)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                HStack(spacing: 12) {
                    Image(systemName: "lock.fill")
                        .foregroundStyle(Theme.muted)
                        .frame(width: 20)
                    Group {
                        if showPassword {
                            TextField("Password", text: $password)
                        } else {
                            SecureField("Password", text: $password)
                        }
                    }
                    .textContentType(isSignUp ? .newPassword : .password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    Button {
                        showPassword.toggle()
                    } label: {
                        Image(systemName: showPassword ? "eye.slash.fill" : "eye.fill")
                            .foregroundStyle(Theme.muted)
                    }
                }
                .padding(14)
                .background(Theme.peach)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                if isSignUp {
                    statusLine(ok: password.count >= 6, text: "Use at least 6 characters")
                }
            }

            Button {
                Task {
                    if isSignUp {
                        await signUp()
                    } else {
                        await signIn()
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if isWorking {
                        ProgressView().tint(.white)
                    }
                    Text(isWorking ? "Working…" : (isSignUp ? "Create account" : "Sign in"))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(canSubmit && !isWorking ? Theme.accent : Color.gray.opacity(0.4))
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .disabled(!canSubmit || isWorking)

            Button {
                isSignUp.toggle()
            } label: {
                Text(isSignUp ? "Already have an account? Sign in" : "No account yet? Create one")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.accent)
            }
        }
        .padding(18)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var avatarMonogram: String {
        let source = model.profileName ?? model.userEmail
        guard let source, let first = source.first else { return "W" }
        return String(first).uppercased()
    }

    private var formattedBirthDate: String? {
        guard let iso = model.birthDate else { return nil }
        let pieces = iso.split(separator: "-")
        guard pieces.count == 3,
              let year = Int(pieces[0]),
              let month = Int(pieces[1]),
              let day = Int(pieces[2]) else { return nil }
        var parts = DateComponents()
        parts.year = year
        parts.month = month
        parts.day = day
        guard let date = Calendar.current.date(from: parts) else { return nil }
        return date.formatted(date: .long, time: .omitted)
    }

    private var birthDateRange: ClosedRange<Date> {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let latest = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let earliest = calendar.date(byAdding: .year, value: -120, to: today) ?? latest
        return earliest...latest
    }

    private func entryField(
        icon: String,
        placeholder: String,
        text: Binding<String>,
        contentType: UITextContentType,
        capitalization: TextInputAutocapitalization = .words
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Theme.muted)
                .frame(width: 20)
            TextField(placeholder, text: text)
                .textContentType(contentType)
                .textInputAutocapitalization(capitalization)
                .autocorrectionDisabled()
        }
        .padding(14)
        .background(Theme.peach)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func statusLine(ok: Bool, text: String) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "info.circle")
                .font(.caption2)
                .foregroundStyle(ok ? Color.green : Theme.muted)
            Text(text)
                .font(.caption2)
                .foregroundStyle(ok ? Color.green : Theme.muted)
            Spacer()
        }
    }

    private func flagEmoji(for countryCode: String) -> String {
        let base: UInt32 = 127397
        var result = ""
        for scalar in countryCode.uppercased().unicodeScalars {
            if let flag = UnicodeScalar(base + scalar.value) {
                result.unicodeScalars.append(flag)
            }
        }
        return result.isEmpty ? "🌍" : result
    }

    private var canSubmit: Bool {
        let accountReady = email.contains("@") && password.count >= 6
        guard isSignUp else { return accountReady }
        return accountReady
            && Backend.normalizedPersonName(firstName) != nil
            && Backend.normalizedPersonName(lastName) != nil
            && Backend.normalizedUsername(username) != nil
            && Backend.birthDateISO(birthDate) != nil
    }

    private func signIn() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await Backend.signIn(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            await model.refreshSession()
            password = ""
        } catch {
            message = error.localizedDescription
        }
    }

    private func signUp() async {
        isWorking = true
        defer { isWorking = false }
        do {
            let ready = try await Backend.signUp(
                email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                password: password,
                username: username,
                firstName: firstName,
                lastName: lastName,
                birthDate: birthDate
            )
            await model.refreshSession()
            password = ""
            if ready {
                firstName = ""
                lastName = ""
                username = ""
            }
            if !ready && !model.isSignedIn {
                message = "We sent a confirmation email. Sign in after you confirm it."
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func signOut() async {
        do {
            try await Backend.signOut()
            await model.refreshSession()
        } catch {
            message = error.localizedDescription
        }
    }

    private func deleteAccount() async {
        do {
            try await Backend.deleteAccount()
            await model.refreshSession()
            message = "The account was deleted."
        } catch {
            message = error.localizedDescription
        }
    }
}
