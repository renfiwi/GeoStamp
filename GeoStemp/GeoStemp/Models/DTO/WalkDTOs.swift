//
//  WalkPayload.swift
//  GeoStemp
//
//  Created by Владислав Бритвин on 03.12.2026.
//

import Foundation

struct GPSPointDTO: Codable {
	let id: UUID
	let measured_at: Date
	let latitude: Double
	let longitude: Double
	let accuracy_m: Double
	
	init(from model: GPSPoint) {
		self.id = model.id
		self.measured_at = model.measuredAt
		self.latitude = model.latitude
		self.longitude = model.longitude
		self.accuracy_m = model.horizontalAccuracy
	}
}

struct MotionEventDTO: Codable {
	let id: UUID
	let started_at: Date
	let activity: String
}

struct PedometerIntervalDTO: Codable {
	let id: UUID
	let started_at: Date
	let ended_at: Date
	let steps: Int
}

struct ExpectedCounts: Codable, Equatable {
	let gps_points: Int
	let motion_events: Int
	let pedometer_intervals: Int
	
	init(_ gps_points: Int, _ motion_events: Int, _ pedometer_intervals: Int) {
		self.gps_points = gps_points
		self.motion_events = motion_events
		self.pedometer_intervals = pedometer_intervals
	}
}

enum EncodingErrors: Error {
	case initFailed
}

struct WalkDTO: Codable {
	let walk_id: UUID
	let started_at: Date
	let ended_at: Date
	let gps_points: [GPSPointDTO]
	let motion_events: [MotionEventDTO]
	let pedometer_intervals: [PedometerIntervalDTO]
	let expected_counts: ExpectedCounts
	
	init(from model: Walk) throws {
		guard let endDate = model.endedAt else { throw EncodingErrors.initFailed}
		self.walk_id = model.id
		self.started_at = model.startedAt
		self.ended_at = endDate
		self.gps_points = model.points.map { GPSPointDTO(from: $0)}
		self.motion_events = model.motionEvents.map {
			MotionEventDTO(id: $0.id, started_at: $0.startedAt, activity: $0.activity)
		}
		self.pedometer_intervals = model.pedometerIntervals.map {
			PedometerIntervalDTO(id: $0.id, started_at: $0.startedAt, ended_at: $0.endedAt, steps: $0.steps)
		}
		self.expected_counts = ExpectedCounts(gps_points.count, motion_events.count, pedometer_intervals.count)
	}
	
}

extension WalkDTO {
	func toJSONdata() throws -> Data {
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		return try encoder.encode(self)
	}
	
	func toJSONString() throws -> String {
		let data = try toJSONdata()
		return String(decoding: data, as: UTF8.self)
	}
}
