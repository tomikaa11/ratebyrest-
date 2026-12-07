import CoreLocation
import Foundation
import MapKit

enum RestaurantSearch {
    static func search(
        city: City,
        countryName: String,
        category: CuisineCategory = .all
    ) async throws -> [RestaurantPlace] {
        _ = category
        if PlaceCoverage.isEurope(city.countryCode) {
            do {
                let places = try await OSMRestaurantSearch.search(city: city, countryName: countryName)
                if !places.isEmpty {
                    return places
                }
            } catch {
                return try await mapKitRestaurants(city: city, countryName: countryName)
            }
        }
        return try await mapKitRestaurants(city: city, countryName: countryName)
    }

    /// Keeps previously saved real places, and drops names somebody typed in by hand.
    static func merge(found: [RestaurantPlace], saved: [RestaurantPlace]) -> [RestaurantPlace] {
        var merged = found
        let keys = Set(found.map(\.placeKey))
        for place in saved where !keys.contains(place.placeKey) && !place.placeKey.hasPrefix("manual|") {
            merged.append(place)
        }
        return merged
    }

    static func lookup(query: String, city: City, countryName: String) async throws -> [RestaurantPlace] {
        if PlaceCoverage.isEurope(city.countryCode) {
            return try await OSMRestaurantSearch.lookup(query: query, city: city, countryName: countryName)
        }
        return try await mapKitLookup(query: query, city: city, countryName: countryName)
    }

    private static func mapKitRestaurants(city: City, countryName: String) async throws -> [RestaurantPlace] {
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: city.latitude, longitude: city.longitude),
            latitudinalMeters: 22_000,
            longitudinalMeters: 22_000
        )
        let items = try await mapItems(query: "restaurant", region: region)
        return places(from: items, city: city, countryName: countryName)
    }

    private static func mapKitLookup(query: String, city: City, countryName: String) async throws -> [RestaurantPlace] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return [] }
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: city.latitude, longitude: city.longitude),
            latitudinalMeters: 16_000,
            longitudinalMeters: 16_000
        )
        let items = try await mapItems(query: trimmed, region: region)
        return places(from: items, city: city, countryName: countryName)
    }

    private static func mapItems(query: String, region: MKCoordinateRegion) async throws -> [MKMapItem] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = region
        request.resultTypes = .pointOfInterest
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.restaurant])
        let response = try await MKLocalSearch(request: request).start()
        return response.mapItems
    }

    private static func places(from items: [MKMapItem], city: City, countryName: String) -> [RestaurantPlace] {
        var seen = Set<String>()
        var places: [RestaurantPlace] = []
        for item in items {
            let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !name.isEmpty else { continue }
            let coordinate = item.location.coordinate
            let key = RestaurantPlace.makeKey(
                name: name,
                latitude: coordinate.latitude,
                longitude: coordinate.longitude
            )
            guard seen.insert(key).inserted else { continue }
            let address = item.address?.shortAddress
                ?? item.addressRepresentations?.fullAddress(includingRegion: false, singleLine: true)
                ?? city.name
            places.append(
                RestaurantPlace(
                    placeKey: key,
                    name: name,
                    address: address,
                    city: city.name,
                    countryCode: city.countryCode,
                    countryName: countryName,
                    latitude: coordinate.latitude,
                    longitude: coordinate.longitude
                )
            )
        }
        return places.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
