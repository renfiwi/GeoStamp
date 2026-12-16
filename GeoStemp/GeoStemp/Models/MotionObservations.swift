import Foundation
import SwiftData

@Model
final class MotionEvent {
	var id: UUID
	var startedAt: Date
	var activity: String
	var walk: Walk?

	init(id: UUID = UUID(), startedAt: Date, activity: String, walk: Walk) {
		self.id = id
		self.startedAt = startedAt
		self.activity = activity
		self.walk = walk
	}
}

@Model
final class PedometerInterval {
	var id: UUID
	var startedAt: Date
	var endedAt: Date
	var steps: Int
	var walk: Walk?

	init(id: UUID = UUID(), startedAt: Date, endedAt: Date, steps: Int, walk: Walk) {
		self.id = id
		self.startedAt = startedAt
		self.endedAt = endedAt
		self.steps = steps
		self.walk = walk
	}
}
