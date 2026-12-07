import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

struct RestaurantDetailView: View {
    @Environment(AppModel.self) private var model
    let place: RestaurantPlace
    var diet: DietKind? = nil
    var avoided: Set<Allergen> = []

    @State private var row: RestaurantRow?
    @State private var ratings: [RatingRow] = []
    @State private var dishes: [DishRow] = []
    @State private var marks: [String: DishMarks] = [:]
    @State private var dishName = ""
    @State private var newDiets: Set<DietKind> = []
    @State private var newAllergens: Set<Allergen> = []
    @State private var taggingDish: DishRank?
    @State private var draftDiets: Set<DietKind> = []
    @State private var draftAllergens: Set<Allergen> = []
    @State private var isWorking = false
    @State private var status: String?
    @State private var showAccount = false
    @State private var showReport = false
    @State private var reportDishID: UUID?
    @State private var voteOverride: [String: Bool] = [:]
    @State private var votingKey: String?

    private var average: RestaurantStats? {
        guard !ratings.isEmpty else { return nil }
        let total = ratings.reduce(0) { $0 + $1.stars }
        return RestaurantStats(average: Double(total) / Double(ratings.count), count: ratings.count)
    }

    private var myStars: Int {
        guard let userID = model.userID else { return 0 }
        return ratings.first { $0.userID == userID }?.stars ?? 0
    }

    private var topDishes: [DishRank] {
        let ranked = DishRank.ranked(from: dishes, userID: model.userID, limit: 5, tags: marks)
        return FoodFilter.visibleDishes(ranked, diet: diet, avoiding: avoided)
    }

    private var maxVotes: Int {
        max(topDishes.map { displayedVotes($0) }.max() ?? 1, 1)
    }

    private var voteSummary: String {
        if dishes.isEmpty { return "No votes yet" }
        return dishes.count == 1 ? "1 vote" : "\(dishes.count) votes"
    }

