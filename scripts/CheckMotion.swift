import Foundation
import SwiftData

@main
struct CheckMotion {
	@MainActor
	static func main() throws {
		try run(at: URL(fileURLWithPath: CommandLine.arguments[1]))
	}

	static func run(at url: URL) throws {
		let schema = Schema([Walk.self, GPSPoint.self, MotionEvent.self, PedometerInterval.self])
		let config = ModelConfiguration(schema: schema, url: url)
		let container = try ModelContainer(for: schema, configurations: [config])
		let start = Date(timeIntervalSince1970: 1_800_000_000)
		func t(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
		func read(_ context: ModelContext) throws -> Walk {
			let walks = try context.fetch(FetchDescriptor<Walk>())
			precondition(walks.count == 1)
			return walks[0]
		}

		do {
			let context = ModelContext(container)
			let walk = Walk(startedAt: start)
			context.insert(walk)
			precondition(walk.stepTotal == nil)
			walk.mergeActivities([.init(date: t(-100), kind: "walking")], through: t(1), in: context)
			for (end, count) in [(1,0), (5,8), (5,8), (4,7), (6,3), (10,15)] {
				walk.appendSteps(.init(end: t(Double(end)), count: count), since: start, through: t(10), in: context)
			}
			try context.save()
			precondition(walk.stepTotal == 15 && walk.pedometerIntervals.count == 3)
		}
		do {
			let context = ModelContext(container)
			let walk = try read(context)
			precondition(walk.stepBoundary == t(10))
			walk.appendSteps(.init(end: t(14), count: 6), since: t(10), through: t(15), in: context)
			walk.finishRequestedAt = t(18)
			try context.save()
			precondition((try? WalkDTO(from: walk)) == nil)
		}
		do {
			let context = ModelContext(container)
			let walk = try read(context)
			try walk.completeRecording(activities: [
				.init(date: start, kind: "walking"), .init(date: t(15), kind: "stationary"),
				.init(date: t(20), kind: "automotive")
			], tail: .init(end: t(18), count: 1), in: context)
		}
		let context = ModelContext(container)
		let walk = try read(context)
		precondition(walk.endedAt == t(18) && walk.finishRequestedAt == nil)
		precondition(walk.stepTotal == 22)
		precondition(walk.motionEvents.count == 2)
		let intervals = walk.pedometerIntervals.sorted { $0.startedAt < $1.startedAt }
		precondition(intervals.map(\.steps) == [0,8,7,6,1])
		precondition(zip(intervals, intervals.dropFirst()).allSatisfy { $0.endedAt == $1.startedAt })
		let dto = try WalkDTO(from: walk)
		precondition(dto.expected_counts == ExpectedCounts(0,2,5))
		walk.mergeActivities([.init(date: t(17), kind: "walking")], through: t(20), in: context)
		walk.appendSteps(.init(end: t(19), count: 100), since: start, through: t(20), in: context)
		let retry = try WalkDTO(from: walk)
		precondition(retry.expected_counts == dto.expected_counts && walk.stepTotal == 22)
		precondition(Set(retry.pedometer_intervals.map(\.id)) == Set(dto.pedometer_intervals.map(\.id)))
		print("OK: 22 steps, 5 intervals, 2 events, restart, finish, retry")
	}
}
