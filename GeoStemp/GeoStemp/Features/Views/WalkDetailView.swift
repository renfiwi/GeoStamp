import MapKit
import SwiftUI

enum RouteLoadState {
	case idle
	case loading
	case loaded(WalkRoute)
	case failed(String)
}

struct WalkDetailView: View {
	let walk: Walk
	let route: WalkRoute?
	@Environment(WalkSyncService.self) private var syncService

	init(walk: Walk, route: WalkRoute? = nil) {
		self.walk = walk
		self.route = route
	}

	private func loadState(_ saved: WalkRouteDTO?) -> RouteLoadState {
		if let saved {
			// Сервер возвращает только линии. Одиночная GPS-точка остаётся маркером.
			if saved.features.isEmpty, walk.points.count == 1 { return .idle }
			return .loaded(WalkRoute(serverRoute: saved))
		}
		if route != nil || walk.endedAt == nil { return .idle }
		if syncService.currentID == walk.id { return .loading }
		if let error = walk.lastSyncError { return .failed(error) }
		return .idle
	}

	var body: some View {
		let saved = walk.savedRoute
		let state = loadState(saved)
		let original = WalkRoute(points: walk.points)
		let plots = saved.map { SpeedPlots($0, start: walk.startedAt) }
		let displayedRoute: WalkRoute = switch state {
		case .loaded(let processed): processed
		default: route ?? original
		}
		let strokes = RouteStroke.make(route: displayedRoute, data: saved)
		GeometryReader { safeArea in
			GeometryReader { proxy in
				if proxy.size.width > 0, proxy.size.height > 0 {
					WalkDetailContent(
						walk: walk,
						route: displayedRoute, strokes: strokes, original: original, plots: plots,
						size: proxy.size,
						insets: safeArea.safeAreaInsets,
						routeLoadState: state,
						summary: saved?.summary,
						onRetry: { syncService.retry(walk.id) }
					)
				}
			}
			.ignoresSafeArea()
		}
		.toolbar(.hidden, for: .navigationBar)
	}
}

private struct WalkDetailContent: View {
	let walk: Walk
	let route: WalkRoute
	let strokes: [RouteStroke]
	let size: CGSize
	let insets: EdgeInsets
	let routeLoadState: RouteLoadState
	let summary: WalkRouteDTO.Summary?
	let onRetry: () -> Void

	@Environment(\.dismiss) private var dismiss
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	@State private var layer = TrackLayer.processed
	@State private var selectedTime: Date?
	let original: WalkRoute
	let plots: SpeedPlots?
	private var rawRoute: WalkRoute? { layer == .processed ? nil : original }

	@State private var isExpanded = false
	@State private var showSlider = false
	@State private var showSliderContent = false
	@State private var targetExpanded = false
	@State private var transitionGeneration = 0

	@State private var mapState: DetailMapState

	private let controlButtonSize: CGFloat = 44
	private let sliderHeight: CGFloat = 200
	private let sliderGap: CGFloat = 18
	private var controlsTotalHeight: CGFloat { controlButtonSize + sliderGap + sliderHeight }

	init(
		walk: Walk, route: WalkRoute, strokes: [RouteStroke], original: WalkRoute, plots: SpeedPlots?, size: CGSize, insets: EdgeInsets,
		routeLoadState: RouteLoadState, summary: WalkRouteDTO.Summary?, onRetry: @escaping () -> Void
	) {
		self.walk = walk
		self.route = route
		self.strokes = strokes
		self.original = original
		self.plots = plots
		self.size = size
		self.insets = insets
		self.routeLoadState = routeLoadState
		self.summary = summary
		self.onRetry = onRetry
		_mapState = State(initialValue: DetailMapState(route: route))
	}

	private var progress: CGFloat { isExpanded ? 1 : 0 }

