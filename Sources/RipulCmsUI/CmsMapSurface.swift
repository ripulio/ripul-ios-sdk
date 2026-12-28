#if os(iOS)
import CoreLocation
import MapKit
import SwiftUI

/// Apple's map under a `map` block (CmsMapBlock.swift): the system's markers and groups, the lines, and the viewer's own
/// place when they ask for it.
struct CmsMapSurface: UIViewRepresentable {
    let model: CmsMapModel
    let selected: CmsMapModel.Pin?
    let zoom: Double
    let clusters: Bool
    let lineColor: String
    let lineWeight: CGFloat
    /// How much of the map's foot the picked pin's card may cover.
    let covered: CGFloat
    let showsMe: Bool
    let theme: CmsPortalTheme
    let nameOf: (CmsMapModel.Pin) -> String
    /// Nil when the person taps the map itself, which puts the card away.
    let onSelect: (CmsMapModel.Pin?) -> Void
    let onTogether: ([CmsMapModel.Pin]) -> Void
    let onRefused: () -> Void
    @Environment(\.colorScheme) private var scheme

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SizedMap {
        let map = SizedMap()
        map.delegate = context.coordinator
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        // Apple's own shops and cafes look just like the site's pins.
        map.pointOfInterestFilter = .excludingAll
        #if targetEnvironment(macCatalyst)
        map.showsZoomControls = true
        #else
        // One finger scrolls the page past the map, as it does past anything else; two move the map.
        map.isScrollEnabled = false
        let drag = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.drag(_:)))
        drag.minimumNumberOfTouches = 2
        drag.delegate = context.coordinator
        map.addGestureRecognizer(drag)
        #endif
        map.onSized = { [weak coordinator = context.coordinator, weak map] in map.map { coordinator?.sized($0) } }
        if showsMe { context.coordinator.addMeButton(to: map) }
        return map
    }

    func updateUIView(_ map: SizedMap, context: Context) {
        map.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        context.coordinator.show(self, on: map)
    }

    static func dismantleUIView(_ map: SizedMap, coordinator: Coordinator) {
        map.onSized = nil
        map.delegate = nil
    }

    /// A colour a pin can take: a role, a name of the site's, or a written one; anything else draws in the brand's.
    func rgba(_ said: String) -> CmsRGBA {
        CmsPaletteRole(rawValue: said).map { theme.rgba(role: $0) } ?? CmsRGBA(css: said) ?? theme.rgba(role: .primary)
    }

    /// A map that says when it first has a size, which fitting it needs.
    final class SizedMap: MKMapView {
        var onSized: (() -> Void)?
        private var known = CGSize.zero

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, bounds.height > 0, bounds.size != known else { return }
            let first = known == .zero
            known = bounds.size
            if first { onSized?() }
        }
    }

    final class Place: NSObject, MKAnnotation {
        let pin: CmsMapModel.Pin
        let title: String?
        /// Standing by itself, out of any group: the picked one.
        let alone: Bool
        var coordinate: CLLocationCoordinate2D { .init(latitude: pin.point.lat, longitude: pin.point.lng) }

        init(_ pin: CmsMapModel.Pin, title: String, alone: Bool = false) {
            self.pin = pin
            self.title = title
            self.alone = alone
        }
    }

    final class Line: MKPolyline {
        var color = UIColor.clear
        var weight: CGFloat = 0
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency MKMapViewDelegate, @preconcurrency CLLocationManagerDelegate, UIGestureRecognizerDelegate {
        private var surface: CmsMapSurface
        private var shown: (model: CmsMapModel, dark: Bool, clusters: Bool)?
        private var fitted: CmsMapModel.Box?
        private var picked: CmsMapModel.Pin?
        /// While the map is being told what is picked, what it says back is no tap.
        private var telling = false
        private weak var map: SizedMap?
        private var location: CLLocationManager?

        init(_ surface: CmsMapSurface) { self.surface = surface }

        func show(_ surface: CmsMapSurface, on map: SizedMap) {
            self.surface = surface
            self.map = map
            let dark = surface.scheme == .dark
            if shown?.model != surface.model || shown?.dark != dark || shown?.clusters != surface.clusters {
                shown = (surface.model, dark, surface.clusters)
                telling = true
                map.removeAnnotations(map.annotations.filter { $0 is Place })
                map.removeOverlays(map.overlays)
                addLines(to: map)
                map.addAnnotations(surface.model.pins.map(place))
                telling = false
                picked = nil
                fit(map, animated: fitted != nil)
            }
            if picked != surface.selected { pick(surface.selected, on: map) }
        }

        func sized(_ map: SizedMap) {
            fitted = nil
            fit(map, animated: false)
            if let picked { bringIntoView(picked, on: map) }
        }

        private func place(_ pin: CmsMapModel.Pin) -> Place { Place(pin, title: CmsMapWords.numbered(pin)) }

        private func addLines(to map: MKMapView) {
            func add(_ points: [CmsMapModel.Point], _ color: String) {
                guard points.count > 1 else { return }
                let at = points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng) }
                // A light edge keeps the line clear of the roads it runs along.
                for (color, weight) in [(surface.theme.rgba(role: .paper), surface.lineWeight + 4), (surface.rgba(color), surface.lineWeight)] {
                    let line = Line(coordinates: at, count: at.count)
                    line.color = UIColor(color.color)
                    line.weight = weight
                    map.addOverlay(line)
                }
            }
            for trail in surface.model.trails { add(trail.points.map(\.point), trail.color) }
            add(surface.model.joined, surface.lineColor)
        }

        /// New places are fitted; the same ones read again leave the map where the person has it.
        private func fit(_ map: MKMapView, animated: Bool) {
            let points = surface.model.points
            guard map.bounds.width > 0, let box = CmsMapModel.box(points), box != fitted else { return }
            fitted = box
            // A zoom is a map of the world 512 points wide, doubled that many times.
            let near = { (zoom: Double) in Double(map.bounds.width) / (512 * pow(2, zoom)) * MKMapSize.world.width }
            let rect = Self.rect(box)
            if CmsMapModel.inOnePlace(points) {
                let wide = near(surface.zoom), tall = wide * Double(map.bounds.height / map.bounds.width)
                map.setVisibleMapRect(MKMapRect(x: rect.midX - wide / 2, y: rect.midY - tall / 2, width: wide, height: tall), animated: animated)
                return
            }
            // Never nearer than a few streets, however close the places are.
            let least = near(16) * 0.7
            let grown = rect.insetBy(dx: min(0, (rect.width - least) / 2), dy: 0)
            map.setVisibleMapRect(grown, edgePadding: UIEdgeInsets(top: 56, left: 40, bottom: 40, right: surface.showsMe ? 60 : 40), animated: animated)
        }

        private static func rect(_ box: CmsMapModel.Box) -> MKMapRect {
            let across = box.east > 180
            let from = MKMapPoint(.init(latitude: box.north, longitude: box.west)), to = MKMapPoint(.init(latitude: box.south, longitude: across ? box.east - 360 : box.east))
            return MKMapRect(x: from.x, y: from.y, width: to.x - from.x + (across ? MKMapSize.world.width : 0), height: to.y - from.y)
        }

        @objc func drag(_ gesture: UIPanGestureRecognizer) {
            guard let map = gesture.view as? MKMapView, gesture.state == .changed else { return }
            let by = gesture.translation(in: map)
            gesture.setTranslation(.zero, in: map)
            map.setCenter(map.convert(CGPoint(x: map.bounds.midX - by.x, y: map.bounds.midY - by.y), toCoordinateFrom: map), animated: false)
        }

        /// Two fingers may move and pinch at once.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { other is UIPinchGestureRecognizer }

        // MARK: Picking

        private func pick(_ pin: CmsMapModel.Pin?, on map: MKMapView) {
            telling = true
            defer { telling = false }
            let places = map.annotations.compactMap { $0 as? Place }
            let before = picked
            picked = pin
            // The one picked before goes back among the rest.
            for old in places where old.pin == before && old.pin != pin && old.pin.end == nil {
                map.removeAnnotation(old)
                map.addAnnotation(place(old.pin))
            }
            guard let pin, var here = places.first(where: { $0.pin == pin }) else {
                for one in map.selectedAnnotations { map.deselectAnnotation(one, animated: true) }
                return
            }
            if surface.clusters, !here.alone, pin.end == nil, map.view(for: here).map({ $0.cluster != nil }) ?? true {
                map.removeAnnotation(here)
                here = Place(pin, title: here.title ?? "", alone: true)
                map.addAnnotation(here)
            }
            // Picked, it stays out of the groups however far the map goes.
            if let view = map.view(for: here) {
                view.clusteringIdentifier = nil
                view.zPriority = .max
            }
            if !map.selectedAnnotations.contains(where: { $0 === here }) { map.selectAnnotation(here, animated: true) }
            bringIntoView(pin, on: map)
        }

        /// The map moves only when the pin would be out of sight or under its card.
        private func bringIntoView(_ pin: CmsMapModel.Pin, on map: MKMapView) {
            guard map.bounds.width > 0 else { return }
            let coordinate = CLLocationCoordinate2D(latitude: pin.point.lat, longitude: pin.point.lng)
            let at = map.convert(coordinate, toPointTo: map), foot = map.bounds.height - surface.covered - 16
            guard at.x < 36 || at.x > map.bounds.width - 36 || at.y < 60 || at.y > max(foot, 80) else { return }
            let centre = CGPoint(x: at.x, y: at.y + map.bounds.midY - (60 + max(foot, 80)) / 2)
            map.setCenter(map.convert(centre, toCoordinateFrom: map), animated: !UIAccessibility.isReduceMotionEnabled)
        }

        func mapView(_ map: MKMapView, didSelect annotation: MKAnnotation) {
            guard !telling else { return }
            if let group = annotation as? MKClusterAnnotation {
                map.deselectAnnotation(group, animated: false)
                let pins = group.memberAnnotations.compactMap { ($0 as? Place)?.pin }
                guard !CmsMapModel.inOnePlace(pins.map(\.point)), let box = CmsMapModel.box(pins.map(\.point)) else { return surface.onTogether(pins) }
                map.setVisibleMapRect(Self.rect(box), edgePadding: UIEdgeInsets(top: 64, left: 64, bottom: 64, right: 64), animated: true)
            } else if let place = annotation as? Place {
                surface.onSelect(place.pin)
            }
        }

        func mapView(_ map: MKMapView, didDeselect annotation: MKAnnotation) {
            guard !telling, annotation is Place else { return }
            // Another pin tapped says so next; with none, the map itself was.
            Task { @MainActor [weak self, weak map] in
                guard let self, let map, map.selectedAnnotations.isEmpty, self.picked != nil else { return }
                self.surface.onSelect(nil)
            }
        }

        // MARK: Drawing

        func mapView(_ map: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? Line else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: line)
            renderer.strokeColor = line.color
            renderer.lineWidth = line.weight
            renderer.lineJoin = .round
            renderer.lineCap = .round
            return renderer
        }

        func mapView(_ map: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let group = annotation as? MKClusterAnnotation {
                let view = marker(map, "group", group)
                view.markerTintColor = UIColor(surface.theme.primary)
                view.glyphTintColor = UIColor(surface.theme.primaryContrast)
                view.glyphText = "\(group.memberAnnotations.count)"
                view.titleVisibility = .hidden
                view.subtitleVisibility = .hidden
                view.displayPriority = .required
                view.accessibilityLabel = "\(group.memberAnnotations.count) places here. Look nearer."
                return view
            }
            guard let place = annotation as? Place else { return nil }
            let color = surface.rgba(place.pin.color)
            if let end = place.pin.end {
                let view = map.dequeueReusableAnnotationView(withIdentifier: "end") ?? MKAnnotationView(annotation: place, reuseIdentifier: "end")
                view.annotation = place
                view.image = Self.endImage(end, color: UIColor(color.color), edge: UIColor(surface.theme.paper))
                view.displayPriority = .required
                view.accessibilityLabel = surface.nameOf(place.pin)
                return view
            }
            let view = marker(map, "pin", place)
            view.markerTintColor = UIColor(color.color)
            view.glyphTintColor = UIColor(color.contrastText.color)
            view.glyphText = place.pin.number.map(String.init)
            view.glyphImage = place.pin.number == nil ? CmsNavIcon.symbol(for: place.pin.icon).flatMap { UIImage(systemName: $0) } : nil
            view.titleVisibility = .adaptive
            view.subtitleVisibility = .hidden
            view.clusteringIdentifier = surface.clusters && !place.alone ? "pins" : nil
            view.displayPriority = .required
            view.zPriority = place.alone ? .max : .defaultUnselected
            view.accessibilityLabel = surface.nameOf(place.pin)
            return view
        }

        private func marker(_ map: MKMapView, _ kind: String, _ annotation: MKAnnotation) -> MKMarkerAnnotationView {
            let view = map.dequeueReusableAnnotationView(withIdentifier: kind) as? MKMarkerAnnotationView
                ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: kind)
            view.annotation = annotation
            return view
        }

        /// A trail's start is round and its finish square, so they differ without their colours.
        private static func endImage(_ end: CmsMapModel.End, color: UIColor, edge: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { _ in
                let shape = { (inset: CGFloat) in
                    let box = CGRect(x: 0, y: 0, width: 24, height: 24).insetBy(dx: inset, dy: inset)
                    return end == .start ? UIBezierPath(ovalIn: box) : UIBezierPath(roundedRect: box, cornerRadius: 6 - inset / 2)
                }
                edge.setFill()
                shape(1).fill()
                color.setFill()
                shape(4).fill()
            }
        }

        // MARK: Where the viewer is

        func addMeButton(to map: SizedMap) {
            var look = UIButton.Configuration.filled()
            look.image = UIImage(systemName: "location", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))
            look.baseBackgroundColor = UIColor(surface.theme.paper)
            look.baseForegroundColor = UIColor(surface.theme.primary)
            look.cornerStyle = .medium
            let button = UIButton(configuration: look, primaryAction: UIAction { [weak self] _ in self?.findMe() })
            button.accessibilityLabel = "Where I am"
            button.accessibilityIdentifier = "Cms.map.me"
            button.translatesAutoresizingMaskIntoConstraints = false
            map.addSubview(button)
            NSLayoutConstraint.activate([
                button.topAnchor.constraint(equalTo: map.topAnchor, constant: 10),
                button.trailingAnchor.constraint(equalTo: map.trailingAnchor, constant: -10),
                button.widthAnchor.constraint(equalToConstant: 44),
                button.heightAnchor.constraint(equalToConstant: 44),
            ])
        }

        /// Asked for here, on the press, and never before.
        private func findMe() {
            // iOS says nothing at all to an app that doesn't say what it wants the position for.
            guard Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") != nil else { return surface.onRefused() }
            let manager = location ?? CLLocationManager()
            location = manager
            manager.delegate = self
            if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } else { showMe() }
        }

        func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            if manager.authorizationStatus != .notDetermined { showMe() }
        }

        private func showMe() {
            guard let map, let status = location?.authorizationStatus else { return }
            guard status == .authorizedWhenInUse || status == .authorizedAlways else { return surface.onRefused() }
            map.showsUserLocation = true
            map.setUserTrackingMode(.follow, animated: true)
        }
    }
}
#endif
