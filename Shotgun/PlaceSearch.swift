import MapKit

enum PlaceSearch {
    static let nearby: [(name: String, symbol: String, kind: MKPointOfInterestCategory)] = [
        ("Fuel", "fuelpump.fill", .gasStation), ("Parking", "parkingsign", .parking), ("Food", "fork.knife", .restaurant),
        ("Coffee", "cup.and.saucer.fill", .cafe), ("ATM", "banknote.fill", .atm), ("Toilet", "toilet.fill", .restroom),
    ]

    static func nearest(_ kind: MKPointOfInterestCategory, to here: CLLocationCoordinate2D) async throws -> [Place] {
        let request = MKLocalPointsOfInterestRequest(center: here, radius: 10_000)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [kind])
        do {
            return try await places(MKLocalSearch(request: request), unnamed: "Unnamed place")
                .sorted { RouteTracker.metres(here, $0.coordinate) < RouteTracker.metres(here, $1.coordinate) }
        } catch let error as MKError where error.code == .placemarkNotFound { return [] }
    }

    private static func places(_ search: MKLocalSearch, unnamed: String) async throws -> [Place] {
        try await search.start().mapItems.map {
            let c = $0.placemark.coordinate
            return Place(name: $0.name ?? unnamed, detail: $0.placemark.title ?? "", latitude: c.latitude, longitude: c.longitude)
        }
    }

    static func find(_ text: String, near: CLLocationCoordinate2D?) async throws -> [Place] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let near { request.region = MKCoordinateRegion(center: near, latitudinalMeters: 40_000, longitudinalMeters: 40_000) }
        do {
            return try await places(MKLocalSearch(request: request), unnamed: text)
        } catch let error as MKError where error.code == .placemarkNotFound { return [] }
    }
}
