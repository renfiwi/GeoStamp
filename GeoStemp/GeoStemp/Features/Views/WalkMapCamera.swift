import MapKit
import SwiftUI

@Observable
final class WalkMapCamera {
	var position: MapCameraPosition = .automatic
	private(set) var mode: CameraMode = .navigator
	@ObservationIgnored var visibleCamera: MapCamera?
	var reduceMotion = false

	func select(_ next: CameraMode) {
		guard mode != next else { return }
		mode = next
		guard var view = visibleCamera else { return }
		view.pitch = mode.pitch
		move(to: .camera(view))
	}

	func center(on fix: CLLocation) {
		let distance = visibleCamera?.distance ?? 700
		move(to: .camera(MapCamera(centerCoordinate: fix.coordinate,
			distance: distance > 10_000 ? 700 : distance, heading: 0, pitch: mode.pitch)))
	}

	func showRoute(_ bounds: MKMapRect) {
		mode = .overview
		move(to: .rect(bounds.insetBy(dx: -500, dy: -500)))
	}

	private func move(to next: MapCameraPosition) {
		withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { position = next }
	}
}