	var body: some View {
		let margin = max(insets.leading, insets.trailing) + 20
		let cardRect = Self.cardRect(for: size, insets: insets)
		let expandedRect = CGRect(origin: .zero, size: size)

		let remaining = 1 - progress
		let currentX = cardRect.minX + (expandedRect.minX - cardRect.minX) * progress
		let currentY = cardRect.minY + (expandedRect.minY - cardRect.minY) * progress
		let currentWidth = cardRect.width + (expandedRect.width - cardRect.width) * progress
		let currentHeight = cardRect.height + (expandedRect.height - cardRect.height) * progress
		let currentBottom = currentY + currentHeight
		let cornerRadius = 28 * remaining

		let collapsedControlsRightX = cardRect.maxX - 12
		let expandedControlsRightX = size.width - insets.trailing - 12
		let controlsRightX = collapsedControlsRightX + (expandedControlsRightX - collapsedControlsRightX) * progress

		let safeHeight = size.height - insets.top - insets.bottom
		let collapsedControlsBottomY = cardRect.maxY - 12
		let expandedControlsBottomY = min(
			size.height - insets.bottom - 12,
			max(collapsedControlsBottomY, insets.top + safeHeight * 0.68, insets.top + 274)
		)
		let controlsBottomY = collapsedControlsBottomY + (expandedControlsBottomY - collapsedControlsBottomY) * progress

		ZStack(alignment: .topLeading) {
			mapLayer(
				cardRect: cardRect,
				visibleRect: CGRect(x: currentX, y: currentY, width: currentWidth, height: currentHeight),
				cornerRadius: cornerRadius
			)

			if isExpanded {
				VStack(spacing: 0) {
					Color.clear
						.frame(height: insets.top)
						.contentShape(Rectangle())
					Spacer()
					Color.clear
						.frame(height: insets.bottom)
						.contentShape(Rectangle())
				}
				.frame(width: size.width, height: size.height)
			}

			ScrollView {
				VStack(spacing: 12) {
					if showsRouteStatus {
						routeStatusView
							.font(.subheadline)
							.foregroundStyle(.secondary)
							.padding(.horizontal, 4)
							.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
							.transition(.opacity)
					}
					if let data = walk.savedRoute, data.processingVersion >= 2, let plots {
						WalkAnalysis(data: data, plots: plots, start: walk.startedAt, layer: $layer, selection: $selectedTime)
					} else if let summary { statistics(summary) }
					dates
				}
				.frame(maxWidth: cardRect.width)
				.padding(.top, 16)
				.padding(.bottom, insets.bottom + 16)
				.frame(maxWidth: .infinity)
				.animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showsRouteStatus)
			}
			.frame(width: size.width, height: max(0, size.height - cardRect.maxY))
			.opacity(remaining)
			.offset(y: currentBottom)
			.allowsHitTesting(!isExpanded)
			.accessibilityHidden(isExpanded)

			header
				.padding(.horizontal, margin)
				.padding(.top, insets.top)
				.frame(width: size.width, height: cardRect.minY, alignment: .top)
				.opacity(remaining)
				.allowsHitTesting(!isExpanded)
				.accessibilityHidden(isExpanded)

			if route.firstPoint != nil {
				mapControls
					.offset(
						x: controlsRightX - controlButtonSize,
						y: controlsBottomY - controlsTotalHeight
					)
			}
		}
		.frame(width: size.width, height: size.height, alignment: .topLeading)
		.clipped()
		.onChange(of: layer) { _, _ in
			if selectedTime == nil { restoreOverview() } else { selectedTime = nil }
		}
		.onChange(of: selectedTime) { _, time in
			guard let time else {
				restoreOverview()
				return
			}
			guard let coordinate = walk.savedRoute?.cursor(at: time, raw: layer == .original) else { return }
			let center = MKMapPoint(coordinate)
			let width = MKMapPointsPerMeterAtLatitude(coordinate.latitude) * 350
			let rect = MKMapRect(x: center.x - width / 2, y: center.y - width / 2,
								 width: width, height: width)
			mapState.position = .rect(rect)
		}
		.onChange(of: walk.savedRoute?.processingVersion) { _, received in
			guard received != nil, !isExpanded, !mapState.position.positionedByUser else { return }
			restoreOverview()
		}
		.transaction { if reduceMotion { $0.animation = nil } }
	}

	private func restoreOverview() {
		mapState.position = WalkRouteMap.initialCameraPosition(for: rawRoute ?? route)
	}

	private var showsRouteStatus: Bool {
		switch routeLoadState {
		case .loading, .failed: true
		case .idle, .loaded: false
		}
	}

	@ViewBuilder
	private var routeStatusView: some View {
		switch routeLoadState {
		case .idle, .loaded:
			EmptyView()
		case .loading:
			HStack(spacing: 10) {
				ProgressView()
					.controlSize(.small)
					.frame(width: 22)
					.accessibilityHidden(true)
				Text(walk.syncStatus == .uploaded ? "Получаем маршрут…" : "Отправляем прогулку…")
			}
		case .failed:
			ViewThatFits(in: .horizontal) {
				HStack(spacing: 12) {
					routeNotice
					Spacer(minLength: 0)
					retryButton
				}
				VStack(alignment: .leading, spacing: 4) {
					routeNotice
					retryButton
				}
			}
		}
	}

	private var routeNotice: some View {
		HStack(spacing: 10) {
			Image(systemName: "icloud.slash")
				.frame(width: 22)
				.accessibilityHidden(true)
			Text(walk.syncStatus == .uploaded ? "Маршрут пока недоступен" : "Прогулка не отправлена")
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	private var retryButton: some View {
		Button(action: onRetry) {
			Text("Повторить")
				.font(.subheadline.weight(.semibold))
				.foregroundStyle(.tint)
				.frame(minHeight: 44)
		}
		.buttonStyle(.plain)
		.accessibilityLabel("Повторить синхронизацию")
	}

	private static func cardRect(for size: CGSize, insets: EdgeInsets) -> CGRect {
		let margin = max(insets.leading, insets.trailing) + 20
		let cardWidth = min(600, max(1, size.width - 2 * margin))
		let cardTop = insets.top + 60
		let cardHeight = min(cardWidth / 1.23, max(80, (size.height - cardTop - insets.bottom) * 0.42))
		return CGRect(
			x: (size.width - cardWidth) / 2,
			y: cardTop,
			width: cardWidth,
			height: cardHeight
		)
	}

	private var mapControls: some View {
		GlassEffectContainer(spacing: 15) {
			ZStack(alignment: .bottom) {
				Color.clear
					.frame(width: controlButtonSize, height: showSlider ? sliderHeight : controlButtonSize)
					.overlay {
						VerticalZoomSlider(state: mapState)
						.scaleEffect(showSliderContent ? 1 : 0.6, anchor: .bottom)
						.opacity(showSliderContent ? 1 : 0)
					}
					.clipShape(.capsule)
					.glassEffect(.regular.interactive(), in: .capsule)
					.offset(y: showSlider ? -(controlButtonSize + sliderGap) : 0)
					.allowsHitTesting(showSlider)

				expandToggleButton
					.zIndex(1)
			}
			.frame(width: controlButtonSize, height: controlsTotalHeight, alignment: .bottom)
		}
	}

	@ViewBuilder
	private func mapLayer(
		cardRect: CGRect,
		visibleRect: CGRect,
		cornerRadius: CGFloat
	) -> some View {
		if route.firstPoint == nil && rawRoute?.firstPoint == nil {
			ContentUnavailableView(
				"Маршрут недоступен",
				systemImage: "map",
				description: Text(walk.points.isEmpty ? "В этой прогулке нет записанных точек." : "Недостаточно последовательных точек для построения линии.")
			)
			.frame(width: cardRect.width, height: cardRect.height)
			.background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 28))
			.offset(x: cardRect.minX, y: cardRect.minY)
		} else {
			WalkRouteMap(
				route: route,
				strokes: strokes,
				raw: rawRoute,
				data: walk.savedRoute,
				layer: layer,
				selectedTime: selectedTime,
				state: mapState,
				mapSize: visibleRect.size
			)
			.frame(width: visibleRect.width, height: visibleRect.height)
			.clipShape(RoundedRectangle(cornerRadius: cornerRadius))
			.offset(x: visibleRect.minX, y: visibleRect.minY)
		}
	}

	private var header: some View {
		Text(walk.exampleTitle != nil ? "Прогулка · Пример" : "Прогулка")
			.font(.headline)
			.accessibilityAddTraits(.isHeader)
			.frame(maxWidth: .infinity, minHeight: 44)
			.overlay(alignment: .leading) {
				Button { dismiss() } label: {
					Image(systemName: "chevron.backward")
						.frame(width: 28, height: 32)
				}
				.buttonStyle(.glass)
				.buttonBorderShape(.circle)
				.accessibilityLabel("Назад к прогулкам")
			}
	}

	private var expandToggleButton: some View {
		Button {
			settle(expanded: !targetExpanded)
		} label: {
			Image(systemName: targetExpanded
				? "arrow.down.right.and.arrow.up.left"
				: "arrow.up.left.and.arrow.down.right"
			)
			.contentTransition(.symbolEffect(.replace))
			.frame(width: 44, height: 44)
			.contentShape(Circle())
		}
		.buttonStyle(.plain)
		.glassEffect(.regular.interactive(), in: .circle)
		.accessibilityLabel(targetExpanded ? "Свернуть карту" : "Развернуть карту")
	}

	private func settle(expanded: Bool) {
		targetExpanded = expanded
		transitionGeneration += 1
		let generation = transitionGeneration

		mapState.resizing = !reduceMotion
		if reduceMotion {
			isExpanded = expanded
			showSlider = expanded
			showSliderContent = expanded
			return
		}

		if expanded {
			withAnimation(.smooth(duration: 0.35)) {
				isExpanded = true
			} completion: {
				guard generation == transitionGeneration, targetExpanded else { return }
				mapState.finishResize()
				withAnimation(.spring(duration: 0.45, bounce: 0.2)) {
					showSlider = true
				}
				withAnimation(.easeOut(duration: 0.18).delay(0.14)) {
					showSliderContent = true
				}
			}
		} else if showSlider {
			withAnimation(.easeOut(duration: 0.08)) {
				showSliderContent = false
			}
			withAnimation(.spring(duration: 0.28, bounce: 0), completionCriteria: .removed) {
				showSlider = false
			} completion: {
				guard generation == transitionGeneration, !targetExpanded else { return }
				collapseMap(generation)
			}
		} else {
			showSliderContent = false
			collapseMap(generation)
		}
	}

	private func collapseMap(_ generation: Int) {
		withAnimation(.smooth(duration: 0.32)) {
			isExpanded = false
		} completion: {
			guard generation == transitionGeneration, !targetExpanded else { return }
			mapState.finishResize()
		}
	}

	private func statistics(_ summary: WalkRouteDTO.Summary) -> some View {
		VStack(alignment: .leading, spacing: 10) {
			LabeledContent("Расстояние", value: summary.distanceM < 1000
				? "\(Int(summary.distanceM.rounded())) м"
				: "\((summary.distanceM / 1000).formatted(.number.precision(.fractionLength(2)))) км")
			LabeledContent("Длительность", value: Duration.seconds(summary.elapsedDurationS).formatted(.time(pattern: .hourMinuteSecond)))
			LabeledContent("Время с GPS", value: Duration.seconds(summary.observedDurationS).formatted(.time(pattern: .hourMinuteSecond)))
			if let speed = summary.averageSpeedKmh {
				LabeledContent("Средняя скорость", value: "\(speed.formatted(.number.precision(.fractionLength(1)))) км/ч")
			}
		}
		.monospacedDigit()
		.padding(20)
		.background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 20))
	}

	private var dates: some View {
		VStack(alignment: .leading, spacing: 12) {
			walkDate("Начало", date: walk.startedAt)
			if let endedAt = walk.endedAt {
				Divider()
				walkDate("Завершение", date: endedAt)
			}
			#if DEBUG
			Divider()
			WalkDisclosure(title: "Данные датчиков") {
				LabeledContent("Точки GPS", value: String(walk.points.count))
				LabeledContent("События активности", value: String(walk.motionEvents.count))
				LabeledContent("Интервалы шагомера", value: String(walk.pedometerIntervals.count))
				LabeledContent("Шаги", value: walk.stepTotal.map { String($0) } ?? "Нет данных")
			}
			.font(.subheadline)
			#endif
		}
		.padding(20)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 20))
	}

	private func walkDate(_ label: LocalizedStringKey, date: Date) -> some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(label)
				.font(.subheadline)
				.foregroundStyle(.secondary)
			Text(date.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(Locale(identifier: "ru_RU"))))
		}
		.accessibilityElement(children: .combine)
	}
}