    private var isFavorite: Bool {
        model.favorite?.placeKey == place.placeKey
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                restaurantHeroCard
                ratingCard
                topDishesSection
                newDishSection
                footerActions
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(white: 0.97).ignoresSafeArea())
        .navigationTitle(place.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .task { await reload() }
        .sheet(isPresented: $showAccount, onDismiss: { Task { await reload() } }) {
            NavigationStack {
                AccountView()
            }
        }
        .confirmationDialog("What are you reporting?", isPresented: $showReport, titleVisibility: .visible) {
            Button("Doesn't belong here") { Task { await sendReport("Doesn't belong here") } }
            Button("Offensive content") { Task { await sendReport("Offensive content") } }
            Button("Wrong information") { Task { await sendReport("Wrong information") } }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $taggingDish) { dish in
            NavigationStack {
                DishTagEditor(dishName: dish.name, diets: $draftDiets, allergens: $draftAllergens)
                    .navigationTitle("Diet and allergens")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { taggingDish = nil }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save") { Task { await saveTags(for: dish) } }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .alert("Notice", isPresented: Binding(
            get: { status != nil },
            set: { if !$0 { status = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(status ?? "")
        }
    }

    private var restaurantHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 22)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.16, green: 0.16, blue: 0.18),
                                Color(red: 0.08, green: 0.08, blue: 0.09)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(height: 140)
                    .overlay(alignment: .bottomLeading) {
                        HStack(spacing: 8) {
                            Label(place.city, systemImage: "mappin.and.ellipse")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Theme.accent, in: Capsule())
                                .foregroundStyle(.white)
                            Text(place.countryName)
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.white.opacity(0.18), in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .padding(14)
                    }

                Button {
                    haptic(.medium)
                    Task { await markFavorite() }
                } label: {
                    Image(systemName: isFavorite ? "heart.fill" : "heart")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(isFavorite ? Theme.accent : Theme.ink)
                        .frame(width: 44, height: 44)
                        .background(Color.white, in: Circle())
                        .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
                }
                .buttonStyle(.plain)
                .padding(12)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(place.name)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Theme.ink)
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "location.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                        .padding(.top, 2)
                    Text(place.address)
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                }
            }

            HStack(spacing: 10) {
                NavigationLink {
                    RouteView(place: place)
                } label: {
                    Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(white: 0.86), lineWidth: 1))
                        .foregroundStyle(Theme.ink)
                }
                .buttonStyle(.plain)

                ShareLink(
                    item: "\(place.name) — \(place.address), \(place.city)",
                    subject: Text(place.name),
                    message: Text("See the top dishes at \(place.name) in what i eat.")
                ) {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(white: 0.86), lineWidth: 1))
                        .foregroundStyle(Theme.ink)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 22))
    }

    private var ratingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Restaurant rating")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Theme.ink)
                if let average {
                    HStack(spacing: 6) {
                        Text(average.average.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US"))))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Theme.accent)
                        Text("★")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Theme.accent)
                        Text("· \(average.count) \(average.count == 1 ? "rating" : "ratings")")
                            .font(.subheadline)
                            .foregroundStyle(Theme.muted)
                    }
                } else {
                    Text("No star rating yet")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                }
            }

            Divider()

            if model.isSignedIn {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Your rating")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.ink)
                        Spacer()
                        if myStars > 0 {
                            Text("\(myStars) / 5")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                    StarRating(value: myStars, interactive: true) { star in
                        haptic(.light)
                        Task { await rate(star) }
                    }
                    Text(myStars == 0 ? "Tap the stars to rate." : "Saved. Tap the stars again to change it.")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
            } else {
                Button {
                    showAccount = true
                } label: {
                    HStack {
                        Image(systemName: "person.circle")
                        Text("Sign in to rate")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                    }
                    .padding(12)
                    .background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(Theme.ink)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
    }

    private var topDishesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: "flame.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.accent)
                Text("Top 5 dishes")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.ink)
            }
            Text("What people here say is worth ordering.")
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
            Text(voteSummary)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Theme.accent.opacity(0.12), in: Capsule())

            if topDishes.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "fork.knife.circle")
                        .font(.system(size: 48))
                        .foregroundStyle(Theme.muted.opacity(0.6))
                    Text(diet != nil || !avoided.isEmpty ? "No dish matches this filter" : "No voted dishes yet")
                        .font(.headline)
                        .foregroundStyle(Theme.ink)
                    Text(diet != nil || !avoided.isEmpty ? "Only dishes people tagged for this diet or without the avoided allergens are shown." : "Be the first to suggest the dish worth ordering.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
            } else {
                ForEach(Array(topDishes.enumerated()), id: \.element.id) { index, dish in
                    let votes = displayedVotes(dish)
                    ModernDishRow(
                        dish: dish,
                        rank: index + 1,
                        votes: votes,
                        voted: isVoted(dish),
                        relativeProgress: Double(votes) / Double(maxVotes),
                        isBusy: votingKey == DishRank.normalize(dish.name),
                        onVote: {
                            haptic(.medium)
                            Task { await toggleVote(dish) }
                        },
                        onReport: {
                            reportDishID = dish.myDishID ?? dishes.first {
                                DishRank.normalize($0.name) == DishRank.normalize(dish.name)
                            }?.id
                            showReport = true
                        },
                        onTag: {
                            guard model.isSignedIn else {
                                showAccount = true
                                return
                            }
                            draftDiets = dish.diets
                            draftAllergens = dish.allergens
                            taggingDish = dish
                        }
                    )
                }
            }
        }
    }

    private var newDishSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Suggest a dish")
                .font(.headline.weight(.bold))
                .foregroundStyle(Theme.ink)

            if model.tier.canAddDish {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "fork.knife")
                            .foregroundStyle(Theme.accent)
                        TextField("For example, beef stew", text: $dishName)
                            .autocorrectionDisabled()
                    }
                    .padding(14)
                    .background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 14))
                    DishTagEditor(dishName: dishName.isEmpty ? "this dish" : dishName, diets: $newDiets, allergens: $newAllergens)
                    Button {
                        haptic(.medium)
                        Task { await addDish() }
                    } label: {
                        HStack(spacing: 8) {
                            if isWorking {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "plus.circle.fill")
                            }
                            Text(isWorking ? "Saving…" : "Add to the top 5")
                                .fontWeight(.bold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(isWorking || dishName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(16)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
            } else if model.isSignedIn {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "lock.fill")
                        .font(.title3)
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Suggest a new dish from level 3")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Theme.ink)
                        Text(model.tier.nextHint)
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                    }
                    Spacer()
                }
                .padding(16)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
            } else {
                Button {
                    showAccount = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "lock.fill")
                            .foregroundStyle(Theme.muted)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sign in to vote")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Theme.ink)
                            Text("You can vote once you sign in. Suggesting a new dish starts at level 3.")
                                .font(.caption)
                                .foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Theme.muted)
                    }
                    .padding(14)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var footerActions: some View {
        HStack {
            Spacer()
            Button {
                reportDishID = nil
                showReport = true
            } label: {
                Label("Report this restaurant", systemImage: "flag")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(.bottom, 24)
    }

    private func markFavorite() async {
        guard model.isSignedIn else {
            showAccount = true
            return
        }
        do {
            try await model.saveFavoriteRestaurant(place)
            status = "Saved as your favorite place."
        } catch {
            status = error.localizedDescription
        }
    }

    private func reload() async {
        do {
            guard let existing = try await Backend.restaurant(placeKey: place.placeKey) else {
                row = nil
                ratings = []
                dishes = []
                marks = [:]
                return
            }
            row = existing
            ratings = try await Backend.ratings(restaurantID: existing.id)
            try await refreshDishes(restaurantID: existing.id)
        } catch let error as BackendError {
            if case .schemaMissing = error { return }
            status = error.localizedDescription
        } catch {
            status = error.localizedDescription
        }
    }

    private func rate(_ stars: Int) async {
        isWorking = true
        defer { isWorking = false }
        do {
            let saved = try await Backend.ensureRestaurant(place)
            row = saved
            try await Backend.saveRating(restaurantID: saved.id, stars: stars)
            ratings = try await Backend.ratings(restaurantID: saved.id)
            await model.refreshTier()
        } catch {
            status = error.localizedDescription
        }
    }

    private func addDish() async {
        let name = dishName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if !model.isSignedIn {
            showAccount = true
            return
        }
        guard model.tier.canAddDish else {
            status = model.tier.nextHint
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            let saved = try await Backend.ensureRestaurant(place)
            row = saved
            try await Backend.addDish(restaurantID: saved.id, name: name)
            if !newDiets.isEmpty || !newAllergens.isEmpty {
                try await Backend.saveDishTags(
                    restaurantID: saved.id,
                    dishName: name,
                    diets: newDiets,
                    allergens: newAllergens
                )
            }
            dishName = ""
            newDiets = []
            newAllergens = []
            try await refreshDishes(restaurantID: saved.id)
            await model.refreshTier()
        } catch {
            status = error.localizedDescription
        }
    }

    private func refreshDishes(restaurantID: UUID) async throws {
        dishes = try await Backend.dishes(restaurantID: restaurantID)
        marks = await Backend.dishMarks(restaurantIDs: [restaurantID])[restaurantID] ?? [:]
    }

    private func saveTags(for dish: DishRank) async {
        isWorking = true
        defer { isWorking = false }
        do {
            let saved = try await Backend.ensureRestaurant(place)
            row = saved
            try await Backend.saveDishTags(
                restaurantID: saved.id,
                dishName: dish.name,
                diets: draftDiets,
                allergens: draftAllergens
            )
            taggingDish = nil
            try await refreshDishes(restaurantID: saved.id)
        } catch {
            status = error.localizedDescription
        }
    }

    private func isVoted(_ dish: DishRank) -> Bool {
        if let override = voteOverride[DishRank.normalize(dish.name)] {
            return override
        }
        return dish.myDishID != nil
    }

    private func displayedVotes(_ dish: DishRank) -> Int {
        let saved = dish.myDishID != nil
        let current = isVoted(dish)
        if saved == current { return dish.votes }
        return current ? dish.votes + 1 : max(0, dish.votes - 1)
    }

    private func toggleVote(_ dish: DishRank) async {
        guard model.isSignedIn else {
            showAccount = true
            return
        }
        let key = DishRank.normalize(dish.name)
        guard votingKey == nil else { return }
        let voted = isVoted(dish)
        votingKey = key
        voteOverride[key] = !voted
        defer { votingKey = nil }
        do {
            let saved = try await Backend.ensureRestaurant(place)
            row = saved
            if voted {
                let id = dish.myDishID ?? dishes.first {
                    $0.userID == model.userID && DishRank.normalize($0.name) == key
                }?.id
                if let id {
                    try await Backend.deleteDish(id: id)
                }
            } else {
                try await Backend.addDish(restaurantID: saved.id, name: dish.name)
            }
            try await refreshDishes(restaurantID: saved.id)
            voteOverride[key] = nil
            await model.refreshTier()
        } catch {
            voteOverride[key] = nil
            status = error.localizedDescription
        }
    }

    private func sendReport(_ reason: String) async {
        guard model.isSignedIn else {
            showAccount = true
            return
        }
        do {
            let saved = try await Backend.ensureRestaurant(place)
            row = saved
            try await Backend.report(restaurantID: saved.id, dishID: reportDishID, reason: reason)
            status = "Thanks, the report was sent."
        } catch {
            status = error.localizedDescription
        }
    }

    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        #if os(iOS)
        let impact = UIImpactFeedbackGenerator(style: style)
        impact.impactOccurred()
        #endif
    }
}

