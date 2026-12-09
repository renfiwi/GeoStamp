import MapKit
import SwiftUI

struct WalkDetailView: View {
	let walk: Walk

	var body: some View {
		GeometryReader { safeArea in
			GeometryReader { proxy in
				if proxy.size.width > 0, proxy.size.height > 0 {
					WalkDetailContent(
						walk: walk,
						route: WalkRoute(points: walk.points),
						size: proxy.size,
						insets: safeArea.safeAreaInsets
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
	let size: CGSize
	let insets: EdgeInsets

	@Environment(\.dismiss) private var dismiss
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	@State private var isExpanded = false
	@State private var showSlider = false
	@State private var showSliderContent = false
	@State private var targetExpanded = false
	@State private var transitionGeneration = 0

	@State private var cameraPosition: MapCameraPosition
	@State private var lastCamera: MapCamera?
	@State private var zoomProgress: CGFloat = 0.5
	@State private var isDraggingZoom = false

	private let controlButtonSize: CGFloat = 44
	private let sliderHeight: CGFloat = 200
	private let sliderGap: CGFloat = 18
	private var controlsTotalHeight: CGFloat { controlButtonSize + sliderGap + sliderHeight }
	private let zoomScale = MapZoomScale(minDistance: 400, maxDistance: 25_000)

	init(walk: Walk, route: WalkRoute, size: CGSize, insets: EdgeInsets) {
		self.walk = walk
		self.route = route
		self.size = size
		self.insets = insets
		let cardRect = Self.cardRect(for: size, insets: insets)
		let initial = WalkRouteMap.initialCameraPosition(
			for: route,
			collapsedRect: cardRect,
			expandedSize: size,
			insets: insets
		)
		_cameraPosition = State(initialValue: initial)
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

			// Края safeArea видны как часть карты, но не принимают жесты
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
				dates
					.frame(maxWidth: cardRect.width)
					.padding(.top, 24)
					.padding(.bottom, insets.bottom + 16)
					.frame(maxWidth: .infinity)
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

			if !route.coordinates.isEmpty {
				mapControls
					.offset(
						x: controlsRightX - controlButtonSize,
						y: controlsBottomY - controlsTotalHeight
					)
			}
		}
		.frame(width: size.width, height: size.height, alignment: .topLeading)
		.clipped()
		.transaction { if reduceMotion { $0.animation = nil } }
	}

	private static func cardRect(for size: CGSize, insets: EdgeInsets) -> CGRect {
		let margin = max(insets.leading, insets.trailing) + 20
		let cardWidth = min(600, max(1, size.width - 2 * margin))
		let cardTop = insets.top + 60
		let cardHeight = min(cardWidth / 1.05, max(80, (size.height - cardTop - insets.bottom) * 0.55))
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
						VerticalZoomSlider(
							progress: zoomProgress,
							isDragging: $isDraggingZoom,
							onChange: applyZoom
						)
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

	private func handleCameraChange(_ camera: MapCamera) {
		lastCamera = camera
		guard !isDraggingZoom else { return }
		zoomProgress = zoomScale.progress(for: camera.distance)
	}

	private func applyZoom(_ newProgress: CGFloat) {
		zoomProgress = newProgress
		guard let camera = lastCamera else { return }
		cameraPosition = .camera(
			MapCamera(
				centerCoordinate: camera.centerCoordinate,
				distance: zoomScale.distance(for: newProgress),
				heading: camera.heading,
				pitch: camera.pitch
			)
		)
	}

	@ViewBuilder
	private func mapLayer(
		cardRect: CGRect,
		visibleRect: CGRect,
		cornerRadius: CGFloat
	) -> some View {
		if route.coordinates.isEmpty {
			ContentUnavailableView(
				"Маршрут недоступен",
				systemImage: "map",
				description: Text("В этой прогулке нет записанных точек.")
			)
			.frame(width: cardRect.width, height: cardRect.height)
			.background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 28))
			.offset(x: cardRect.minX, y: cardRect.minY)
		} else {
			WalkRouteMap(
				route: route,
				zoomScale: zoomScale,
				cameraPosition: $cameraPosition,
				onCameraChange: handleCameraChange
			)
			.safeAreaInset(edge: .top, spacing: 0) {
				Color.clear.frame(height: insets.top)
			}
			.safeAreaInset(edge: .bottom, spacing: 0) {
				Color.clear.frame(height: insets.bottom)
			}
			.frame(width: size.width, height: size.height)
			.mask(alignment: .topLeading) {
				RoundedRectangle(cornerRadius: cornerRadius)
					.frame(width: visibleRect.width, height: visibleRect.height)
					.offset(x: visibleRect.minX, y: visibleRect.minY)
			}
		}
	}

	private var header: some View {
		Text("Прогулка")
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
				withAnimation(.smooth(duration: 0.32)) {
					isExpanded = false
				}
			}
		} else {
			showSliderContent = false
			withAnimation(.smooth(duration: 0.32)) {
				isExpanded = false
			}
		}
	}

	private var dates: some View {
		VStack(alignment: .leading, spacing: 12) {
			walkDate("Начало", date: walk.startedAt)
			if let endedAt = walk.endedAt {
				Divider()
				walkDate("Завершение", date: endedAt)
			}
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
			Text(date.formatted(date: .long, time: .shortened))
		}
		.accessibilityElement(children: .combine)
	}
}

private struct VerticalZoomSlider: View {
	let progress: CGFloat
	@Binding var isDragging: Bool
	let onChange: (CGFloat) -> Void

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
						if !isDragging { isDragging = true }
						let raw = 1 - (value.location.y - thumbSize / 2) / usableHeight
						onChange(min(1, max(0, raw)))
					}
			)

			Image(systemName: "minus")
				.font(.caption2.weight(.bold))
				.foregroundStyle(.secondary)
		}
		.padding(.vertical, 12)
		.frame(width: 44)
		.onChange(of: isGestureActive) { _, active in
			isDragging = active
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("Масштаб карты")
		.accessibilityValue("\(Int((clamped * 100).rounded()))%")
		.accessibilityAdjustableAction { direction in
			switch direction {
			case .increment: onChange(min(1, progress + 0.1))
			case .decrement: onChange(max(0, progress - 0.1))
			@unknown default: break
			}
		}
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
	let zoomScale: MapZoomScale
	@Binding var cameraPosition: MapCameraPosition
	let onCameraChange: (MapCamera) -> Void

	var body: some View {
		let line = route.polyline
		Map(
			position: $cameraPosition,
			bounds: MapCameraBounds(
				minimumDistance: zoomScale.minDistance,
				maximumDistance: zoomScale.maxDistance
			)
		) {
			if let line {
				MapPolyline(line).stroke(.blue, lineWidth: 5)
			} else if let point = route.coordinates.first {
				Marker("Точка прогулки", coordinate: point)
			}
		}
		.onMapCameraChange(frequency: .continuous) { context in
			onCameraChange(context.camera)
		}
	}

	static func initialCameraPosition(
		for route: WalkRoute,
		collapsedRect: CGRect,
		expandedSize: CGSize,
		insets: EdgeInsets
	) -> MapCameraPosition {
		let baseRect: MKMapRect
		if let line = route.polyline {
			let bounds = line.boundingMapRect
			let dx = max(500, bounds.width * 0.1)
			let dy = max(500, bounds.height * 0.1)
			baseRect = bounds.insetBy(dx: -dx, dy: -dy)
		} else if let point = route.coordinates.first {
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

		let mapPointsPerPoint = max(
			baseRect.width / max(1, Double(collapsedRect.width)),
			baseRect.height / max(1, Double(collapsedRect.height))
		)

		let fullMapWidth = Double(expandedSize.width) * mapPointsPerPoint
		let fullMapHeight = Double(expandedSize.height) * mapPointsPerPoint

		let safeCenterX = insets.leading + (expandedSize.width - insets.leading - insets.trailing) / 2
		let safeCenterY = insets.top + (expandedSize.height - insets.top - insets.bottom) / 2
		let offsetX = Double(safeCenterX - collapsedRect.midX) * mapPointsPerPoint
		let offsetY = Double(safeCenterY - collapsedRect.midY) * mapPointsPerPoint

		let alignedRect = MKMapRect(
			x: baseRect.midX + offsetX - fullMapWidth / 2,
			y: baseRect.midY + offsetY - fullMapHeight / 2,
			width: fullMapWidth,
			height: fullMapHeight
		)
		return .rect(alignedRect)
	}
}

#Preview {
	var walk = Walk()
	let routePoints: [GPSPoint] = [
		GPSPoint(measuredAt: Date(), latitude: 55.7570, longitude: 37.6150, horizontalAccuracy: 5.0, walk: walk),
		GPSPoint(measuredAt: Date().addingTimeInterval(60), latitude: 55.7578, longitude: 37.6140, horizontalAccuracy: 4.5, walk: walk),
		GPSPoint(measuredAt: Date().addingTimeInterval(120), latitude: 55.7586, longitude: 37.6130, horizontalAccuracy: 5.0, walk: walk),
		GPSPoint(measuredAt: Date().addingTimeInterval(180), latitude: 55.7594, longitude: 37.6120, horizontalAccuracy: 6.0, walk: walk),
		GPSPoint(measuredAt: Date().addingTimeInterval(240), latitude: 55.7602, longitude: 37.6110, horizontalAccuracy: 4.0, walk: walk)
	]
	walk.points = routePoints
	return WalkDetailView(walk: walk)
}