private struct VerticalZoomSlider: View {
	let state: DetailMapState
	private var progress: CGFloat { state.zoomProgress }

	@GestureState private var isGestureActive = false

	private let thumbSize: CGFloat = 16
	private let trackHeight: CGFloat = 134

	var body: some View {
		let usableHeight = trackHeight - thumbSize
		let clamped = min(1, max(0, progress))
		let thumbTravel = usableHeight * clamped

		VStack(spacing: 8) {
			Image(systemName: "plus")
				.font(.caption2.weight(.bold))
				.foregroundStyle(.secondary)

			ZStack(alignment: .bottom) {
				Capsule()
					.fill(.primary.opacity(0.2))
					.frame(width: 5, height: trackHeight)

				Capsule()
					.fill(.tint)
					.frame(width: 5, height: thumbTravel + thumbSize / 2)

				Circle()
					.fill(.white)
					.shadow(color: .black.opacity(0.22), radius: 2, y: 1)
					.frame(width: thumbSize, height: thumbSize)
					.offset(y: -thumbTravel)
			}
			.frame(width: 44, height: trackHeight, alignment: .bottom)
			.contentShape(Rectangle())
			.highPriorityGesture(
				DragGesture(minimumDistance: 0, coordinateSpace: .local)
					.updating($isGestureActive) { _, state, _ in
						state = true
					}
					.onChanged { value in
						state.dragging = true
						let raw = 1 - (value.location.y - thumbSize / 2) / usableHeight
						state.applyZoom(min(1, max(0, raw)))
					}
			)

			Image(systemName: "minus")
				.font(.caption2.weight(.bold))
				.foregroundStyle(.secondary)
		}
		.padding(.vertical, 12)
		.frame(width: 44)
		.onChange(of: isGestureActive) { _, active in
			state.dragging = active
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("Масштаб карты")
		.accessibilityValue("\(Int((clamped * 100).rounded()))%")
		.accessibilityAdjustableAction { direction in
			switch direction {
			case .increment: state.applyZoom(min(1, progress + 0.1))
			case .decrement: state.applyZoom(max(0, progress - 0.1))
			@unknown default: break
			}
		}
	}
}

@Observable
private final class DetailMapState {
	let scale = MapZoomScale()
	var position: MapCameraPosition
	var resizing = false
	private(set) var zoomProgress: CGFloat = 0.5
	@ObservationIgnored var dragging = false
	@ObservationIgnored private(set) var latest: MapCameraUpdateContext?

