#if DEBUG
import Foundation
import SwiftData

@MainActor
enum DebugWalkImporter {
	static func load(in context: ModelContext) throws -> Walk {
		guard let url = Bundle.main.url(forResource: "walk_with_gap", withExtension: "json") else {
			throw CocoaError(.fileNoSuchFile)
		}
		return try insert(Data(contentsOf: url), in: context)
	}

	static func mixed(in context: ModelContext) throws -> Walk {
		try loadProcessed(walk: "mixed", route: "route", in: context)
	}

	static func moscow(in context: ModelContext) throws -> Walk {
		try loadProcessed(walk: "moscow_walk", route: "moscow_route", in: context)
	}

	private static func loadProcessed(walk: String, route: String, in context: ModelContext) throws -> Walk {
		guard let input = Bundle.main.url(forResource: walk, withExtension: "json"),
			  let output = Bundle.main.url(forResource: route, withExtension: "geojson") else {
			throw CocoaError(.fileNoSuchFile)
		}
		let data = try Data(contentsOf: output)
		let dto = try WalkRouteDTO.decode(data)
		let walk = try insert(Data(contentsOf: input), in: context)
		guard dto.walkId == walk.id else { throw CocoaError(.fileReadCorruptFile) }
		try context.transaction {
			walk.saveRoute(data, dto)
			walk.lastSyncError = nil
			walk.syncStatus = .synced
		}
		return walk
	}

	static func insert(_ data: Data, in context: ModelContext) throws -> Walk {
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		let dto = try decoder.decode(WalkDTO.self, from: data)
		let id = dto.walk_id
		let query = FetchDescriptor<Walk>(predicate: #Predicate { $0.id == id })
		if let existing = try context.fetch(query).first { return existing }

		let counts = dto.expected_counts
		guard counts == ExpectedCounts(dto.gps_points.count, dto.motion_events.count, dto.pedometer_intervals.count),
			  Set(dto.gps_points.map(\.id)).count == counts.gps_points,
			  Set(dto.motion_events.map(\.id)).count == counts.motion_events,
			  Set(dto.pedometer_intervals.map(\.id)).count == counts.pedometer_intervals else {
			throw CocoaError(.fileReadCorruptFile)
		}

		let walk = Walk(id: id, startedAt: dto.started_at)
		walk.endedAt = dto.ended_at
		try context.transaction {
			context.insert(walk)
			for point in dto.gps_points {
				context.insert(GPSPoint(id: point.id, measuredAt: point.measured_at,
					latitude: point.latitude, longitude: point.longitude,
					horizontalAccuracy: point.accuracy_m, walk: walk))
			}
			for event in dto.motion_events {
				context.insert(MotionEvent(id: event.id, startedAt: event.started_at,
					activity: event.activity, walk: walk))
			}
			for interval in dto.pedometer_intervals {
				context.insert(PedometerInterval(id: interval.id, startedAt: interval.started_at,
					endedAt: interval.ended_at, steps: interval.steps, walk: walk))
			}
		}
		return walk
	}
}
#endif
