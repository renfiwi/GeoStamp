import MapKit

struct WalkRoute {
	private static let gapThreshold: TimeInterval = 60
	let segments: [[CLLocationCoordinate2D]]
	
	init(points: [GPSPoint]) {
		let sortedPoints = points.sorted { first, second in
			if first.measuredAt == second.measuredAt {
				return first.id.uuidString < second.id.uuidString
			}
			return first.measuredAt < second.measuredAt
		}

		var sections: [[CLLocationCoordinate2D]] = []
		var current: [CLLocationCoordinate2D] = []
		var previousTime: Date?

		for point in sortedPoints {
			if let previousTime, point.measuredAt.timeIntervalSince(previousTime) > Self.gapThreshold {
				sections.append(current)
				current = []
			}
			current.append(CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude))
			previousTime = point.measuredAt
		}
		if !current.isEmpty {
			sections.append(current)
		}
		segments = sections
	}
	
	init(serverRoute: WalkRouteDTO) {
		self.segments = serverRoute.features.compactMap { feature -> [CLLocationCoordinate2D]? in
			let geometry = feature.geometry
			guard geometry.type == "LineString", geometry.coordinates.count >= 2 else {
				return nil
			}
			
			var segment: [CLLocationCoordinate2D] = []
			
			for pair in geometry.coordinates {
				guard pair.count == 2 else { return nil }
				
				let coordinate = CLLocationCoordinate2D(
					latitude: pair[1],
					longitude: pair[0]
				)
				
				guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
				segment.append(coordinate)
			}
			
			return segment
		}
	}
	
	var coordinates: [CLLocationCoordinate2D] {
		segments.flatMap {$0}
	}
	
	
	var polylines: [MKPolyline] {
		segments.compactMap { segment -> MKPolyline? in
			guard segment.count >= 2 else { return nil }
			return MKPolyline(coordinates: segment, count: segment.count)
		}
	}
}
