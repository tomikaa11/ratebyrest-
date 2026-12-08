import Auth
import Foundation
import PostgREST
import Supabase

enum SchemaState: Equatable {
    case unknown
    case ready
    case missing
}

enum BackendError: LocalizedError {
    case notSignedIn
    case schemaMissing
    case message(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            "Sign in on the Account tab to rate."
        case .schemaMissing:
            "The Supabase tables are still missing. Run supabase/schema.sql in the SQL Editor."
        case .message(let text):
            text
        }
    }
}

enum SupabaseConfig {
    static let url = URL(string: "https://tmwihyxxajrhoxzfddoz.supabase.co")!
    static let publishableKey = "sb_publishable_wg2ToPzfempenD-OLbDfyA_BzhuCj-3"
}

enum Backend {
    static let client = SupabaseClient(
        supabaseURL: SupabaseConfig.url,
        supabaseKey: SupabaseConfig.publishableKey
    )

    static func refreshSession() async -> (id: UUID, email: String?)? {
        do {
            let session = try await client.auth.session
            return (session.user.id, session.user.email)
        } catch {
            return nil
        }
    }

    static func signIn(email: String, password: String) async throws {
        _ = try await client.auth.signIn(email: email, password: password)
    }

    /// Igaz, ha a fiók azonnal használható. Hamis, ha előbb meg kell erősíteni az e-mailt.
    static func signUp(
        email: String,
        password: String,
        username rawUsername: String,
        firstName rawFirstName: String,
        lastName rawLastName: String,
        birthDate: Date
    ) async throws -> Bool {
        guard let username = normalizedUsername(rawUsername) else {
            throw BackendError.message("Use 3–20 letters, numbers, or underscores.")
        }
        guard let firstName = normalizedPersonName(rawFirstName) else {
            throw BackendError.message("Enter your first name.")
        }
        guard let lastName = normalizedPersonName(rawLastName) else {
            throw BackendError.message("Enter your last name.")
        }
        guard let birthISO = birthDateISO(birthDate) else {
            throw BackendError.message("Enter a valid date of birth.")
        }

        let response: AuthResponse
        do {
            response = try await client.auth.signUp(
                email: email,
                password: password,
                data: [
                    "username": .string(username),
                    "first_name": .string(firstName),
                    "last_name": .string(lastName),
                    "birth_date": .string(birthISO)
                ]
            )
        } catch {
            throw friendlySignUp(error)
        }

        guard let session = response.session else { return false }
        do {
            try await upsertRegistration(
                userID: session.user.id,
                username: username,
                firstName: firstName,
                lastName: lastName,
                birthDate: birthISO
            )
        } catch {
            let existing = try? await fetchOwnProfile(userID: session.user.id)
            if existing?.username == username {
                return true
            }
            try? await client.auth.signOut()
            throw error
        }
        return true
    }

    static func signOut() async throws {
        try await client.auth.signOut()
    }

    static func deleteAccount() async throws {
        do {
            try await client.rpc("delete_own_account").execute()
        } catch {
            throw map(error)
        }
        try await client.auth.signOut()
    }

    static func pingSchema() async -> SchemaState {
        do {
            let _: [FavoriteCountryRow] = try await client
                .from("favorite_countries")
                .select("country_code")
                .limit(1)
                .execute()
                .value
            return .ready
        } catch {
            return isMissingSchema(error) ? .missing : .unknown
        }
    }

    static func fetchFavorite() async throws -> Favorite? {
        guard let userID = await refreshSession()?.id else { return nil }
        do {
            let rows: [FavoriteRow] = try await client
                .from("favorites")
                .select()
                .eq("user_id", value: userID.uuidString)
                .limit(1)
                .execute()
                .value
            let countries: [FavoriteCountryRow] = try await client
                .from("favorite_countries")
                .select("country_code")
                .eq("user_id", value: userID.uuidString)
                .order("created_at")
                .execute()
                .value
            var favorite = rows.first?.favorite ?? Favorite()
            var codes = countries.map(\.countryCode)
            if codes.isEmpty, let legacy = rows.first?.countryCode, !legacy.isEmpty {
                let payload = FavoriteCountryWrite(userID: userID, countryCode: legacy)
                _ = try? await client
                    .from("favorite_countries")
                    .insert(payload)
                    .execute()
                codes = [legacy]
            }
            favorite.countryCodes = codes
            if rows.first == nil && codes.isEmpty {
                return nil
            }
            return favorite
        } catch {
            throw map(error)
        }
    }