	init(route: WalkRoute) {
		position = WalkRouteMap.initialCameraPosition(for: route)
	}

	func receive(_ context: MapCameraUpdateContext) {
		latest = context
		if !resizing { syncZoom() }
	}

	func finishResize() {
		resizing = false
		syncZoom()
	}

	private func syncZoom() {
		guard !dragging, let camera = latest?.camera else { return }
		zoomProgress = scale.progress(for: camera.distance)
	}

	func applyZoom(_ progress: CGFloat) {
		guard var camera = latest?.camera else { return }
		zoomProgress = progress
		camera.distance = scale.distance(for: progress)
		position = .camera(camera)
	}
}

private struct MapZoomScale {
	let minDistance: Double
	let maxDistance: Double

	init(minDistance: Double = 400, maxDistance: Double = 25_000) {
		self.minDistance = max(10, minDistance)
		self.maxDistance = max(self.minDistance * 2, maxDistance)
	}

	func distance(for progress: CGFloat) -> Double {
		let t = Double(min(1, max(0, progress)))
		return maxDistance * pow(minDistance / maxDistance, t)
	}

	func progress(for distance: Double) -> CGFloat {
		let clamped = min(maxDistance, max(minDistance, distance))
		let ratio = (log(maxDistance) - log(clamped)) / (log(maxDistance) - log(minDistance))
		return CGFloat(min(1, max(0, ratio)))
	}
}

private struct WalkRouteMap: View {
	let route: WalkRoute
	let strokes: [RouteStroke]
	let raw: WalkRoute?
	let data: WalkRouteDTO?
	let layer: TrackLayer
	let selectedTime: Date?
	@Bindable var state: DetailMapState
	let mapSize: CGSize
	@State private var leftFlags: Set<Int> = []

