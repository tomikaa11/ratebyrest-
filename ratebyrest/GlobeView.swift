import SceneKit
import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct GlobeView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedCity: City?
    @State private var path = NavigationPath()
    @State private var cityPlacesCount: Int?
    @State private var cityRating: Double?
    @State private var topCityDish: (name: String, count: Int)?
    @State private var isLoadingCityInfo = false

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $path) {
            ZStack(alignment: .bottom) {
                Theme.background.ignoresSafeArea()

                VStack(spacing: 0) {
                    HStack {
                        Spacer()
                        CountryPicker(countryCode: $model.countryCode)
                            .labelsHidden()
                            .tint(Theme.ink)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.white, in: Capsule())
                            .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
                        Spacer()
                    }
                    .padding(.top, 8)

                    ZStack {
                        Circle()
                            .fill(Color(red: 0.99, green: 0.95, blue: 0.93))
                            .shadow(color: Color(red: 0.85, green: 0.55, blue: 0.5).opacity(0.25), radius: 28, y: 16)
                            .padding(.horizontal, 36)
                        GlobeRepresentable(
                            cities: model.country.cities,
                            selectedID: selectedCity?.id,
                            focusLatitude: countryFocus.latitude,
                            focusLongitude: countryFocus.longitude,
                            cameraDistance: countryFocus.distance,
                            frameKey: model.countryCode,
                            onSelect: { cityID in
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                    selectedCity = model.country.cities.first { $0.id == cityID }
                                }
                            }
                        )
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 340)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(model.country.cities) { city in
                                let isSelected = selectedCity?.id == city.id
                                Button {
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                        selectedCity = city
                                    }
                                } label: {
                                    Text(city.name)
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 8)
                                        .background(isSelected ? Theme.accent : Color.white, in: Capsule())
                                        .foregroundStyle(isSelected ? Color.white : Theme.ink)
                                        .overlay(Capsule().stroke(isSelected ? Theme.accent : Color(white: 0.88), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                    }

                    Spacer(minLength: 160)
                }

                if let selectedCity {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(selectedCity.name)
                                    .font(.title.weight(.bold))
                                    .foregroundStyle(Theme.ink)
                                Text(citySummary)
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.muted)
                            }
                            Spacer(minLength: 8)
                            if let topCityDish {
                                VStack(alignment: .leading, spacing: 4) {
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(Color(red: 0.98, green: 0.90, blue: 0.84))
                                        .frame(width: 72, height: 52)
                                        .overlay {
                                            Image(systemName: "fork.knife")
                                                .foregroundStyle(Theme.accent.opacity(0.7))
                                        }
                                    Text("CITY FAVORITE")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(Theme.accent)
                                    Text(topCityDish.name)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(Theme.ink)
                                        .lineLimit(2)
                                    Text(topCityDish.count == 1 ? "1 vote" : "\(topCityDish.count) votes")
                                        .font(.caption2)
                                        .foregroundStyle(Theme.muted)
                                }
                                .frame(width: 120, alignment: .leading)
                            }
                        }

                        Button {
                            path.append(selectedCity)
                        } label: {
                            HStack(spacing: 8) {
                                Text("\(selectedCity.name) restaurants")
                                    .font(.headline.weight(.semibold))
                                Image(systemName: "arrow.right")
                                    .font(.subheadline.weight(.bold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(Color.white)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(16)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 22))
                    .shadow(color: Color.black.opacity(0.12), radius: 16, y: -4)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: City.self) { city in
                CityRestaurantsView(city: city, path: $path)
            }
            .navigationDestination(for: RestaurantPlace.self) { place in
                RestaurantDetailView(place: place)
            }
            .navigationDestination(for: PlaceRoute.self) { route in
                RestaurantDetailView(place: route.place, diet: route.diet, avoided: route.avoided)
            }
            .onChange(of: model.countryCode) { _, _ in
                withAnimation {
                    selectedCity = nil
                    path = NavigationPath()
                }
            }
            .task(id: selectedCity?.id) {
                await loadCityPreview()
            }
        }
    }

    private func loadCityPreview() async {
        guard let city = selectedCity else {
            cityPlacesCount = nil
            cityRating = nil
            topCityDish = nil
            return
        }
        isLoadingCityInfo = true
        defer { isLoadingCityInfo = false }
        do {
            let found = try await RestaurantSearch.search(city: city, countryName: model.country.name)
            let saved = (try? await Backend.places(city: city.name, countryCode: city.countryCode)) ?? []
            var merged = found
            let keys = Set(found.map(\.placeKey))
            for place in saved where !keys.contains(place.placeKey) {
                merged.append(place)
            }
            cityPlacesCount = merged.count
            let loadedStats = await Backend.stats(for: merged)
            let rated = loadedStats.values.filter { $0.count > 0 }
            if rated.isEmpty {
                cityRating = nil
            } else {
                let votes = rated.reduce(0) { $0 + $1.count }
                let total = rated.reduce(0.0) { $0 + $1.average * Double($1.count) }
                cityRating = votes == 0 ? nil : total / Double(votes)
            }
            let previews = await Backend.dishPreviews(for: merged)
            var dishCounts: [String: Int] = [:]
            for ranks in previews.values {
                for rank in ranks where rank.votes > 0 {
                    dishCounts[rank.name, default: 0] += rank.votes
                }
            }
            if let best = dishCounts.max(by: { $0.value < $1.value }) {
                topCityDish = (name: best.key, count: best.value)
            } else {
                topCityDish = nil
            }
        } catch {
            cityPlacesCount = nil
            cityRating = nil
            topCityDish = nil
        }
    }

    private var citySummary: String {
        if isLoadingCityInfo && cityPlacesCount == nil {
            return "Looking up places…"
        }
        guard let count = cityPlacesCount else { return "See the local picks" }
        let places = count == 1 ? "1 restaurant" : "\(count) restaurants"
        guard let cityRating else { return places }
        let average = cityRating.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US")))
        return "\(places) · \(average) rating"
    }

    private var countryFocus: (latitude: Double, longitude: Double, distance: Float) {
        let cities = model.country.cities
        let count = Double(max(cities.count, 1))
        let latitude = cities.map(\.latitude).reduce(0, +) / count
        let longitude = cities.map(\.longitude).reduce(0, +) / count
        let latSpan = (cities.map(\.latitude).max() ?? latitude) - (cities.map(\.latitude).min() ?? latitude)
        let lonSpan = (cities.map(\.longitude).max() ?? longitude) - (cities.map(\.longitude).min() ?? longitude)
        let span = max(latSpan, lonSpan)
        let distance = Float(min(3.35, max(2.95, 3.0 + span / 120)))
        return (latitude, longitude, distance)
    }
}

