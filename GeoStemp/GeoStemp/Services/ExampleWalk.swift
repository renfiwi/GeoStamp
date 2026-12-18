import Foundation

enum ExampleWalk {
	static let moscow = Result { try load() }

	// The bundled example stays outside SwiftData and the upload queue.
	private static func load() throws -> Walk {
		guard let input = Bundle.main.url(forResource: "moscow_walk", withExtension: "json"),
			  let output = Bundle.main.url(forResource: "moscow_route", withExtension: "geojson") else {
			throw CocoaError(.fileNoSuchFile)
		}
		let data = try Data(contentsOf: output)
		let route = try WalkRouteDTO.decode(data)
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		let dto = try decoder.decode(WalkDTO.self, from: Data(contentsOf: input))
		guard dto.walk_id == Walk.moscowID, route.walkId == dto.walk_id else {
			throw CocoaError(.fileReadCorruptFile)
		}

		let counts = dto.expected_counts
		guard counts == ExpectedCounts(dto.gps_points.count, dto.motion_events.count, dto.pedometer_intervals.count),
			  Set(dto.gps_points.map(\.id)).count == counts.gps_points,
			  Set(dto.motion_events.map(\.id)).count == counts.motion_events,
			  Set(dto.pedometer_intervals.map(\.id)).count == counts.pedometer_intervals else {
			throw CocoaError(.fileReadCorruptFile)
		}

		let walk = Walk(id: dto.walk_id, startedAt: dto.started_at)
		walk.endedAt = dto.ended_at
		walk.points = dto.gps_points.map {
			GPSPoint(id: $0.id, measuredAt: $0.measured_at, latitude: $0.latitude,
				longitude: $0.longitude, horizontalAccuracy: $0.accuracy_m, walk: walk)
		}
		walk.motionEvents = dto.motion_events.map {
			MotionEvent(id: $0.id, startedAt: $0.started_at, activity: $0.activity, walk: walk)
		}
		walk.pedometerIntervals = dto.pedometer_intervals.map {
			PedometerInterval(id: $0.id, startedAt: $0.started_at,
				endedAt: $0.ended_at, steps: $0.steps, walk: walk)
		}
		walk.saveRoute(data, route)
		walk.syncStatus = .synced
		return walk
	}
}