    static func fetchTier() async throws -> TierProgress {
        guard let userID = await refreshSession()?.id else { return TierProgress() }
        do {
            let ratings: [StarRow] = try await client
                .from("ratings")
                .select("stars")
                .eq("user_id", value: userID.uuidString)
                .execute()
                .value
            let countries: [FavoriteCountryRow] = try await client
                .from("favorite_countries")
                .select("country_code")
                .eq("user_id", value: userID.uuidString)
                .execute()
                .value
            return TierProgress(
                ratingCount: ratings.count,
                goodRatingCount: ratings.filter { $0.stars >= 4 }.count,
                favoriteCountryCount: countries.count
            )
        } catch {
            throw map(error)
        }
    }

    static func toggleFavoriteCountry(_ code: String, keeping current: Favorite?, limit: Int) async throws -> Favorite {
        guard let userID = await refreshSession()?.id else {
            throw BackendError.notSignedIn
        }
        var next = current ?? Favorite()
        do {
            if next.countryCodes.contains(code) {
                try await client
                    .from("favorite_countries")
                    .delete()
                    .eq("user_id", value: userID.uuidString)
                    .eq("country_code", value: code)
                    .execute()
                next.countryCodes.removeAll { $0 == code }
            } else {
                guard next.countryCodes.count < limit else {
                    throw BackendError.message("At this level you can save at most \(limit) favorite countries.")
                }
                let payload = FavoriteCountryWrite(userID: userID, countryCode: code)
                try await client
                    .from("favorite_countries")
                    .insert(payload)
                    .execute()
                next.countryCodes.append(code)
            }
        } catch {
            throw map(error)
        }
        return next
    }

    static func saveFavoriteRestaurant(_ place: RestaurantPlace, keeping current: Favorite?) async throws -> Favorite {
        var next = current ?? Favorite()
        next.countryCode = place.countryCode
        next.placeKey = place.placeKey
        next.name = place.name
        next.city = place.city
        next.countryName = place.countryName
        next.address = place.address
        next.latitude = place.latitude
        next.longitude = place.longitude
        try await upsert(next)
        return next
    }

    static func places(city: String, countryCode: String) async throws -> [RestaurantPlace] {
        do {
            let rows: [RestaurantRow] = try await client
                .from("restaurants")
                .select()
                .eq("city", value: city)
                .eq("country_code", value: countryCode)
                .execute()
                .value
            return rows.map { row in
                RestaurantPlace(
                    placeKey: row.placeKey,
                    name: row.name,
                    address: row.address,
                    city: row.city,
                    countryCode: row.countryCode,
                    countryName: row.countryName,
                    latitude: row.latitude,
                    longitude: row.longitude,
                    cuisine: row.cuisine
                )
            }
        } catch {
            throw map(error)
        }
    }

    private static func upsert(_ favorite: Favorite) async throws {
        guard let userID = await refreshSession()?.id else {
            throw BackendError.notSignedIn
        }
        let payload = FavoriteWrite(userID: userID, favorite: favorite)
        do {
            try await client
                .from("favorites")
                .upsert(payload, onConflict: "user_id", returning: .minimal)
                .execute()
        } catch {
            throw map(error)
        }
    }

    static func restaurant(placeKey: String) async throws -> RestaurantRow? {
        do {
            let rows: [RestaurantRow] = try await client
                .from("restaurants")
                .select()
                .eq("place_key", value: placeKey)
                .limit(1)
                .execute()
                .value
            return rows.first
        } catch {
            throw map(error)
        }
    }

