import Foundation
import SwiftData

nonisolated struct ActivityReading: Sendable {
	let date: Date
	let kind: String
}

nonisolated struct StepReading: Sendable {
	let end: Date
	let count: Int
}

extension Walk {
	var stepTotal: Int? {
		let intervals = pedometerIntervals
		return intervals.isEmpty ? nil : intervals.reduce(0) { $0 + $1.steps }
	}

	var stepBoundary: Date {
		pedometerIntervals.map(\.endedAt).max() ?? startedAt
	}

	// Core Motion can report an activity that was already in progress at start.
	func mergeActivities(_ readings: [ActivityReading], through cutoff: Date, in context: ModelContext) {
		guard endedAt == nil else { return }
		var known = Dictionary(motionEvents.map { ($0.startedAt, $0) }, uniquingKeysWith: { first, _ in first })
		for reading in readings.sorted(by: { $0.date < $1.date }) where reading.date <= cutoff {
			let date = max(startedAt, reading.date)
			if let existing = known[date] {
				if existing.activity != reading.kind { existing.activity = reading.kind }
			} else {
				let event = MotionEvent(startedAt: date, activity: reading.kind, walk: self)
				context.insert(event)
				known[date] = event
			}
		}
	}

	// The pedometer counts from the beginning of this subscription. A new
	// subscription after relaunch starts at the last committed boundary.
	func appendSteps(_ reading: StepReading, since origin: Date, through cutoff: Date, in context: ModelContext) {
		guard endedAt == nil, reading.end <= cutoff, origin >= startedAt else { return }
		let left = stepBoundary
		guard origin <= left, reading.end > left else { return }
		let previous = pedometerIntervals.lazy.filter { $0.startedAt >= origin }.reduce(0) { $0 + $1.steps }
		guard reading.count >= previous else { return }
		// The upload encoder uses whole ISO 8601 seconds. Defer subsecond
		// updates until the cumulative counter reaches the next second.
		guard floor(reading.end.timeIntervalSince1970) > floor(left.timeIntervalSince1970) else { return }
		context.insert(PedometerInterval(startedAt: left, endedAt: reading.end,
			steps: reading.count - previous, walk: self))
	}

	func completeRecording(activities: [ActivityReading], tail: StepReading?, in context: ModelContext) throws {
		guard let end = finishRequestedAt, endedAt == nil else { return }
		try context.transaction {
			mergeActivities(activities, through: end, in: context)
			if let tail { appendSteps(tail, since: stepBoundary, through: end, in: context) }
			endedAt = end
			finishRequestedAt = nil
		}
	}
}
