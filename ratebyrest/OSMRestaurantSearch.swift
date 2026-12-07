import CoreLocation
import Foundation

/// European restaurant lists come from OpenStreetMap, via the public Overpass API.
/// Only places tagged as a restaurant or fast-food outlet are kept.
enum PlaceCoverage {
    static let europe: Set<String> = [
        "HU", "AT", "DE", "SK", "CZ", "PL", "RO", "HR", "SI", "RS",
        "FR", "IT", "ES", "PT", "GB", "IE", "NL", "BE", "CH", "GR",
        "TR", "SE", "NO", "DK", "FI",
    ]

    static func isEurope(_ countryCode: String) -> Bool {
        europe.contains(countryCode.uppercased())
    }
}

enum OSMRestaurantSearch {
    private static let userAgent = "RateByRestaurants/1.0 (iOS restaurant discovery)"
    private static let cacheTTL: TimeInterval = 60 * 60 * 24
    private static let resultCap = 800
    private static let endpoints = [
        URL(string: "https://overpass.openstreetmap.fr/api/interpreter")!,
        URL(string: "https://maps.mail.ru/osm/tools/overpass/api/interpreter")!,
        URL(string: "https://overpass-api.de/api/interpreter")!,
    ]
    private static let wideCities: Set<String> = [
        "Budapest", "Vienna", "Berlin", "Munich", "Hamburg", "Cologne", "Frankfurt",
        "Warsaw", "Krakow", "Prague", "Paris", "Lyon", "Marseille",
        "Rome", "Milan", "Naples", "Madrid", "Barcelona", "Lisbon",
        "London", "Manchester", "Birmingham", "Amsterdam", "Brussels",
        "Stockholm", "Copenhagen", "Athens", "Istanbul", "Bucharest",
        "Barcelona", "Vienna", "Hamburg",
    ]

    static func search(city: City, countryName: String) async throws -> [RestaurantPlace] {
        try await OSMCache.shared.places(city: city, countryName: countryName)
    }

