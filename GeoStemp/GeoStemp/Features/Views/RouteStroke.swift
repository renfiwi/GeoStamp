import MapKit
import SwiftUI

/// A continuous path can change color without adding a MapKit overlay per event.
struct RouteStroke {
	let line: MKPolyline
	let gradient: Gradient

	static func make(route: WalkRoute, data: WalkRouteDTO?) -> [RouteStroke] {
		guard let data, data.processingVersion >= 2, data.features.count == route.segments.count else {
			return route.polylines.map { RouteStroke(line: $0, gradient: Gradient(colors: [.blue, .blue])) }
		}

		var strokes: [RouteStroke] = []
		var coordinates: [CLLocationCoordinate2D] = []
		var changes: [(index: Int, color: Color)] = []
		var lastEnd: Date?

		func flush() {
			guard coordinates.count >= 2, let first = changes.first else { return }
			let line = MKPolyline(coordinates: coordinates, count: coordinates.count)
			let boundaries = changes.dropFirst()
			let fractions = line.locations(at: IndexSet(boundaries.map(\.index)))
			var previous = first.color
			var stops = [Gradient.Stop(color: previous, location: 0)]
			for (change, fraction) in zip(boundaries, fractions) where fraction.isFinite {
				// Adjacent stops keep a sharp boundary at the shared vertex.
				if fraction > 0 && fraction < 1 {
					stops.append(.init(color: previous, location: fraction.nextDown))
					stops.append(.init(color: change.color, location: fraction))
				}
				previous = change.color
			}
			stops.append(.init(color: previous, location: 1))
			strokes.append(RouteStroke(line: line, gradient: Gradient(stops: stops)))
			coordinates.removeAll(keepingCapacity: true)
			changes.removeAll(keepingCapacity: true)
		}

		for (index, segment) in route.segments.enumerated() {
			guard let start = segment.first else { continue }
			let event = data.features[index].properties
			if let end = coordinates.last,
			   lastEnd == nil || lastEnd != event?.startedAt ||
			   end.latitude != start.latitude || end.longitude != start.longitude {
				flush()
			}
			let color = data.color(at: index)
			if changes.last?.color != color {
				changes.append((max(0, coordinates.count - 1), color))
			}
			coordinates.append(contentsOf: segment.dropFirst(coordinates.isEmpty ? 0 : 1))
			lastEnd = event?.endedAt
		}
		flush()
		return strokes
	}
}