    static func ensureRestaurant(_ place: RestaurantPlace) async throws -> RestaurantRow {
        guard let userID = await refreshSession()?.id else {
            throw BackendError.notSignedIn
        }
        _ = userID
        if let existing = try await restaurant(placeKey: place.placeKey) {
            return existing
        }
        let payload = RestaurantInsert(
            placeKey: place.placeKey,
            name: place.name,
            city: place.city,
            countryCode: place.countryCode,
            countryName: place.countryName,
            address: place.address,
            latitude: place.latitude,
            longitude: place.longitude,
            cuisine: place.cuisine ?? "General"
        )
        do {
            let created: [RestaurantRow] = try await client
                .from("restaurants")
                .insert(payload)
                .select()
                .execute()
                .value
            if let row = created.first {
                return row
            }
        } catch {
            if let existing = try? await restaurant(placeKey: place.placeKey) {
                return existing
            }
            throw map(error)
        }
        throw BackendError.message("The restaurant could not be saved.")
    }

    static func ratings(restaurantID: UUID) async throws -> [RatingRow] {
        do {
            let rows: [RatingRow] = try await client
                .from("ratings")
                .select()
                .eq("restaurant_id", value: restaurantID.uuidString)
                .execute()
                .value
            return rows
        } catch {
            throw map(error)
        }
    }

    static func dishes(restaurantID: UUID) async throws -> [DishRow] {
        do {
            let rows: [DishRow] = try await client
                .from("dishes")
                .select()
                .eq("restaurant_id", value: restaurantID.uuidString)
                .execute()
                .value
            return rows
        } catch {
            throw map(error)
        }
    }

    static func saveRating(restaurantID: UUID, stars: Int) async throws {
        guard let userID = await refreshSession()?.id else {
            throw BackendError.notSignedIn
        }
        let payload = RatingInsert(restaurantID: restaurantID, userID: userID, stars: stars)
        do {
            try await client
                .from("ratings")
                .upsert(payload, onConflict: "restaurant_id,user_id", returning: .minimal)
                .execute()
        } catch {
            throw map(error)
        }
    }

