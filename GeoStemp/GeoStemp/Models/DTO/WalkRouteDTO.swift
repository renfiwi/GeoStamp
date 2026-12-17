//
//  WalkRouteDTO.swift
//  GeoStemp
//
//  Created by Владислав Бритвин on 09.12.2026.
//

import Foundation

nonisolated struct WalkRouteDTO: Decodable, Sendable {
	let walkId: UUID
	let processingVersion: Int
	let features: [Feature]
	let gaps: [Gap]
	let summary: Summary
	var timeline: [Sample]?
	var rawTimeline: [Sample]?
	var stops: [Stop]?
	var rejectedPoints: [Rejected]?
	var unobservedBounds: [Gap]?

	struct Sample: Decodable {
		let startedAt, endedAt: Date
		let startCoordinate, endCoordinate: [Double]
		let speedKmh: Double?
		let mode: String?
		let quality: String
	}

	struct Stop: Decodable {
		let coordinate: [Double]
		let startedAt, endedAt: Date
		let durationS: Double
	}

	struct Rejected: Decodable {
		let coordinate: [Double]
		let measuredAt: Date
		let reason: String
	}

	struct Metrics: Decodable {
		let distanceM, observedDurationS: Double
		let averageSpeedKmh: Double?
	}

	struct Properties: Decodable {
		let mode: String
		let transportType: String?
		let startedAt, endedAt: Date
		let distanceM, observedDurationS: Double
		let averageSpeedKmh: Double?
	}

	struct Feature: Decodable {
		let geometry: Geometry
		var properties: Properties?
	}

	struct Geometry: Decodable {
		let type: String
		let coordinates: [[Double]]
	}

	struct Gap: Decodable {
		let durationS: Double
		var startedAt, endedAt: Date?
		var reason: String?
	}

	struct Summary: Decodable {
		let distanceM: Double
		let elapsedDurationS: Double
		let observedDurationS: Double
		let averageSpeedKmh: Double?
		var movingAverageSpeedKmh, movingDurationS, missingDurationS: Double?
		var stepCount, stopCount: Int?
		var byMode: [String: Metrics]?
	}
}

nonisolated extension WalkRouteDTO {
	static func decode(_ data: Data) throws -> WalkRouteDTO {
		let decoder = JSONDecoder()
		decoder.keyDecodingStrategy = .convertFromSnakeCase
		let precise = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
		let standard = Date.ISO8601FormatStyle()
		decoder.dateDecodingStrategy = .custom { input in
			let value = try input.singleValueContainer().decode(String.self)
			if let date = try? precise.parse(value) { return date }
			return try standard.parse(value)
		}
		return try decoder.decode(Self.self, from: data)
	}
	
	@concurrent
	static func decodeAsync(_ data: Data) async throws -> WalkRouteDTO {
		try decode(data)
	}
}
