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

	struct Feature: Decodable {
		let geometry: Geometry
	}

	struct Geometry: Decodable {
		let type: String
		let coordinates: [[Double]]
	}

	struct Gap: Decodable {
		let durationS: Double
	}

	struct Summary: Decodable {
		let distanceM: Double
		let elapsedDurationS: Double
		let observedDurationS: Double
		let averageSpeedKmh: Double?
	}
}

nonisolated extension WalkRouteDTO {
	static func decode(_ data: Data) throws -> WalkRouteDTO {
		let decoder = JSONDecoder()
		decoder.keyDecodingStrategy = .convertFromSnakeCase
		return try decoder.decode(Self.self, from: data)
	}
	
	@concurrent
	static func decodeAsync(_ data: Data) async throws -> WalkRouteDTO {
		try decode(data)
	}
}