    static func addDish(restaurantID: UUID, name: String) async throws {
        guard let userID = await refreshSession()?.id else {
            throw BackendError.notSignedIn
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 80 else {
            throw BackendError.message("A dish name must be 1–80 characters.")
        }
        let payload = DishInsert(restaurantID: restaurantID, userID: userID, name: trimmed)
        do {
            try await client
                .from("dishes")
                .insert(payload, returning: .minimal)
                .execute()
        } catch {
            let text = String(describing: error).lowercased()
            if text.contains("duplicate") || text.contains("23505") || text.contains("dishes_one_vote") {
                throw BackendError.message("You already added this dish.")
            }
            throw map(error)
        }
    }

    static func deleteDish(id: UUID) async throws {
        guard let userID = await refreshSession()?.id else {
            throw BackendError.notSignedIn
        }
        do {
            try await client
                .from("dishes")
                .delete(returning: .minimal)
                .eq("id", value: id.uuidString)
                .eq("user_id", value: userID.uuidString)
                .execute()
        } catch {
            throw map(error)
        }
    }

    struct FriendSnapshot: Sendable {
        var username: String?
        var firstName: String?
        var lastName: String?
        var birthDate: String?
        var links: [FriendLink]
    }

    static func normalizedUsername(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard (3...20).contains(value.count) else { return nil }
        let allowed = value.allSatisfy { character in
            character.isASCII && (character.isLetter || character.isNumber || character == "_")
        }
        return allowed ? value : nil
    }

    static func normalizedPersonName(_ raw: String) -> String? {
        let value = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard (1...40).contains(value.count), let first = value.first, first.isLetter else { return nil }
        let allowed = value.allSatisfy { character in
            character.isLetter || character == " " || character == "-" || character == "'" || character == "’"
        }
        return allowed ? value : nil
    }

    static func birthDateISO(_ date: Date) -> String? {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        guard isValidBirthDate(year: year, month: month, day: day) else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func fetchFriends() async throws -> FriendSnapshot {
        guard let userID = await refreshSession()?.id else {
            throw BackendError.notSignedIn
        }
        do {
            var own = try await fetchOwnProfile(userID: userID)
            if own == nil, let pending = await registrationFromMetadata(userID: userID) {
                try? await upsertRegistration(
                    userID: userID,
                    username: pending.username,
                    firstName: pending.firstName,
                    lastName: pending.lastName,
                    birthDate: pending.birthDate
                )
                own = try? await fetchOwnProfile(userID: userID)
            }
            let rows: [FriendshipRow] = try await client
                .from("friendships")
                .select("id, requester_id, addressee_id, status")
                .or("requester_id.eq.\(userID.uuidString),addressee_id.eq.\(userID.uuidString)")
                .execute()
                .value
            let otherIDs = rows.map { $0.requesterID == userID ? $0.addresseeID : $0.requesterID }
            var names: [UUID: String] = [:]
            if !otherIDs.isEmpty {
                let profiles: [ProfileRow] = try await client
                    .from("profiles")
                    .select("user_id, username")
                    .in("user_id", values: otherIDs.map(\.uuidString))
                    .execute()
                    .value
                for profile in profiles {
                    names[profile.userID] = profile.username
                }
            }
            let links = rows.compactMap { row -> FriendLink? in
                guard let status = FriendLinkStatus(rawValue: row.status) else { return nil }
                let otherID = row.requesterID == userID ? row.addresseeID : row.requesterID
                return FriendLink(
                    id: row.id,
                    userID: otherID,
                    username: names[otherID] ?? "friend",
                    status: status,
                    incoming: row.addresseeID == userID && status == .pending
                )
            }
            .sorted { lhs, rhs in
                if lhs.incoming != rhs.incoming { return lhs.incoming && !rhs.incoming }
                if lhs.status != rhs.status { return lhs.status == .accepted }
                return lhs.username.localizedStandardCompare(rhs.username) == .orderedAscending
            }
            return FriendSnapshot(
                username: own?.username,
                firstName: own?.firstName,
                lastName: own?.lastName,
                birthDate: own?.birthDate,
                links: links
            )
        } catch {
            throw map(error)
        }
    }

    static func saveUsername(_ raw: String) async throws -> String {
        guard let userID = await refreshSession()?.id else {
            throw BackendError.notSignedIn
        }
        guard let username = normalizedUsername(raw) else {
            throw BackendError.message("Use 3–20 letters, numbers, or underscores.")
        }
        let payload = ProfileWrite(userID: userID, username: username)
        do {
            try await client
                .from("profiles")
                .upsert(payload, onConflict: "user_id", returning: .minimal)
                .execute()
            return username
        } catch {
            let text = String(describing: error).lowercased()
            if text.contains("duplicate") || text.contains("23505") || text.contains("profiles_username") {
                throw BackendError.message("That username is already taken.")
            }
            throw map(error)
        }
    }

    static func searchFriend(username raw: String) async throws -> FriendProfile? {
        guard await refreshSession()?.id != nil else {
            throw BackendError.notSignedIn
        }
        guard let username = normalizedUsername(raw) else {
            throw BackendError.message("Use 3–20 letters, numbers, or underscores.")
        }
        do {
            let rows: [ProfileRow] = try await client
                .rpc("search_friend", params: FriendSearch(handle: username))
                .execute()
                .value
            guard let row = rows.first else { return nil }
            return FriendProfile(userID: row.userID, username: row.username)
        } catch {
            throw map(error)
        }
    }

    static func sendFriendRequest(to addresseeID: UUID) async throws {
        guard let userID = await refreshSession()?.id else {
            throw BackendError.notSignedIn
        }
        guard userID != addresseeID else {
            throw BackendError.message("You can't add yourself.")
        }
        let payload = FriendshipInsert(requesterID: userID, addresseeID: addresseeID, status: "pending")
        do {
            try await client
                .from("friendships")
                .insert(payload, returning: .minimal)
                .execute()
        } catch {
            let text = String(describing: error).lowercased()
            if text.contains("duplicate") || text.contains("23505") || text.contains("friendships") {
                throw BackendError.message("You already have a request with this person.")
            }
            throw map(error)
        }
    }

    static func acceptFriend(_ id: UUID) async throws {
        guard let userID = await refreshSession()?.id else {
            throw BackendError.notSignedIn
        }
        do {
            try await client
                .from("friendships")
                .update(FriendshipStatusWrite(status: "accepted"))
                .eq("id", value: id.uuidString)
                .eq("addressee_id", value: userID.uuidString)
                .execute()
        } catch {
            throw map(error)
        }
    }

    static func removeFriend(_ id: UUID) async throws {
        guard await refreshSession()?.id != nil else {
            throw BackendError.notSignedIn
        }
        do {
            try await client
                .from("friendships")
                .delete(returning: .minimal)
                .eq("id", value: id.uuidString)
                .execute()
        } catch {
            throw map(error)
        }
    }

    static func report(restaurantID: UUID, dishID: UUID?, reason: String) async throws {
        guard let userID = await refreshSession()?.id else {
            throw BackendError.notSignedIn
        }
        let payload = ReportInsert(
            userID: userID,
            restaurantID: restaurantID,
            dishID: dishID,
            reason: reason
        )
        do {
            try await client
                .from("reports")
                .insert(payload, returning: .minimal)
                .execute()
        } catch {
            throw map(error)
        }
    }

    static func stats(for places: [RestaurantPlace]) async -> [String: RestaurantStats] {
        guard !places.isEmpty else { return [:] }
        do {
            let restaurants = try await savedRestaurants(matching: places)
            guard !restaurants.isEmpty else { return [:] }
            let ids = restaurants.map(\.id.uuidString)
            let ratings: [RatingRow] = try await client
                .from("ratings")
                .select()
                .in("restaurant_id", values: ids)
                .execute()
                .value
            var byRestaurant: [UUID: [Int]] = [:]
            for rating in ratings {
                byRestaurant[rating.restaurantID, default: []].append(rating.stars)
            }
            var result: [String: RestaurantStats] = [:]
            for restaurant in restaurants {
                let stars = byRestaurant[restaurant.id] ?? []
                guard !stars.isEmpty else { continue }
                let total = stars.reduce(0, +)
                result[restaurant.placeKey] = RestaurantStats(
                    average: Double(total) / Double(stars.count),
                    count: stars.count
                )
            }
            return result
        } catch {
            return [:]
        }
    }


    static func dishMarks(restaurantIDs: [UUID]) async -> [UUID: [String: DishMarks]] {
        guard !restaurantIDs.isEmpty else { return [:] }
        do {
            let rows: [DishTagRow] = try await client
                .from("dish_tags")
                .select("restaurant_id, dish_name, diets, allergens")
                .in("restaurant_id", values: restaurantIDs.map(\.uuidString))
                .execute()
                .value
            var result: [UUID: [String: DishMarks]] = [:]
            for row in rows {
                let key = DishRank.normalize(row.dishName)
                guard !key.isEmpty else { continue }
                var marks = result[row.restaurantID]?[key] ?? DishMarks()
                marks.tagged = true
                marks.diets.formUnion(row.diets.compactMap(DietKind.init(storageKey:)))
                marks.allergens.formUnion(row.allergens.compactMap(Allergen.init(storageKey:)))
                var byName = result[row.restaurantID] ?? [:]
                byName[key] = marks
                result[row.restaurantID] = byName
            }
            return result
        } catch {
            return [:]
        }
    }

    static func saveDishTags(
        restaurantID: UUID,
        dishName: String,
        diets: Set<DietKind>,
        allergens: Set<Allergen>
    ) async throws {
        guard let userID = await refreshSession()?.id else {
            throw BackendError.notSignedIn
        }
        let key = DishRank.normalize(dishName)
        guard !key.isEmpty, key.count <= 80 else {
            throw BackendError.message("A dish name must be 1–80 characters.")
        }
        let payload = DishTagWrite(
            restaurantID: restaurantID,
            userID: userID,
            dishName: key,
            diets: diets.map(\.storageKey).sorted(),
            allergens: allergens.map(\.storageKey).sorted()
        )
        do {
            try await client
                .from("dish_tags")
                .upsert(payload, onConflict: "restaurant_id,user_id,dish_name", returning: .minimal)
                .execute()
        } catch {
            throw map(error)
        }
    }

    static func dishPreviews(for places: [RestaurantPlace]) async -> [String: [DishRank]] {
        guard !places.isEmpty else { return [:] }
        do {
            let restaurants = try await savedRestaurants(matching: places)
            guard !restaurants.isEmpty else { return [:] }
            let ids = restaurants.map(\.id.uuidString)
            let dishes: [DishRow] = try await client
                .from("dishes")
                .select()
                .in("restaurant_id", values: ids)
                .execute()
                .value
            let userID = await refreshSession()?.id
            let tagMap = await dishMarks(restaurantIDs: restaurants.map(\.id))
            var byRestaurant: [UUID: [DishRow]] = [:]
            for dish in dishes {
                byRestaurant[dish.restaurantID, default: []].append(dish)
            }
            var result: [String: [DishRank]] = [:]
            for restaurant in restaurants {
                let ranked = DishRank.ranked(
                    from: byRestaurant[restaurant.id] ?? [],
                    userID: userID,
                    limit: 3,
                    tags: tagMap[restaurant.id] ?? [:]
                )
                if !ranked.isEmpty {
                    result[restaurant.placeKey] = ranked
                }
            }
            return result
        } catch {
            return [:]
        }
    }

    /// City lists can hold hundreds of OpenStreetMap places. Ratings live on the few
    /// rows already saved, so this reads that city instead of sending every place key.
    private static func savedRestaurants(matching places: [RestaurantPlace]) async throws -> [RestaurantRow] {
        guard let first = places.first else { return [] }
        let sameCity = places.allSatisfy { $0.city == first.city && $0.countryCode == first.countryCode }
        let rows: [RestaurantRow]
        if sameCity {
            rows = try await client
                .from("restaurants")
                .select()
                .eq("city", value: first.city)
                .eq("country_code", value: first.countryCode)
                .limit(1000)
                .execute()
                .value
        } else {
            rows = try await client
                .from("restaurants")
                .select()
                .in("place_key", values: places.map(\.placeKey))
                .execute()
                .value
        }
        let keys = Set(places.map(\.placeKey))
        return rows.filter { keys.contains($0.placeKey) }
    }

    private static func map(_ error: Error) -> Error {
        if isMissingSchema(error) {
            return BackendError.schemaMissing
        }
        return error
    }

    private static func isMissingSchema(_ error: Error) -> Bool {
        let text = String(describing: error).lowercased()
        return text.contains("pgrst205")
            || text.contains("schema cache")
            || text.contains("could not find the table")
            || text.contains("does not exist")
    }

    private static func isMissingColumn(_ error: Error) -> Bool {
        let text = String(describing: error).lowercased()
        let mentionsColumn = text.contains("column")
        return text.contains("pgrst204")
            || (mentionsColumn && text.contains("does not exist"))
            || (mentionsColumn && text.contains("schema cache"))
            || (mentionsColumn && text.contains("could not find"))
    }

    private static func isValidBirthDate(year: Int, month: Int, day: Int) -> Bool {
        let calendar = Calendar.current
        var parts = DateComponents()
        parts.year = year
        parts.month = month
        parts.day = day
        guard let date = calendar.date(from: parts) else { return false }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        guard back.year == year, back.month == month, back.day == day else { return false }
        let todayParts = calendar.dateComponents([.year, .month, .day], from: Date())
        guard let today = calendar.date(from: todayParts), date < today else { return false }
        guard let oldest = calendar.date(byAdding: .year, value: -120, to: today) else { return false }
        return date >= oldest
    }

    private static func isValidBirthISO(_ iso: String) -> Bool {
        let pieces = iso.split(separator: "-")
        guard pieces.count == 3,
              pieces[0].count == 4,
              let year = Int(pieces[0]),
              let month = Int(pieces[1]),
              let day = Int(pieces[2]) else { return false }
        return isValidBirthDate(year: year, month: month, day: day)
    }

    private static func fetchOwnProfile(userID: UUID) async throws -> ProfileRow? {
        do {
            let rows: [ProfileRow] = try await client
                .from("profiles")
                .select("user_id, username, first_name, last_name, birth_date")
                .eq("user_id", value: userID.uuidString)
                .limit(1)
                .execute()
                .value
            return rows.first
        } catch {
            guard isMissingColumn(error) else { throw error }
            let rows: [ProfileRow] = try await client
                .from("profiles")
                .select("user_id, username")
                .eq("user_id", value: userID.uuidString)
                .limit(1)
                .execute()
                .value
            return rows.first
        }
    }

    private static func registrationFromMetadata(userID: UUID) async -> (username: String, firstName: String, lastName: String, birthDate: String)? {
        guard let session = try? await client.auth.session, session.user.id == userID else { return nil }
        let meta = session.user.userMetadata
        guard
            let username = meta["username"]?.stringValue.flatMap(normalizedUsername),
            let firstName = meta["first_name"]?.stringValue.flatMap(normalizedPersonName),
            let lastName = meta["last_name"]?.stringValue.flatMap(normalizedPersonName),
            let birthDate = meta["birth_date"]?.stringValue,
            isValidBirthISO(birthDate)
        else { return nil }
        return (username, firstName, lastName, birthDate)
    }

    private static func upsertRegistration(
        userID: UUID,
        username: String,
        firstName: String,
        lastName: String,
        birthDate: String
    ) async throws {
        let payload = RegistrationProfileWrite(
            userID: userID,
            username: username,
            firstName: firstName,
            lastName: lastName,
            birthDate: birthDate
        )
        do {
            try await client
                .from("profiles")
                .upsert(payload, onConflict: "user_id", returning: .minimal)
                .execute()
        } catch {
            let text = String(describing: error).lowercased()
            if text.contains("duplicate") || text.contains("23505") || text.contains("profiles_username") {
                throw BackendError.message("That username is already taken.")
            }
            if isMissingColumn(error) || isMissingSchema(error) {
                throw BackendError.message("Run the latest supabase/schema.sql in the SQL Editor, then sign in.")
            }
            throw map(error)
        }
    }

    private static func friendlySignUp(_ error: Error) -> Error {
        if error is BackendError { return error }
        let text = (String(describing: error) + " " + error.localizedDescription).lowercased()
        if text.contains("already registered") || text.contains("user already") {
            return BackendError.message("An account with this email already exists. Sign in instead.")
        }
        if text.contains("username is already taken") || text.contains("profiles_username") {
            return BackendError.message("That username is already taken.")
        }
        if text.contains("date of birth") {
            return BackendError.message("Enter a valid date of birth.")
        }
        if text.contains("first name") {
            return BackendError.message("Enter your first name.")
        }
        if text.contains("last name") {
            return BackendError.message("Enter your last name.")
        }
        if text.contains("3–20") || text.contains("3-20") {
            return BackendError.message("Use 3–20 letters, numbers, or underscores.")
        }
        return error
    }
}

private struct IdRow: Decodable, Sendable {
    let id: UUID
}

private struct StarRow: Decodable, Sendable {
    let stars: Int
}

private struct FavoriteCountryRow: Decodable, Sendable {
    let countryCode: String

    enum CodingKeys: String, CodingKey {
        case countryCode = "country_code"
    }
}

private struct FavoriteCountryWrite: Encodable, Sendable {
    let userID: UUID
    let countryCode: String

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case countryCode = "country_code"
    }
}

private struct FavoriteRow: Decodable, Sendable {
    let userID: UUID
    let countryCode: String?
    let placeKey: String?
    let name: String?
    let city: String?
    let countryName: String?
    let address: String?
    let latitude: Double?
    let longitude: Double?

