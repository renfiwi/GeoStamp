import CoreMotion
import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class MotionService {
	@ObservationIgnored private lazy var activity = CMMotionActivityManager()
	@ObservationIgnored private lazy var pedometer = CMPedometer()
	private var session: UUID?
	private(set) var activityUnavailable = false
	private(set) var stepsUnavailable = false

	private nonisolated static func reading(_ value: CMMotionActivity) -> ActivityReading {
		let kind: String
		if value.confidence == .low { kind = "unknown" }
		else if value.automotive { kind = "automotive" }
		else if value.cycling { kind = "cycling" }
		else if value.running { kind = "running" }
		else if value.walking { kind = "walking" }
		else if value.stationary { kind = "stationary" }
		else { kind = "unknown" }
		return ActivityReading(date: value.startDate, kind: kind)
	}

	private nonisolated static func allowed(_ status: CMAuthorizationStatus) -> Bool {
		status == .authorized || status == .notDetermined
	}

	func start(_ walk: Walk, in context: ModelContext, onError: @escaping @MainActor (String) -> Void) {
		stop()
		let token = UUID()
		session = token
		activityUnavailable = !CMMotionActivityManager.isActivityAvailable() ||
			!Self.allowed(CMMotionActivityManager.authorizationStatus())
		stepsUnavailable = !CMPedometer.isStepCountingAvailable() ||
			!Self.allowed(CMPedometer.authorizationStatus())

		if !activityUnavailable {
			let accept: @MainActor @Sendable (ActivityReading?) -> Void = { [weak self] reading in
				guard let self, self.session == token, walk.finishRequestedAt == nil,
					  walk.endedAt == nil else { return }
				self.activityUnavailable = reading == nil
				guard let reading else { return }
				walk.mergeActivities([reading], through: .now, in: context)
				self.save(context, onError)
			}
			activity.startActivityUpdates(to: .main) { @Sendable value in
				let reading = value.map(Self.reading)
				Task { @MainActor in accept(reading) }
			}
		}
		if !stepsUnavailable {
			let origin = walk.stepBoundary
			let accept: @MainActor @Sendable (StepReading?) -> Void = { [weak self] reading in
				guard let self, self.session == token, walk.finishRequestedAt == nil,
					  walk.endedAt == nil else { return }
				self.stepsUnavailable = reading == nil
				guard let reading else { return }
				walk.appendSteps(reading, since: origin, through: .now, in: context)
				self.save(context, onError)
			}
			pedometer.startUpdates(from: origin) { @Sendable data, error in
				let reading = error == nil ? data.map { StepReading(end: $0.endDate, count: $0.numberOfSteps.intValue) } : nil
				Task { @MainActor in accept(reading) }
			}
		}
	}

	private func save(_ context: ModelContext, _ onError: (String) -> Void) {
		guard context.hasChanges else { return }
		do { try context.save() }
		catch {
			context.rollback()
			onError("Не удалось сохранить данные движения")
		}
	}

	func stop() {
		guard session != nil else { return }
		session = nil
		activity.stopActivityUpdates()
		pedometer.stopUpdates()
	}

	private nonisolated enum Result: Sendable {
		case activities([ActivityReading])
		case steps(StepReading?)
	}

	func finish(_ walk: Walk, in context: ModelContext) async throws {
		guard let end = walk.finishRequestedAt, walk.endedAt == nil else { return }
		stop()
		let (results, continuation) = AsyncStream<Result>.makeStream()
		var pending = 0
		if CMMotionActivityManager.isActivityAvailable(),
		   CMMotionActivityManager.authorizationStatus() == .authorized, end > walk.startedAt {
			pending += 1
			activity.queryActivityStarting(from: walk.startedAt, to: end, to: .main) { @Sendable values, error in
				continuation.yield(.activities(error == nil ? values?.map(Self.reading) ?? [] : []))
			}
		}
		let left = walk.stepBoundary
		if CMPedometer.isStepCountingAvailable(), CMPedometer.authorizationStatus() == .authorized, left < end {
			pending += 1
			pedometer.queryPedometerData(from: left, to: end) { @Sendable data, error in
				let tail = error == nil ? data.map { StepReading(end: end, count: $0.numberOfSteps.intValue) } : nil
				continuation.yield(.steps(tail))
			}
		}

		// A missing callback must not hold an offline walk in the queue forever.
		let deadline = Task {
			try await Task.sleep(for: .seconds(4))
			continuation.finish()
		}
		defer {
			deadline.cancel()
			continuation.finish()
		}
		var activities: [ActivityReading] = []
		var steps: StepReading?
		for await result in results.prefix(pending) {
			switch result {
			case .activities(let values): activities = values
			case .steps(let value): steps = value
			}
		}
		try Task.checkCancellation()
		try walk.completeRecording(activities: activities, tail: steps, in: context)
	}
}