private struct ModernDishRow: View {
    let dish: DishRank
    let rank: Int
    let votes: Int
    let voted: Bool
    let relativeProgress: Double
    let isBusy: Bool
    let onVote: () -> Void
    let onReport: () -> Void
    let onTag: () -> Void

    private var isTopOne: Bool { rank == 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 4) {
                    if isTopOne {
                        Image(systemName: "crown.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Theme.gold)
                    }
                    Text("#\(rank)")
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(isTopOne ? Theme.accent : Theme.ink)
                }
                .frame(width: 38, height: 38)
                .background(isTopOne ? Theme.accent.opacity(0.12) : Color(white: 0.94), in: RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(dish.name)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(2)
                        if isTopOne {
                            Text("Favorite")
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Theme.accent, in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                    Text(MenuEstimate.priceText(for: dish.name) + " · estimate")
                        .font(.caption2)
                        .foregroundStyle(Theme.muted)
                    if let tagLine = dish.tagLine {
                        Text(tagLine)
                            .font(.caption2)
                            .foregroundStyle(Theme.muted)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color(white: 0.92))
                                .frame(height: 5)
                            Capsule()
                                .fill(isTopOne ? Theme.accent : Color(white: 0.4))
                                .frame(width: max(10, geo.size.width * CGFloat(relativeProgress)), height: 5)
                        }
                    }
                    .frame(height: 5)
                }