#if os(macOS)
private struct GlobeRepresentable: NSViewRepresentable {
    var cities: [City]
    var selectedID: String?
    var focusLatitude: Double
    var focusLongitude: Double
    var cameraDistance: Float
    var frameKey: String
    var onSelect: (String) -> Void

    func makeNSView(context: Context) -> SCNView {
        makeGlobeView(context: context)
    }

    func updateNSView(_ view: SCNView, context: Context) {
        updateGlobe(view, context: context)
    }
}
#else
private struct GlobeRepresentable: UIViewRepresentable {
    var cities: [City]
    var selectedID: String?
    var focusLatitude: Double
    var focusLongitude: Double
    var cameraDistance: Float
    var frameKey: String
    var onSelect: (String) -> Void

    func makeUIView(context: Context) -> SCNView {
        makeGlobeView(context: context)
    }

    func updateUIView(_ view: SCNView, context: Context) {
        updateGlobe(view, context: context)
    }
}
#endif

private extension GlobeRepresentable {
    func makeCoordinator() -> GlobeCoordinator {
        GlobeCoordinator()
    }

    func makeGlobeView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = makeScene()
        view.backgroundColor = .clear
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X
        let gesture: PlatformTap
#if os(macOS)
        gesture = NSClickGestureRecognizer(target: context.coordinator, action: #selector(GlobeCoordinator.handleClick(_:)))
#else
        gesture = UITapGestureRecognizer(target: context.coordinator, action: #selector(GlobeCoordinator.handleTap(_:)))
#endif
        view.addGestureRecognizer(gesture)
        return view
    }

    func updateGlobe(_ view: SCNView, context: Context) {
        context.coordinator.onSelect = onSelect
        guard let root = view.scene?.rootNode.childNode(withName: "globe", recursively: false),
              let pins = root.childNode(withName: "pins", recursively: false) else { return }
        guard view.bounds.width > 20 else {
            guard context.coordinator.layoutRetries < 8 else { return }
            context.coordinator.layoutRetries += 1
            DispatchQueue.main.async { [self] in
                updateGlobe(view, context: context)
            }
            return
        }

        let key = cities.map(\.id).joined(separator: "|") + "|" + (selectedID ?? "")
        if context.coordinator.pinKey != key {
            pins.enumerateChildNodes { node, _ in node.removeFromParentNode() }
            for city in cities {
                pins.addChildNode(pin(for: city, selected: city.id == selectedID))
            }
            context.coordinator.pinKey = key
        }

        guard let focus = cities.first(where: { $0.id == selectedID }) ?? cities.first else { return }
        let countryChanged = context.coordinator.frameKey != frameKey
        let cityChanged = context.coordinator.framedCityID != focus.id
        guard countryChanged || cityChanged else { return }

        let aim = countryChanged
            ? City(name: "", countryCode: frameKey, latitude: focusLatitude, longitude: focusLongitude)
            : focus
        let point = surfacePosition(latitude: aim.latitude, longitude: aim.longitude, radius: cameraDistance)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.85
        root.eulerAngles = SCNVector3(0, 0, 0)
        if let camera = view.scene?.rootNode.childNode(withName: "camera", recursively: false) {
            camera.position = point
            camera.look(
                at: SCNVector3(0, 0, 0),
                up: SCNVector3(0, 1, 0),
                localFront: SCNVector3(0, 0, -1)
            )
        }
        SCNTransaction.commit()
        context.coordinator.frameKey = frameKey
        context.coordinator.framedCityID = focus.id
    }

    func makeScene() -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = PlatformColor.clear

        let root = SCNNode()
        root.name = "globe"

        let sphere = SCNSphere(radius: 1)
        sphere.segmentCount = 96
        let material = SCNMaterial()
        material.lightingModel = .lambert
        material.diffuse.contents = PlatformColor(red: 0.99, green: 0.94, blue: 0.91, alpha: 1)
        material.locksAmbientWithDiffuse = true
        sphere.materials = [material]
        let sphereNode = SCNNode(geometry: sphere)
        sphereNode.eulerAngles.y = .pi / 2
        root.addChildNode(sphereNode)

        let pins = SCNNode()
        pins.name = "pins"
        root.addChildNode(pins)
        scene.rootNode.addChildNode(root)

        let cameraNode = SCNNode()
        cameraNode.name = "camera"
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.fieldOfView = 42
        cameraNode.camera?.zNear = 0.01
        cameraNode.camera?.zFar = 20
        cameraNode.position = SCNVector3(0, 0.15, 3.05)
        scene.rootNode.addChildNode(cameraNode)

        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 900
        sun.eulerAngles = SCNVector3(-0.6, 0.5, 0)
        scene.rootNode.addChildNode(sun)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 700
        scene.rootNode.addChildNode(ambient)
        return scene
    }