    var favorite: Favorite {
        Favorite(
            placeKey: placeKey,
            name: name,
            city: city,
            countryName: countryName,
            address: address,
            latitude: latitude,
            longitude: longitude,
            countryCode: countryCode
        )
    }

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case countryCode = "country_code"
        case placeKey = "place_key"
        case name
        case city
        case countryName = "country_name"
        case address
        case latitude
        case longitude
    }
}

private struct FavoriteWrite: Encodable, Sendable {
    let userID: UUID
    let countryCode: String?
    let placeKey: String?
    let name: String?
    let city: String?
    let countryName: String?
    let address: String?
    let latitude: Double?
    let longitude: Double?

    init(userID: UUID, favorite: Favorite) {
        self.userID = userID
        countryCode = favorite.countryCode
        placeKey = favorite.placeKey
        name = favorite.name
        city = favorite.city
        countryName = favorite.countryName
        address = favorite.address
        latitude = favorite.latitude
        longitude = favorite.longitude
    }

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case countryCode = "country_code"
        case placeKey = "place_key"
        case name
        case city
        case countryName = "country_name"
        case address
        case latitude
        case longitude
    }
}

private struct RestaurantInsert: Encodable, Sendable {
    let placeKey: String
    let name: String
    let city: String
    let countryCode: String
    let countryName: String
    let address: String
    let latitude: Double
    let longitude: Double
    let cuisine: String?