                Spacer(minLength: 4)

                Button(action: onVote) {
                    VStack(spacing: 3) {
                        Image(systemName: voted ? "arrow.up.circle.fill" : "arrow.up.circle")
                            .font(.title3.weight(.bold))
                        Text("\(votes)")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                        Text(voted ? "Voted" : "Vote")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .frame(width: 68, height: 62)
                    .foregroundStyle(voted ? Color.white : Theme.ink)
                    .background(voted ? Theme.accent : Color.white, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(voted ? Theme.accent : Color(white: 0.85), lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
            }

            HStack {
                Button(action: onTag) {
                    Label("Diet & allergens", systemImage: "leaf")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
                Spacer()
                Button(action: onReport) {
                    Label("Report dish", systemImage: "flag")
                        .font(.caption2)
                        .foregroundStyle(Theme.muted.opacity(0.8))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(isTopOne ? Theme.accent.opacity(0.3) : Color(white: 0.92), lineWidth: 1)
        )
    }
}



private struct DishTagEditor: View {
    let dishName: String
    @Binding var diets: Set<DietKind>
    @Binding var allergens: Set<Allergen>

    private let columns = [GridItem(.adaptive(minimum: 110), spacing: 8)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(dishName)
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                Text("Mark what fits. Other people use this for the diet and allergen filters. It is not a medical check.")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                Text("Diet")
                    .font(.subheadline.weight(.bold))
                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    ForEach(DietKind.allCases) { item in
                        tagChip(item.rawValue, selected: diets.contains(item)) {
                            if diets.contains(item) { diets.remove(item) } else { diets.insert(item) }
                        }
                    }
                }
                Text("Contains allergen")
                    .font(.subheadline.weight(.bold))
                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    ForEach(Allergen.allCases) { item in
                        tagChip(item.rawValue, selected: allergens.contains(item)) {
                            if allergens.contains(item) { allergens.remove(item) } else { allergens.insert(item) }
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Theme.background)
    }

    private func tagChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(selected ? Theme.accent : Color.white, in: Capsule())
                .foregroundStyle(selected ? Color.white : Theme.ink)
                .overlay(Capsule().stroke(selected ? Theme.accent : Theme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}
