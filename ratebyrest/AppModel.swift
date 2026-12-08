import Foundation
import Observation

@Observable
final class AppModel {
    var countryCode = "HU"
    var userID: UUID?
    var userEmail: String?
    var schema: SchemaState = .unknown
    var favorite: Favorite?
    var tier = TierProgress()
    var username: String?
    var firstName: String?
    var lastName: String?
    var birthDate: String?
    var friends: [FriendLink] = []
    var friendsReady = true
    private var appliedFavoriteCountry = false

    var country: Country {
        CountryCatalog.country(code: countryCode)
    }

    var isSignedIn: Bool { userID != nil }

    var profileName: String? {
        let parts = [firstName, lastName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    func refreshSession() async {
        let session = await Backend.refreshSession()
        userID = session?.id
        userEmail = session?.email
        if userID == nil {
            favorite = nil
            tier = TierProgress()
            username = nil
            firstName = nil
            lastName = nil
            birthDate = nil
            friends = []
            friendsReady = true
            return
        }
        if let stored = try? await Backend.fetchFavorite() {
            favorite = stored
            if !appliedFavoriteCountry, let code = stored.countryCodes.first, CountryCatalog.all.contains(where: { $0.code == code }) {
                countryCode = code
                appliedFavoriteCountry = true
            }
        }
        await refreshTier()
        await refreshFriends()
    }

    func refreshTier() async {
        guard isSignedIn else {
            tier = TierProgress()
            return
        }
        if let progress = try? await Backend.fetchTier() {
            tier = progress
        }
    }

    func refreshFriends() async {
        guard isSignedIn else {
            username = nil
            firstName = nil
            lastName = nil
            birthDate = nil
            friends = []
            friendsReady = true
            return
        }
        do {
            let snapshot = try await Backend.fetchFriends()
            username = snapshot.username
            firstName = snapshot.firstName
            lastName = snapshot.lastName
            birthDate = snapshot.birthDate
            friends = snapshot.links
            friendsReady = true
        } catch let error as BackendError {
            if case .schemaMissing = error {
                friendsReady = false
            }
        } catch {
            friendsReady = true
        }
    }

    func saveUsername(_ name: String) async throws {
        username = try await Backend.saveUsername(name)
    }

    func sendFriendRequest(to userID: UUID) async throws {
        try await Backend.sendFriendRequest(to: userID)
        await refreshFriends()
    }

    func acceptFriend(_ id: UUID) async throws {
        try await Backend.acceptFriend(id)
        await refreshFriends()
    }

    func removeFriend(_ id: UUID) async throws {
        try await Backend.removeFriend(id)
        await refreshFriends()
    }

    func toggleFavoriteCountry(_ code: String) async throws {
        favorite = try await Backend.toggleFavoriteCountry(code, keeping: favorite, limit: tier.maxFavoriteCountries)
        appliedFavoriteCountry = true
        await refreshTier()
    }

    func saveFavoriteRestaurant(_ place: RestaurantPlace) async throws {
        favorite = try await Backend.saveFavoriteRestaurant(place, keeping: favorite)
    }

    func refreshSchema() async {
        schema = await Backend.pingSchema()
    }
}
