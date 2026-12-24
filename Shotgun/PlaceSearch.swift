import MapKit

enum PlaceSearch {
    static func find(_ text: String, near: CLLocationCoordinate2D?) async throws -> [Place] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let near { request.region = MKCoordinateRegion(center: near, latitudinalMeters: 40_000, longitudinalMeters: 40_000) }
        do {
            return try await MKLocalSearch(request: request).start().mapItems.map {
                let c = $0.placemark.coordinate
                return Place(name: $0.name ?? text, detail: $0.placemark.title ?? "", latitude: c.latitude, longitude: c.longitude)
            }
        } catch let error as MKError where error.code == .placemarkNotFound { return [] }
    }
}