    /// Real places in this city. Used when someone adds a restaurant that the city list missed.
    static func lookup(query: String, city: City, countryName: String) async throws -> [RestaurantPlace] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return [] }
        let delta = wideCities.contains(city.name) ? 0.14 : 0.09
        let west = city.longitude - delta
        let east = city.longitude + delta
        let south = city.latitude - delta
        let north = city.latitude + delta
        var components = URLComponents(string: "https://nominatim.openstreetmap.org/search")!
        components.queryItems = [
            URLQueryItem(name: "format", value: "jsonv2"),
            URLQueryItem(name: "limit", value: "8"),
            URLQueryItem(name: "layer", value: "poi"),
            URLQueryItem(name: "countrycodes", value: city.countryCode.lowercased()),
            URLQueryItem(name: "bounded", value: "1"),
            URLQueryItem(name: "extratags", value: "1"),
            URLQueryItem(name: "viewbox", value: "\(west),\(north),\(east),\(south)"),
            URLQueryItem(name: "q", value: "\(trimmed), \(city.name)"),
        ]
        guard let url = components.url else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw OSMError.unavailable
        }
        let items = (try? JSONDecoder().decode([NominatimPlace].self, from: data)) ?? []
        var seen = Set<String>()
        var places: [RestaurantPlace] = []
        for item in items {
            guard let place = item.place(city: city, countryName: countryName) else { continue }
            guard seen.insert(place.placeKey).inserted else { continue }
            places.append(place)
        }
        return collapseNearbyDuplicates(places.map { ($0, 0) }).map(\.place)
    }

    fileprivate static func download(city: City, countryName: String) async throws -> [RestaurantPlace] {
        let radius = wideCities.contains(city.name) ? 6_000 : 4_000
        let query = overpassQuery(latitude: city.latitude, longitude: city.longitude, radius: radius)
        var lastError: Error = OSMError.unavailable
        for endpoint in endpoints {
            do {
                let elements = try await interpret(query: query, endpoint: endpoint)
                let places = makePlaces(from: elements, city: city, countryName: countryName)
                if !places.isEmpty {
                    return places
                }
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private static func overpassQuery(latitude: Double, longitude: Double, radius: Int) -> String {
        let lat = String(format: "%.5f", latitude)
        let lon = String(format: "%.5f", longitude)
        return """
        [out:json][timeout:25];
        (
          node["amenity"="restaurant"](around:\(radius),\(lat),\(lon));
          way["amenity"="restaurant"](around:\(radius),\(lat),\(lon));
          node["amenity"="fast_food"](around:\(radius),\(lat),\(lon));
          way["amenity"="fast_food"](around:\(radius),\(lat),\(lon));
        );
        out center tags;
        """
    }

    private static func interpret(query: String, endpoint: URL) async throws -> [OverpassElement] {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 40
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "data", value: query)]
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw OSMError.unavailable
        }
        guard let parsed = try? JSONDecoder().decode(OverpassResponse.self, from: data) else {
            throw OSMError.unavailable
        }
        return parsed.elements
    }

    private static func makePlaces(
        from elements: [OverpassElement],
        city: City,
        countryName: String
    ) -> [RestaurantPlace] {
        var seen = Set<String>()
        var ranked: [(place: RestaurantPlace, meters: Double)] = []
        for element in elements {
            guard let place = element.place(city: city, countryName: countryName) else { continue }
            guard seen.insert(place.placeKey).inserted else { continue }
            let meters = distance(from: city, latitude: place.latitude, longitude: place.longitude)
            ranked.append((place, meters))
        }
        let unique = collapseNearbyDuplicates(ranked)
        return unique
            .sorted { $0.meters < $1.meters }
            .prefix(resultCap)
            .map(\.place)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Same name within 80 m is one place (a node and the building outline). A chain farther away stays.
    private static func collapseNearbyDuplicates(
        _ ranked: [(place: RestaurantPlace, meters: Double)]
    ) -> [(place: RestaurantPlace, meters: Double)] {
        let ordered = ranked.sorted { lhs, rhs in
            let leftAddress = hasStreetAddress(lhs.place)
            let rightAddress = hasStreetAddress(rhs.place)
            if leftAddress != rightAddress { return leftAddress }
            if lhs.meters != rhs.meters { return lhs.meters < rhs.meters }
            return lhs.place.placeKey < rhs.place.placeKey
        }
        var keptByName: [String: [RestaurantPlace]] = [:]
        var kept: [(place: RestaurantPlace, meters: Double)] = []
        for item in ordered {
            let name = normalizedName(item.place.name)
            var nearby = keptByName[name] ?? []
            if nearby.contains(where: { metersBetween($0, item.place) < 80 }) {
                continue
            }
            nearby.append(item.place)
            keptByName[name] = nearby
            kept.append(item)
        }
        return kept
    }

    private static func normalizedName(_ name: String) -> String {
        let folded = name
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "hu_HU"))
            .lowercased()
        let scalars = folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == " " }
        return String(String.UnicodeScalarView(scalars))
            .split(separator: " ")
            .joined(separator: " ")
    }

    private static func hasStreetAddress(_ place: RestaurantPlace) -> Bool {
        let address = place.address.trimmingCharacters(in: .whitespacesAndNewlines)
        return !address.isEmpty && address.caseInsensitiveCompare(place.city) != .orderedSame
    }

    private static func metersBetween(_ lhs: RestaurantPlace, _ rhs: RestaurantPlace) -> Double {
        let latitudeDelta = (lhs.latitude - rhs.latitude) * 111_320
        let longitudeScale = cos(lhs.latitude * .pi / 180)
        let longitudeDelta = (lhs.longitude - rhs.longitude) * 111_320 * longitudeScale
        return (latitudeDelta * latitudeDelta + longitudeDelta * longitudeDelta).squareRoot()
    }

    private static func distance(from city: City, latitude: Double, longitude: Double) -> Double {
        let latitudeDelta = (latitude - city.latitude) * 111_320
        let longitudeScale = cos(city.latitude * .pi / 180)
        let longitudeDelta = (longitude - city.longitude) * 111_320 * longitudeScale
        return (latitudeDelta * latitudeDelta + longitudeDelta * longitudeDelta).squareRoot()
    }
}