    func pin(for city: City, selected: Bool) -> SCNNode {
        let container = SCNNode()
        container.name = city.id
        container.position = surfacePosition(latitude: city.latitude, longitude: city.longitude, radius: 1.0)

        let blob = SCNSphere(radius: selected ? 0.14 : 0.09)
        let blobMaterial = SCNMaterial()
        blobMaterial.lightingModel = .constant
        blobMaterial.diffuse.contents = PlatformColor(red: 0.98, green: 0.62, blue: 0.58, alpha: 1)
        blobMaterial.transparency = selected ? 0.28 : 0.45
        blobMaterial.blendMode = .alpha
        blobMaterial.writesToDepthBuffer = false
        blob.materials = [blobMaterial]
        let blobNode = SCNNode(geometry: blob)
        blobNode.name = city.id
        container.addChildNode(blobNode)

        let dot = SCNSphere(radius: selected ? 0.034 : 0.018)
        let dotMaterial = SCNMaterial()
        dotMaterial.lightingModel = .constant
        dotMaterial.diffuse.contents = selected
            ? PlatformColor(red: 0.90, green: 0.16, blue: 0.16, alpha: 1)
            : PlatformColor(red: 0.92, green: 0.35, blue: 0.32, alpha: 1)
        dot.materials = [dotMaterial]
        let dotNode = SCNNode(geometry: dot)
        dotNode.name = city.id
        dotNode.position = SCNVector3(0, 0, 0.02)
        container.addChildNode(dotNode)

        if selected {
            container.addChildNode(labelNode(named: city.name, cityID: city.id))
        }
        return container
    }

