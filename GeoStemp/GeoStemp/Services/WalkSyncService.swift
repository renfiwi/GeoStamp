import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class WalkSyncService {
	private let api: WalkAPI
	private(set) var currentID: UUID?
	private var retryID: UUID?
	private(set) var attempt = 0
	private(set) var storageError: String?

	convenience init() { self.init(api: .live) }

	init(api: WalkAPI) {
		self.api = api
	}

	func retry(_ id: UUID) {
		retryID = id
		attempt += 1
	}

	func run(_ walks: [Walk], context: ModelContext) async {
		currentID = nil
		let requested = retryID
		retryID = nil
		var queue = walks.filter { $0.needsSync }
		if let requested, let index = queue.firstIndex(where: { $0.id == requested }) {
			let first = queue.remove(at: index)
			queue.insert(first, at: 0)
		}
		var delay = 5
		while !queue.isEmpty && !Task.isCancelled {
			var remaining: [Walk] = []
			for walk in queue {
				guard !Task.isCancelled else { return }
				guard walk.modelContext != nil, !walk.isDeleted else { continue }
				let id = walk.id
				currentID = id
				let shouldRetry = await sync(walk, context: context)
				guard !Task.isCancelled else { return }
				currentID = nil
				if shouldRetry { remaining.append(walk) }
			}
			queue = remaining
			if !queue.isEmpty {
				do { try await Task.sleep(for: .seconds(delay)) } catch { return }
				delay = min(60, delay * 2)
			}
		}
	}

	func sync(_ walk: Walk, context: ModelContext) async -> Bool {
		guard walk.needsSync else { return false }
		let id = walk.id
		do {
			if walk.syncStatus != .uploaded && walk.syncStatus != .synced {
				_ = try await api.upload(walk: WalkDTO(from: walk))
				guard !Task.isCancelled, walk.modelContext != nil, !walk.isDeleted else { return false }
				walk.syncStatus = .uploaded
				walk.lastSyncError = nil
				guard save(context) else { return true }
			}

			let data = try await api.fetchRoute(walkID: id)
			guard !Task.isCancelled, walk.modelContext != nil, !walk.isDeleted else { return false }
			let dto = try await WalkRouteDTO.decodeAsync(data)
			guard !Task.isCancelled, walk.modelContext != nil, !walk.isDeleted else { return false }
			guard dto.processingVersion >= (walk.routeVersion ?? 1), dto.walkId == id, WalkRoute(serverRoute: dto).segments.count == dto.features.count else {
				throw WalkAPI.WalkAPIError.invalidResponse
			}
			walk.saveRoute(data, dto)
			walk.syncStatus = .synced
			walk.lastSyncError = nil
			return !save(context)
		} catch {
			guard !Task.isCancelled, walk.modelContext != nil, !walk.isDeleted else { return false }
			var retry = true
			switch error {
			case WalkAPI.WalkAPIError.routePending, WalkAPI.WalkAPIError.unexpectedStatusCode(404):
				walk.syncStatus = .pending
			case WalkAPI.WalkAPIError.unexpectedStatusCode(let code) where (400...499).contains(code):
				retry = code == 408 || code == 429
			default:
				break
			}
			if walk.syncStatus != .uploaded { walk.syncStatus = .failed }
			walk.lastSyncError = error.localizedDescription
			return !save(context) || retry
		}
	}

	private func save(_ context: ModelContext) -> Bool {
		do {
			try context.save()
			storageError = nil
			return true
		} catch {
			context.rollback()
			storageError = "Не удалось сохранить результат синхронизации"
			return false
		}
	}
}
