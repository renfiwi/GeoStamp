//
//  GPSPoint.swift
//  GeoStemp
//
//  Created by Владислав Бритвин on 02.12.2026.
//

import Foundation
import SwiftData

@Model
final class GPSPoint {
	@Attribute(.unique) var id: UUID
	var measuredAt: Date
	var latitude: Double
	var longitude: Double
	var horizontalAccuracy: Double
	var walk: Walk?

	init(
		id: UUID = UUID(),
		measuredAt: Date,
		latitude: Double,
		longitude: Double,
		horizontalAccuracy: Double,
		walk: Walk
	) {
		self.id = id
		self.measuredAt = measuredAt
		self.latitude = latitude
		self.longitude = longitude
		self.horizontalAccuracy = horizontalAccuracy
		self.walk = walk
	}
}