    func labelNode(named title: String, cityID: String) -> SCNNode {
        let width: CGFloat = 0.42
        let height: CGFloat = 0.11
        let plane = SCNPlane(width: width, height: height)
        plane.cornerRadius = 0.055
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = labelImage(title)
        material.isDoubleSided = true
        plane.materials = [material]
        let node = SCNNode(geometry: plane)
        node.name = cityID
        node.position = SCNVector3(0.16, 0.08, 0.04)
        node.constraints = [SCNBillboardConstraint()]
        return node
    }

    func labelImage(_ title: String) -> PlatformImage {
        let size = CGSize(width: 280, height: 72)
        #if os(macOS)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.black.setFill()
        NSBezierPath(roundedRect: NSRect(origin: .zero, size: size), xRadius: 36, yRadius: 36).fill()
        let text = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 28, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
        )
        let textSize = text.size()
        text.draw(at: NSPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2))
        image.unlockFocus()
        return image
        #else
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            UIColor.black.setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 36).fill()
            let text = NSAttributedString(
                string: title,
                attributes: [
                    .font: UIFont.systemFont(ofSize: 28, weight: .semibold),
                    .foregroundColor: UIColor.white
                ]
            )
            let textSize = text.size()
            text.draw(at: CGPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2))
        }
        #endif
    }

    func surfacePosition(latitude: Double, longitude: Double, radius: Float) -> SCNVector3 {
        let lat = Float(latitude * .pi / 180)
        let lon = Float(longitude * .pi / 180)
        return SCNVector3(
            radius * cos(lat) * cos(lon),
            radius * sin(lat),
            radius * -cos(lat) * sin(lon)
        )
    }

}

#if os(macOS)
private typealias PlatformColor = NSColor
private typealias PlatformImage = NSImage
private typealias PlatformTap = NSClickGestureRecognizer
#else
private typealias PlatformColor = UIColor
private typealias PlatformImage = UIImage
private typealias PlatformTap = UITapGestureRecognizer
#endif

private final class GlobeCoordinator: NSObject {
    var onSelect: (String) -> Void = { _ in }
    var pinKey = ""
    var framedCityID: String?
    var frameKey = ""
    var layoutRetries = 0

#if os(macOS)
    @objc func handleClick(_ gesture: NSClickGestureRecognizer) {
        guard let view = gesture.view as? SCNView else { return }
        pick(at: gesture.location(in: view), in: view)
    }
#else
    @objc func handleTap(_ gesture: UITapGestureRecognizer) {
        guard let view = gesture.view as? SCNView else { return }
        pick(at: gesture.location(in: view), in: view)
    }
#endif

    private func pick(at point: CGPoint, in view: SCNView) {
        let hits = view.hitTest(point, options: [
            SCNHitTestOption.searchMode: SCNHitTestSearchMode.all.rawValue
        ])
        guard let name = hits.compactMap({ hit -> String? in
            var node: SCNNode? = hit.node
            while let current = node {
                if let name = current.name, !name.isEmpty, name != "globe", name != "pins", name != "atmosphere" {
                    return name
                }
                node = current.parent
            }
            return nil
        }).first else {
            return
        }
        onSelect(name)
    }
}