private actor OSMCache {
    static let shared = OSMCache()

    private var memory: [String: CachedRestaurants] = [:]
    private var inflight: [String: Task<[RestaurantPlace], Error>] = [:]

    func places(city: City, countryName: String) async throws -> [RestaurantPlace] {
        let key = "\(city.countryCode)|\(city.name)|v2"
        if let cached = fresh(key) {
            return cached
        }
        if let running = inflight[key] {
            return try await running.value
        }
        let task = Task<[RestaurantPlace], Error> {
            try await OSMRestaurantSearch.download(city: city, countryName: countryName)
        }
        inflight[key] = task
        do {
            let places = try await task.value
            inflight[key] = nil
            store(places, key: key)
            return places
        } catch {
            inflight[key] = nil
            throw error
        }
    }

    private func fresh(_ key: String) -> [RestaurantPlace]? {
        if let cached = memory[key], cached.isFresh {
            return cached.restaurantPlaces
        }
        guard let cached = CachedRestaurants.load(key: key), cached.isFresh else { return nil }
        memory[key] = cached
        return cached.restaurantPlaces
    }

    private func store(_ places: [RestaurantPlace], key: String) {
        let cached = CachedRestaurants(savedAt: Date(), places: places.map(CachedPlace.init))
        memory[key] = cached
        cached.write(key: key)
    }
}

private struct CachedRestaurants: Codable {
    var savedAt: Date
    var places: [CachedPlace]

    var isFresh: Bool {
        Date().timeIntervalSince(savedAt) < 60 * 60 * 24
    }

    var restaurantPlaces: [RestaurantPlace] {
        places.map(\.place)
    }

    static func load(key: String) -> CachedRestaurants? {
        guard let url = fileURL(key: key),
              let data = try? Data(contentsOf: url)
        else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CachedRestaurants.self, from: data)
    }

    func write(key: String) {
        guard let url = Self.fileURL(key: key) else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(self) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: url, options: .atomic)
    }

    private static func fileURL(key: String) -> URL? {
        guard let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let name = Data(key.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
        return folder.appendingPathComponent("osm-restaurants", isDirectory: true).appendingPathComponent(name + ".json")
    }
}

private struct CachedPlace: Codable {
    var placeKey: String
    var name: String
    var address: String
    var city: String
    var countryCode: String
    var countryName: String
    var latitude: Double
    var longitude: Double
    var cuisine: String?

    init(_ place: RestaurantPlace) {
        placeKey = place.placeKey
        name = place.name
        address = place.address
        city = place.city
        countryCode = place.countryCode
        countryName = place.countryName
        latitude = place.latitude
        longitude = place.longitude
        cuisine = place.cuisine
    }

    var place: RestaurantPlace {
        RestaurantPlace(
            placeKey: placeKey,
            name: name,
            address: address,
            city: city,
            countryCode: countryCode,
            countryName: countryName,
            latitude: latitude,
            longitude: longitude,
            cuisine: cuisine
        )
    }
}

private struct OverpassResponse: Decodable {
    var elements: [OverpassElement]
}

private struct OverpassElement: Decodable {
    var type: String
    var id: Int
    var lat: Double?
    var lon: Double?
    var center: Center?
    var tags: [String: String]?

    struct Center: Decodable {
        var lat: Double
        var lon: Double
    }