    enum CodingKeys: String, CodingKey {
        case placeKey = "place_key"
        case name
        case city
        case countryCode = "country_code"
        case countryName = "country_name"
        case address
        case latitude
        case longitude
        case cuisine
    }
}

private struct RatingInsert: Encodable, Sendable {
    let restaurantID: UUID
    let userID: UUID
    let stars: Int

    enum CodingKeys: String, CodingKey {
        case restaurantID = "restaurant_id"
        case userID = "user_id"
        case stars
    }
}

private struct DishInsert: Encodable, Sendable {
    let restaurantID: UUID
    let userID: UUID
    let name: String

    enum CodingKeys: String, CodingKey {
        case restaurantID = "restaurant_id"
        case userID = "user_id"
        case name
    }
}

private struct ProfileRow: Decodable, Sendable {
    let userID: UUID
    let username: String
    let firstName: String?
    let lastName: String?
    let birthDate: String?

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case username
        case firstName = "first_name"
        case lastName = "last_name"
        case birthDate = "birth_date"
    }
}

private struct RegistrationProfileWrite: Encodable, Sendable {
    let userID: UUID
    let username: String
    let firstName: String
    let lastName: String
    let birthDate: String

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case username
        case firstName = "first_name"
        case lastName = "last_name"
        case birthDate = "birth_date"
    }
}