	private func placeFlags(in rect: MKMapRect) {
		guard rect.width > 0, rect.height > 0, let stops = data?.stops else { return }
		let positions = stops.enumerated().compactMap { index, stop -> (Int, CGFloat, CGFloat)? in
			guard let coordinate = point(stop.coordinate) else { return nil }
			let p = MKMapPoint(coordinate)
			guard rect.contains(p) else { return nil }
			return (index, (p.x - rect.minX) / rect.width * mapSize.width,
					(p.y - rect.minY) / rect.height * mapSize.height)
		}.sorted { $0.1 < $1.1 }
		var left = Set<Int>()
		for (i, position) in positions.enumerated() {
			let (index, x, y) = position
			if x > mapSize.width - 80 {
				left.insert(index)
			} else if x > 80 {
				for other in positions.dropFirst(i + 1) {
					if other.1 - x > 78 { break }
					if abs(other.2 - y) < 33 {
						left.insert(index)
						break
					}
				}
			}
		}
		if leftFlags != left { leftFlags = left }
	}

	var body: some View {
		Map(
			position: $state.position,
			bounds: MapCameraBounds(
				minimumDistance: state.scale.minDistance,
				maximumDistance: state.scale.maxDistance
			)
		) {
			if let raw {
				let originals = raw.polylines
				ForEach(originals.indices, id: \.self) { i in
					MapPolyline(originals[i]).stroke(.gray.opacity(0.85), style: StrokeStyle(lineWidth: 4, dash: [7,4]))
				}
				let rejected = data?.rejectedPoints ?? []
				ForEach(rejected.indices, id: \.self) { i in
					if let c = point(rejected[i].coordinate) {
						Annotation("Исключено", coordinate: c) {
							Image(systemName: "xmark.circle.fill").foregroundStyle(.white, .red).font(.title3)
						}.annotationTitles(.hidden)
					}
				}
			}
			if layer != .original {
				if strokes.isEmpty, let first = route.firstPoint {
					Marker("Точка прогулки", coordinate: first)
				}
				ForEach(strokes.indices, id: \.self) { index in
					MapPolyline(strokes[index].line).stroke(strokes[index].gradient, lineWidth: 2.5)
				}
				let stops = data?.stops ?? []
				ForEach(stops.indices, id: \.self) { i in
					if let c = point(stops[i].coordinate) {
						Annotation("Остановка", coordinate: c, anchor: StopFlag.anchor) {
							StopFlag(duration: stops[i].durationS, left: leftFlags.contains(i))
						}.annotationTitles(.hidden)
					}
				}
			}
			if let c = data?.cursor(at: selectedTime, raw: layer == .original) {
				Annotation("Выбранная точка", coordinate: c) {
					Circle().fill(.blue).frame(width: 17, height: 17).overlay(Circle().stroke(.white, lineWidth: 3)).shadow(radius: 3)
				}.annotationTitles(.hidden)
			}
		}
		// Значки заведений могут целиком закрыть короткий участок трека.
		.mapStyle(.standard(pointsOfInterest: .excludingAll))
		.onMapCameraChange(frequency: .onEnd) { context in
			state.receive(context)
			if !state.resizing { placeFlags(in: context.rect) }
		}
		.onChange(of: state.resizing) { _, resizing in
			if !resizing, let rect = state.latest?.rect { placeFlags(in: rect) }
		}
	}

