import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

struct DecidePick: Identifiable, Sendable {
    let id: UUID
    let place: RestaurantPlace
    let dish: DishRank?
    let category: CuisineCategory

    init(id: UUID = UUID(), place: RestaurantPlace, dish: DishRank?, category: CuisineCategory) {
        self.id = id
        self.place = place
        self.dish = dish
        self.category = category
    }
}

enum DecideDraw {
    static func pick(from places: [RestaurantPlace], dishes: [String: [DishRank]], category: CuisineCategory, excluding: DecidePick?) -> DecidePick? {
        var dishPool: [(dish: DishRank, place: RestaurantPlace)] = []
        for place in places {
            for dish in dishes[place.placeKey] ?? [] where dish.votes > 0 {
                dishPool.append((dish, place))
            }
        }

        if !dishPool.isEmpty {
            let pool = dishPool.count > 1 && excluding != nil
                ? dishPool.filter { candidate in
                    guard let excluding else { return true }
                    return candidate.place.placeKey != excluding.place.placeKey || candidate.dish.name != excluding.dish?.name
                }
                : dishPool
            let chosen = pool.randomElement() ?? dishPool.randomElement()!
            return DecidePick(place: chosen.place, dish: chosen.dish, category: category)
        }

        let placePool = places.count > 1 && excluding != nil
            ? places.filter { $0.placeKey != excluding?.place.placeKey }
            : places
        guard let place = placePool.randomElement() ?? places.randomElement() else { return nil }
        return DecidePick(place: place, dish: nil, category: category)
    }

    static func tap() {
        #if os(iOS)
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.prepare()
        generator.impactOccurred()
        #endif
    }
}

struct DecideResultSheet: View {
    let pick: DecidePick
    let onSelectPlace: (RestaurantPlace) -> Void
    let onReroll: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "dice.fill")
                            .foregroundStyle(Theme.accent)
                        Text("Decide for me")
                            .font(.caption.weight(.bold))
                            .textCase(.uppercase)
                            .foregroundStyle(Theme.accent)
                        if pick.category != .all {
                            Text("•")
                                .foregroundStyle(Theme.muted)
                            Text(pick.category.rawValue)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.muted)
                        }
                    }
                    Text("Today's draw")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Theme.ink)
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color(white: 0.7))
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 16)

            ScrollView {
                VStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 14) {
                        if let dish = pick.dish {
                            HStack {
                                Label("Community pick", systemImage: "flame.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Theme.accent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Theme.accent.opacity(0.12), in: Capsule())
                                Spacer()
                                Text(dish.votes == 1 ? "1 vote" : "\(dish.votes) votes")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                            }
                            Text(dish.name)
                                .font(.title.weight(.bold))
                                .foregroundStyle(Theme.ink)
                            Text(MenuEstimate.priceText(for: dish.name) + " · estimate")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.ink)
                            Divider()
                            placeRow
                        } else {
                            HStack {
                                Label("Suggested restaurant", systemImage: "sparkles")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Theme.accent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Theme.accent.opacity(0.12), in: Capsule())
                                Spacer()
                                if let cuisine = pick.place.cuisine, !cuisine.isEmpty, cuisine != "General" {
                                    cuisineChip(cuisine)
                                }
                            }
                            Text(pick.place.name)
                                .font(.title.weight(.bold))
                                .foregroundStyle(Theme.ink)
                            Text(pick.place.address)
                                .font(.subheadline)
                                .foregroundStyle(Theme.muted)
                            Text(MenuEstimate.signatureDish(for: pick.place) + " · " + MenuEstimate.priceText(for: MenuEstimate.signatureDish(for: pick.place)) + " · estimate")
                                .font(.subheadline)
                                .foregroundStyle(Theme.ink)
                            Divider()
                            HStack(spacing: 8) {
                                Image(systemName: "info.circle")
                                    .foregroundStyle(Theme.accent)
                                Text("No dish votes here yet. Open the place and be the first to add one.")
                                    .font(.footnote)
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                    }
                    .padding(18)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.accent.opacity(0.2), lineWidth: 1.5))

                    HStack(spacing: 8) {
                        Image(systemName: "lightbulb.fill")
                            .font(.caption)
                            .foregroundStyle(Color.orange)
                        Text("Not what you wanted? Draw again below.")
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                        Spacer()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }

            VStack(spacing: 10) {
                Button {
                    onSelectPlace(pick.place)
                } label: {
                    Label("Go to the restaurant", systemImage: "arrow.right.circle.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Theme.accent, in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button(action: onReroll) {
                    Label("Draw again", systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color(white: 0.94), in: Capsule())
                        .foregroundStyle(Theme.ink)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 20)
            .background(Color.white)
        }
        .background(Theme.background)
    }

    private var placeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "fork.knife.circle.fill")
                .font(.system(size: 34))
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(pick.place.name)
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                Text(pick.place.address)
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            Spacer()
            if let cuisine = pick.place.cuisine, !cuisine.isEmpty, cuisine != "General" {
                cuisineChip(cuisine)
            }
        }
    }

    private func cuisineChip(_ cuisine: String) -> some View {
        Text(cuisine)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(white: 0.94), in: Capsule())
            .foregroundStyle(Theme.ink)
    }
}
