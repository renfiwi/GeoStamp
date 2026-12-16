import SwiftUI
import MapKit
import SwiftData
import UIKit
import CoreLocation

struct ContentView: View {
	@Namespace private var mapScope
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
	private var completedWalks: [Walk]
	
	@State private var locationService = LocationService()
	@State private var position: MapCameraPosition = .userLocation(fallback: .automatic)
	@State private var saveError: String?
	@State private var showLocationAlert = false
	@State private var showsWalkHistory = false
	
	
	private var routeLines: [MKPolyline] {
		guard let walk = activeWalks.first ?? completedWalks.first else { return [] }
		if let dto = walk.savedRoute { return WalkRoute(serverRoute: dto).polylines }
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
		.task(id: QueueKey(active: scenePhase == .active, ids: completedWalks.map(\.id), attempt: syncService.attempt)) {
			guard scenePhase == .active else { return }
			await syncService.run(completedWalks, context: context)
		}
		.onChange(of: syncService.storageError) { _, message in
			if let message { saveError = message }
		}
	}

	private var recordingMap: some View {
		let lines = routeLines
		return ZStack {
			Map(position: $position, scope: mapScope) {
				UserAnnotation()
				ForEach(lines.indices, id: \.self) { index in
					MapPolyline(lines[index]).stroke(.blue, lineWidth: 5)
				}
			}
		}.overlay(alignment: .bottom) {
			VStack(spacing: 8) {
				if let walk = activeWalks.first {
					Text("Точек записано: \(walk.points.count)")
						.font(.footnote)
				}
				Button(activeWalks.isEmpty ? "Начать прогулку" : "Завершить") {
					toggleWalk()
				}.buttonStyle(.glassProminent)
				if let firstLine = lines.first {
					Button("Показать маршрут") {
						let bounds = lines.dropFirst().reduce(firstLine.boundingMapRect) {
							$0.union($1.boundingMapRect)
						}
						position = .rect(bounds.insetBy(dx: -500, dy: -500))
					}
				}
				
			}.padding(.bottom, 20)
		}.overlay(alignment: .trailing) {
			MapUserLocationButton(scope: mapScope)
				.frame(width: 44, height: 44)
				.glassEffect(.regular.interactive(), in: .circle)
				.padding(.trailing, 16)
		}.mapScope(mapScope)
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
		.task(id: activeWalks.first?.id) {
			syncRecording()
		}
	}

	private func toggleWalk() {
		saveError = nil
		
		if let walk = activeWalks.first {
			walk.endedAt = .now
		} else {
			guard canStartWalk() else { return }
			context.insert(Walk())
		}
		
		do {
			try context.save()
		} catch {
			context.rollback()
			saveError = "Не удалось сохранить прогулку"
		}
	}
	
	private func canStartWalk() -> Bool {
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
	
	private func syncRecording() {
		guard let walk = activeWalks.first else {
			locationService.stopRecording()
			return
		}
		
		locationService.startRecording { [context, errorMessage = $saveError] locations in
			guard walk.endedAt == nil else { return }
			
			let validLocations = locations.filter {
				$0.timestamp >= walk.startedAt && $0.horizontalAccuracy >= 0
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