private struct ProfileWrite: Encodable, Sendable {
    let userID: UUID
    let username: String

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case username
    }
}

private struct FriendSearch: Encodable, Sendable {
    let handle: String
}

private struct FriendshipRow: Decodable, Sendable {
    let id: UUID
    let requesterID: UUID
    let addresseeID: UUID
    let status: String

    enum CodingKeys: String, CodingKey {
        case id
        case requesterID = "requester_id"
        case addresseeID = "addressee_id"
        case status
    }
}

private struct FriendshipInsert: Encodable, Sendable {
    let requesterID: UUID
    let addresseeID: UUID
    let status: String

    enum CodingKeys: String, CodingKey {
        case requesterID = "requester_id"
        case addresseeID = "addressee_id"
        case status
    }
}

private struct FriendshipStatusWrite: Encodable, Sendable {
    let status: String
}


private struct DishTagRow: Decodable, Sendable {
    let restaurantID: UUID
    let dishName: String
    let diets: [String]
    let allergens: [String]

    enum CodingKeys: String, CodingKey {
        case restaurantID = "restaurant_id"
        case dishName = "dish_name"
        case diets
        case allergens
    }
}

private struct DishTagWrite: Encodable, Sendable {
    let restaurantID: UUID
    let userID: UUID
    let dishName: String
    let diets: [String]
    let allergens: [String]

    enum CodingKeys: String, CodingKey {
        case restaurantID = "restaurant_id"
        case userID = "user_id"
        case dishName = "dish_name"
        case diets
        case allergens
    }
}

private struct ReportInsert: Encodable, Sendable {
    let userID: UUID
    let restaurantID: UUID
    let dishID: UUID?
    let reason: String

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case restaurantID = "restaurant_id"
        case dishID = "dish_id"
        case reason
    }
}
