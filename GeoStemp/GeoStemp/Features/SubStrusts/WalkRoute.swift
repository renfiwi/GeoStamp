import MapKit

struct WalkRoute {
	let coordinates: [CLLocationCoordinate2D]

	init(points: [GPSPoint]) {
		coordinates = points.sorted { first, second in
			if first.measuredAt == second.measuredAt {
				return first.id.uuidString < second.id.uuidString
			}
			return first.measuredAt < second.measuredAt
		}.map {
			CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
		}
	}

	var polyline: MKPolyline? {
		guard coordinates.count >= 2 else { return nil }
		return MKPolyline(coordinates: coordinates, count: coordinates.count)
	}
}
