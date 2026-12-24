import MapKit
import SwiftUI

enum PlaceSearch {
    struct Kind: Identifiable {
        var name: String, symbol: String, color: Color, category: MKPointOfInterestCategory
        var id: String { name }
    }
    static let nearby = [
        Kind(name: "Food", symbol: "fork.knife", color: .orange, category: .restaurant), Kind(name: "Fuel", symbol: "fuelpump.fill", color: .indigo, category: .gasStation),
        Kind(name: "Coffee", symbol: "cup.and.saucer.fill", color: .brown, category: .cafe), Kind(name: "Parking", symbol: "parkingsign", color: .blue, category: .parking),
        Kind(name: "Shop", symbol: "basket.fill", color: .yellow, category: .foodMarket), Kind(name: "ATM", symbol: "banknote.fill", color: .green, category: .atm),
        Kind(name: "Hospital", symbol: "cross.fill", color: .red, category: .hospital), Kind(name: "Toilet", symbol: "toilet.fill", color: .gray, category: .restroom),
    ]

    static func nearest(_ kind: MKPointOfInterestCategory, to here: CLLocationCoordinate2D) async throws -> [Place] {
        let request = MKLocalPointsOfInterestRequest(center: here, radius: 10_000)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [kind])
        do {
            return try await places(MKLocalSearch(request: request), unnamed: "Unnamed place")
                .sorted { RouteTracker.metres(here, $0.coordinate) < RouteTracker.metres(here, $1.coordinate) }
        } catch let error as MKError where error.code == .placemarkNotFound { return [] }
    }

    /// The connection drops now and then on the road. Tries three times before giving up.
    private static func start(_ search: () -> MKLocalSearch) async throws -> [MKMapItem] {
        for wait in [0.6, 1.5] {
            do { return try await search().start().mapItems }
            catch let error as MKError where error.code == .placemarkNotFound { throw error }
            catch { try await Task.sleep(for: .seconds(wait)) }
        }
        return try await search().start().mapItems
    }

    private static func places(_ search: @autoclosure () -> MKLocalSearch, unnamed: String) async throws -> [Place] {
        try await start(search).map {
            let c = $0.location.coordinate
            return Place(name: $0.name ?? unnamed, detail: $0.address?.shortAddress ?? $0.address?.fullAddress ?? "", latitude: c.latitude, longitude: c.longitude)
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