    func place(city: City, countryName: String) -> RestaurantPlace? {
        guard type == "node" || type == "way" else { return nil }
        guard let tags else { return nil }
        let amenity = tags["amenity"] ?? ""
        guard amenity == "restaurant" || amenity == "fast_food" else { return nil }
        if tags["disused"] == "yes" || tags["abandoned"] == "yes" || tags["demolished"] == "yes" {
            return nil
        }
        let name = Self.placeName(in: tags)
        guard let name else { return nil }
        guard let latitude = lat ?? center?.lat, let longitude = lon ?? center?.lon else { return nil }
        return RestaurantPlace(
            placeKey: "osm:\(type)/\(id)",
            name: name,
            address: Self.address(in: tags, fallback: city.name),
            city: city.name,
            countryCode: city.countryCode,
            countryName: countryName,
            latitude: latitude,
            longitude: longitude,
            cuisine: Self.cuisineLabel(from: tags["cuisine"])
        )
    }

    private static func placeName(in tags: [String: String]) -> String? {
        let candidates = [tags["name"], tags["name:en"], tags["name:hu"], tags["official_name"]]
        guard let raw = candidates.compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { $0.count >= 2 }) else {
            return nil
        }
        let folded = raw.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US")).lowercased()
        let generic: Set<String> = ["restaurant", "restaurante", "fast food", "fast_food", "etterem", "cafe", "café"]
        if generic.contains(folded) { return nil }
        return raw
    }

    private static func address(in tags: [String: String], fallback: String) -> String {
        let street = tags["addr:street"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let number = tags["addr:housenumber"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let line = [street, number].filter { !$0.isEmpty }.joined(separator: " ")
        return line.isEmpty ? fallback : line
    }

    static func cuisineLabel(from raw: String?) -> String? {
        let parts = (raw ?? "")
            .lowercased()
            .split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "_", with: " ") }
            .filter { !$0.isEmpty && $0 != "yes" }
        let italian: Set<String> = ["italian", "pizza", "pasta"]
        let asian: Set<String> = [
            "asian", "chinese", "japanese", "sushi", "thai", "vietnamese", "korean",
            "ramen", "indian", "wok", "noodle", "noodles",
        ]
        let american: Set<String> = ["american", "burger", "bbq", "barbecue", "steak", "diner", "tex-mex", "hamburger"]
        if parts.contains(where: italian.contains) { return "Italian" }
        if parts.contains(where: asian.contains) { return "Asian" }
        if parts.contains(where: american.contains) { return "American" }
        guard let first = parts.first else { return nil }
        return first.capitalized
    }
}

private struct NominatimPlace: Decodable {
    var osmType: String?
    var osmId: Int?
    var lat: String
    var lon: String
    var name: String?
    var displayName: String?
    var category: String?
    var type: String?
    var extratags: [String: String]?

    enum CodingKeys: String, CodingKey {
        case osmType = "osm_type"
        case osmId = "osm_id"
        case lat, lon, name
        case displayName = "display_name"
        case category, type, extratags
    }

    func place(city: City, countryName: String) -> RestaurantPlace? {
        guard category == "amenity", type == "restaurant" || type == "fast_food" else { return nil }
        guard let osmType, osmType == "node" || osmType == "way", let osmId else { return nil }
        guard let latitude = Double(lat), let longitude = Double(lon) else { return nil }
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedName = trimmedName.isEmpty
            ? displayName?.split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            : trimmedName
        guard resolvedName.count >= 2 else { return nil }
        let address = displayName?
            .split(separator: ",")
            .dropFirst()
            .prefix(2)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .joined(separator: ", ")
        return RestaurantPlace(
            placeKey: "osm:\(osmType)/\(osmId)",
            name: resolvedName,
            address: (address?.isEmpty == false ? address! : city.name),
            city: city.name,
            countryCode: city.countryCode,
            countryName: countryName,
            latitude: latitude,
            longitude: longitude,
            cuisine: OverpassElement.cuisineLabel(from: extratags?["cuisine"])
        )
    }
}

enum OSMError: LocalizedError {
    case unavailable

    var errorDescription: String? {
        "OpenStreetMap is busy right now. Try again in a moment."
    }
}