	static func initialCameraPosition(for route: WalkRoute) -> MapCameraPosition {
		let baseRect: MKMapRect
		let lines = route.polylines
		if let firstLine = lines.first {
			var bounds = firstLine.boundingMapRect
			for line in lines.dropFirst() {
				bounds = bounds.union(line.boundingMapRect)
			}
			let dx = max(500, bounds.width * 0.16)
			let dy = max(500, bounds.height * 0.18)
			baseRect = bounds.insetBy(dx: -dx, dy: -dy)
		} else if let point = route.firstPoint {
			let center = MKMapPoint(point)
			let span = MKMapPointsPerMeterAtLatitude(point.latitude) * 300
			baseRect = MKMapRect(
				x: center.x - span / 2,
				y: center.y - span / 2,
				width: span,
				height: span
			)
		} else {
			return .automatic
		}

		return .rect(baseRect)
	}
}

#Preview {
	let walk = Walk()
	let routePoints: [GPSPoint] = [
		GPSPoint(measuredAt: walk.startedAt, latitude: 55.7570, longitude: 37.6150, horizontalAccuracy: 5.0, walk: walk),
		GPSPoint(measuredAt: walk.startedAt.addingTimeInterval(60), latitude: 55.7578, longitude: 37.6140, horizontalAccuracy: 4.5, walk: walk),
		GPSPoint(measuredAt: walk.startedAt.addingTimeInterval(120), latitude: 55.7586, longitude: 37.6130, horizontalAccuracy: 5.0, walk: walk),
		GPSPoint(measuredAt: walk.startedAt.addingTimeInterval(180), latitude: 55.7594, longitude: 37.6120, horizontalAccuracy: 6.0, walk: walk),
		GPSPoint(measuredAt: walk.startedAt.addingTimeInterval(240), latitude: 55.7602, longitude: 37.6110, horizontalAccuracy: 4.0, walk: walk)
	]
	walk.points = routePoints
	return WalkDetailView(walk: walk).environment(WalkSyncService())
}

#Preview("Маршрут с разрывом") {
	let walk = Walk()
	walk.endedAt = walk.startedAt.addingTimeInterval(430)
	let segmentCoordinates = [
		[[30.3200, 59.9302], [30.3214, 59.9305]],
		[[30.3236, 59.9314], [30.3250, 59.9317]]
	]
	let route = WalkRouteDTO(
		walkId: walk.id,
		processingVersion: 1,
		features: segmentCoordinates.map { coordinates in
			.init(geometry: .init(type: "LineString", coordinates: coordinates))
		},
		gaps: [.init(durationS: 290)],
		summary: .init(
			distanceM: 170,
			elapsedDurationS: 430,
			observedDurationS: 120,
			averageSpeedKmh: 5.1
		)
	)
	return WalkDetailView(walk: walk, route: WalkRoute(serverRoute: route)).environment(WalkSyncService())
}
