//
//  Walk.swift
//  GeoStemp
//
//  Created by Владислав Бритвин on 02.12.2026.
//

import Foundation
import SwiftData

enum WalkSyncStatus: String, Codable {
	case pending
	case uploaded
	case synced
	case failed
}

@Model
final class Walk {
	@Attribute(.unique) var id: UUID
	var startedAt: Date
	var endedAt: Date?
	@Relationship(deleteRule: .cascade, inverse: \GPSPoint.walk)
	var points: [GPSPoint] = []
	@Relationship(deleteRule: .cascade, inverse: \MotionEvent.walk)
	var motionEvents: [MotionEvent] = []
	@Relationship(deleteRule: .cascade, inverse: \PedometerInterval.walk)
	var pedometerIntervals: [PedometerInterval] = []

	@Attribute(originalName: "syncStatus") private var storedSyncStatus: WalkSyncStatus?
	var syncStatus: WalkSyncStatus {
		get { storedSyncStatus ?? .pending }
		set { storedSyncStatus = newValue }
	}

	var lastSyncError: String?
	
	@Transient private var cachedRoute: WalkRouteDTO?
	
	var routeData: Data? {
		didSet {
			cachedRoute = nil
		}
	}

	var savedRoute: WalkRouteDTO? {
		if let cachedRoute { return cachedRoute }
		guard let routeData else { return nil }
		if let cached = try? WalkRouteDTO.decode(routeData), cached.walkId == id {
			cachedRoute = cached
		}
		return cachedRoute
	}
	
	init(id: UUID = UUID(), startedAt: Date = .now) {
		self.id = id
		self.startedAt = startedAt
		self.endedAt = nil
	}
	
	func saveRoute(_ data: Data, _ dto: WalkRouteDTO) {
		guard dto.walkId == id else { return }
		routeData = data
		cachedRoute = dto
	}
}
