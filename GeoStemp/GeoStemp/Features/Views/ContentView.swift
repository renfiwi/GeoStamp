import SwiftUI
import MapKit
import SwiftData
import UIKit
import CoreLocation

struct ContentView: View {
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.scenePhase) private var scenePhase
	@State private var syncService = WalkSyncService()

	private struct QueueKey: Equatable {
		let active: Bool
		let ids: [UUID]
		let attempt: Int
	}

	@Environment(\.openURL) private var openURL
	@Environment(\.modelContext) private var context
	@Query(filter: #Predicate<Walk> { $0.endedAt == nil })
	private var activeWalks: [Walk]
	
	@Query(filter: #Predicate<Walk> { $0.endedAt != nil}, sort: \Walk.startedAt, order: .reverse)
	private var storedWalks: [Walk]
	private var completedWalks: [Walk] { storedWalks.filter { !$0.isFixture } }
	
	@State private var motionService = MotionService()
	@State private var retryFinish = false
	private struct RecordingKey: Equatable {
		let id: UUID?
		let cutoff: Date?
		let retry: Bool
	}

	@State private var locationService = LocationService()
	@State private var camera = WalkMapCamera()
	@State private var initialCenterPending = true
	@State private var saveError: String?
	@State private var showLocationAlert = false
	@State private var showsWalkHistory = false
	
	
	private var activeRouteLines: [MKPolyline] {
		guard let walk = activeWalks.first else { return [] }
		return WalkRoute(points: walk.points).polylines
	}

	var body: some View {
		NavigationStack {
			recordingMap
				.toolbar {
					ToolbarItem(placement: .topBarLeading) {
						Menu {
							Button("Мои прогулки", systemImage: "list.bullet") {
								showsWalkHistory = true
							}
						} label: {
							Label("Настройки", systemImage: "gearshape")
						}
					}
				}
				.navigationDestination(isPresented: $showsWalkHistory) {
					WalkHistoryView(walks: completedWalks)
				}
		}
		.environment(syncService)
		.task(id: RecordingKey(id: activeWalks.first?.id, cutoff: activeWalks.first?.finishRequestedAt, retry: retryFinish)) {
			await syncRecording()
		}
		.task(id: QueueKey(active: scenePhase == .active, ids: completedWalks.map(\.id), attempt: syncService.attempt)) {
			guard scenePhase == .active else { return }
			await syncService.run(completedWalks, context: context)
		}
		.onChange(of: syncService.storageError) { _, message in
			if let message { saveError = message }
		}
	}

	private var recordingMap: some View {
		let lines = activeRouteLines
		return Map(position: Binding(get: { camera.position }, set: { position in
			if position.positionedByUser { cancelCentering() }
			camera.position = position
		}), interactionModes: [.pan, .zoom]) {
			UserAnnotation()
			ForEach(lines.indices, id: \.self) { index in
				MapPolyline(lines[index]).stroke(.blue, lineWidth: 5)
			}
		}
		.onMapCameraChange { camera.visibleCamera = $0.camera }
		.overlay(alignment: .bottom) {
			VStack(spacing: 8) {
				if let walk = activeWalks.first {
					VStack(spacing: 4) {
						Text("GPS · \(walk.points.count) точек")
						if walk.finishRequestedAt == nil {
							if motionService.activityUnavailable && motionService.stepsUnavailable {
								Text("Данные движения недоступны")
							} else {
								let steps = walk.stepTotal.map { String($0) } ?? "—"
								Text(motionService.stepsUnavailable ? "Шагомер недоступен" : "Шаги · \(steps)")
								if motionService.activityUnavailable { Text("Данные активности недоступны") }
							}
						}
					}
					.font(.footnote)
					.padding(.horizontal, 14)
					.padding(.vertical, 8)
					.background(.regularMaterial, in: .rect(cornerRadius: 16))
				}
				if activeWalks.first?.finishRequestedAt != nil {
					if retryFinish {
						Button("Повторить сохранение") { retryFinish = false }
							.buttonStyle(.glassProminent)
					} else {
						ProgressView("Сохраняем прогулку…")
					}
				} else {
					Button(activeWalks.isEmpty ? "Начать прогулку" : "Завершить") {
						toggleWalk()
					}.buttonStyle(.glassProminent)
				}
				if let firstLine = lines.first {
					Button("Показать маршрут") {
						let bounds = lines.dropFirst().reduce(firstLine.boundingMapRect) {
							$0.union($1.boundingMapRect)
						}
						cancelCentering()
						camera.showRoute(bounds)
					}
				}
				
			}.padding(.bottom, 20)
		}.overlay(alignment: .trailing) {
			VStack(spacing: 12) {
				CameraModeSwitch(mode: Binding(get: { camera.mode }, set: camera.select))
				Button {
					if canUseLocation() { centerOnce() }
				} label: {
					Image(systemName: "location")
						.font(.system(size: 18, weight: .semibold))
						.foregroundStyle(.blue)
						.frame(width: 44, height: 44)
						.contentShape(.circle)
				}
				.buttonStyle(.plain)
				.glassEffect(.regular.interactive(), in: .circle)
				.accessibilityLabel("Вернуться к моему положению")
			}
			.padding(.trailing, 16)
		}
			.onChange(of: reduceMotion, initial: true) { _, value in camera.reduceMotion = value }
			.onAppear { if initialCenterPending { centerOnce() } }
			.onDisappear { cancelCentering() }
			.alert("Геопозиция недоступна", isPresented: $showLocationAlert) {
				if locationService.authorizationStatus == .denied {
					Button("Открыть настройки") {
						if let url = URL(string: UIApplication.openSettingsURLString) {
							openURL(url)
						}
					}
				}
				Button("Закрыть", role: .cancel) {}
			} message: {
				if locationService.authorizationStatus == .restricted {
					Text("Доступ к геопозиции ограничен настройками устройства.")
				} else {
					Text("Для записи маршрута разрешите доступ к геопозиции. Если службы геолокации выключены на устройстве, включите их в настройках конфиденциальности.")
				}
			}
			.alert("Ошибка сохранения", isPresented: Binding(
				get: {saveError != nil},
				set: {isPresented in
					if !isPresented {saveError = nil }}), presenting: saveError)
		{ _ in Button("OK", role: .cancel) {}
		} message: { error in
			Text(error)
		}
		.task {
			locationService.requestPermissionIfNeeded()
		}
	}

	private func centerOnce() {
		initialCenterPending = false
		locationService.requestCenter { [weak camera] location in
			camera?.center(on: location)
		}
	}

	private func cancelCentering() {
		initialCenterPending = false
		locationService.cancelCenter()
	}

	private func toggleWalk() {
		saveError = nil
		
		if let walk = activeWalks.first {
			guard walk.finishRequestedAt == nil else { return }
			walk.finishRequestedAt = max(Date.now, walk.startedAt)
		} else {
			guard canUseLocation() else { return }
			context.insert(Walk())
		}
		
		do {
			try context.save()
		} catch {
			context.rollback()
			saveError = "Не удалось сохранить прогулку"
		}
	}
	
	private func canUseLocation() -> Bool {
		switch locationService.authorizationStatus {
		case .authorizedAlways, .authorizedWhenInUse:
			return true
		case .notDetermined:
			locationService.requestPermissionIfNeeded()
			return false
		case .restricted, .denied:
			showLocationAlert = true
			return false
		@unknown default:
			showLocationAlert = true
			return false
		}
	}
	
	private func syncRecording() async {
		guard !Task.isCancelled else { return }
		guard let walk = activeWalks.first else {
			locationService.stopRecording()
			motionService.stop()
			return
		}
		if walk.finishRequestedAt != nil {
			locationService.stopRecording()
			guard !retryFinish else { return }
			do {
				try await motionService.finish(walk, in: context)
			} catch is CancellationError {
				return
			} catch {
				context.rollback()
				retryFinish = true
				saveError = "Не удалось завершить сохранение прогулки"
			}
			return
		}
		motionService.start(walk, in: context) { [errorMessage = $saveError] message in
			errorMessage.wrappedValue = message
		}
		locationService.startRecording { [context, errorMessage = $saveError] locations in
			guard walk.endedAt == nil, walk.finishRequestedAt == nil else { return }
			
			let validLocations = locations.filter {
				$0.timestamp >= walk.startedAt && $0.timestamp <= Date.now && $0.horizontalAccuracy >= 0
			}
			guard !validLocations.isEmpty else { return }
			
			for location in validLocations {
				context.insert(GPSPoint(
					measuredAt: location.timestamp,
					latitude: location.coordinate.latitude,
					longitude: location.coordinate.longitude,
					horizontalAccuracy: location.horizontalAccuracy,
					walk: walk
				))
			}
			
			do {
				try context.save()
			} catch {
				context.rollback()
				errorMessage.wrappedValue = "Не удалось сохранить точки прогулки"
			}
		}
	}
}


#Preview {
	ContentView().modelContainer(for: [Walk.self, GPSPoint.self], inMemory: true)
}
