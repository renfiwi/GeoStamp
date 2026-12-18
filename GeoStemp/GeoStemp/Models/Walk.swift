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
	// A persisted stop request keeps the walk out of the upload queue until all streams are frozen.
	var finishRequestedAt: Date?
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
	
	var routeVersion: Int?
	var needsSync: Bool {
		endedAt != nil && (syncStatus != .synced || routeData == nil || (routeVersion ?? 1) < 2)
	}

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
		routeVersion = dto.processingVersion
		cachedRoute = dto
	}
}

extension Walk {
	static let moscowID = UUID(uuidString: "8406A1E2-274D-4C0C-913C-F91BFE112502")!

	// Older Debug builds could import these fixtures into the personal store.
	var isFixture: Bool {
		id == Self.moscowID ||
		id.uuidString == "00000000-0000-0000-0000-000000000385" ||
		id.uuidString == "CE79D2F3-BBE7-48CF-8BC7-5E562AFADDA2"
	}

	var exampleTitle: String? {
		id == Self.moscowID ? "Стромынка — Алексеевская" : nil
	}
}
