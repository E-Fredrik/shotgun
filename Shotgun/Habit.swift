import CoreLocation

/// Where the driver usually goes from here at this time. Learned from the trip log, on the phone only.
nonisolated struct Habit: Equatable {
    var place: Place
    /// Minutes after midnight.
    var usual: Int
    var clock: String { String(format: "%02d.%02d", usual / 60, usual % 60) }

    /// Three days in the last six weeks make a habit, on working days or on weekends, at most 45 minutes around the usual time.
    static func guess(_ trips: [Trip], at now: Date, from here: CLLocationCoordinate2D, known: [Place], calendar: Calendar = .current) -> Habit? {
        func minute(_ d: Date) -> Int { calendar.component(.hour, from: d) * 60 + calendar.component(.minute, from: d) }
        let today = minute(now), weekend = calendar.isDateInWeekend(now)
        let same = trips.compactMap { trip -> (goal: Place, trip: Trip)? in
            let gap = abs(minute(trip.start) - today)
            guard let from = trip.from, let goal = trip.goal, now.timeIntervalSince(trip.start) < 42 * 86400, now.timeIntervalSince(trip.end) > 1800, calendar.isDateInWeekend(trip.start) == weekend, min(gap, 1440 - gap) <= 45,
                  RouteTracker.metres(from.coordinate, here) < 500, RouteTracker.metres(goal.coordinate, here) > 700 else { return nil }
            return (goal, trip)
        }
        var best: (days: Int, all: [(goal: Place, trip: Trip)]) = (2, [])
        for one in same {
            let group = same.filter { RouteTracker.metres($0.goal.coordinate, one.goal.coordinate) < 300 }, days = Set(group.map { calendar.startOfDay(for: $0.trip.start) }).count
            if days > best.days { best = (days, group) }
        }
        guard let first = best.all.first else { return nil }
        let times = best.all.map { minute($0.trip.start) }.sorted()
        let place = known.first { RouteTracker.metres($0.coordinate, first.goal.coordinate) < 300 } ?? best.all.first { !$0.goal.name.isEmpty }?.goal ?? first.goal
        return Habit(place: place, usual: times[times.count / 2])
    }
}
