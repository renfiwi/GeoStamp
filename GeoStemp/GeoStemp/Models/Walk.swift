//
//  Walk.swift
//  GeoStemp
//
//  Created by Владислав Бритвин on 02.12.2026.
//

import Foundation
import SwiftData

@Model
final class Walk {
	@Attribute(.unique) var id: UUID
	var startedAt: Date
	var endedAt: Date?
	@Relationship(deleteRule: .cascade, inverse: \GPSPoint.walk)
	var points: [GPSPoint] = []
	
	init(startedAt: Date = .now) {
		self.id = UUID()
		self.startedAt = startedAt
		self.endedAt = nil
	}
}
