import SwiftUI

// Store normalized paths once. Moving the cursor doesn't rebuild thousands of marks.
struct SpeedPlot {
	struct Trace {
		var line = Path()
		var area = Path()
		let color: Color
	}

	let traces: [Trace]
	let peak: WalkRouteDTO.Sample?

	init(_ samples: [WalkRouteDTO.Sample], start: Date, duration: Double, raw: Bool) {
		var groups: [Trace] = []
		var previous: WalkRouteDTO.Sample?
		var maximum: WalkRouteDTO.Sample?
		for sample in samples {
			guard let speed = sample.speedKmh else { previous = nil; continue }
			if speed > (maximum?.speedKmh ?? -1) { maximum = sample }
			let color = raw ? Color.gray : Movement(sample.mode).color
			if groups.last?.color != color { groups.append(Trace(color: color)) }
			let i = groups.count - 1
			let x = sample.startedAt.timeIntervalSince(start) / duration
			let end = sample.endedAt.timeIntervalSince(start) / duration
			let y = -speed
			groups[i].area.addRect(CGRect(x: x, y: y, width: end - x, height: speed))
			if let previous, previous.endedAt == sample.startedAt, let last = previous.speedKmh {
				groups[i].line.move(to: CGPoint(x: x, y: -last))
				groups[i].line.addLine(to: CGPoint(x: x, y: y))
			} else {
				groups[i].line.move(to: CGPoint(x: x, y: y))
			}
			groups[i].line.addLine(to: CGPoint(x: end, y: y))
			previous = sample
		}
		traces = groups
		peak = maximum
	}

	func draw(in context: inout GraphicsContext, size: CGSize, maximum: Double) {
		let matrix = CGAffineTransform(translationX: 0, y: size.height)
			.scaledBy(x: size.width, y: size.height / maximum)
		for trace in traces {
			context.fill(trace.area.applying(matrix), with: .color(trace.color.opacity(0.16)))
			context.stroke(trace.line.applying(matrix), with: .color(trace.color),
						   style: StrokeStyle(lineWidth: 2, lineJoin: .round))
		}
	}
}

struct SpeedPlots {
	let events: [WalkEvents.Event]
	let raw: SpeedPlot
	let processed: SpeedPlot

	init(_ data: WalkRouteDTO, start: Date) {
		events = WalkEvents.events(data)
		let duration = max(data.summary.elapsedDurationS, 1)
		raw = SpeedPlot(data.rawTimeline ?? [], start: start, duration: duration, raw: true)
		processed = SpeedPlot(data.timeline ?? [], start: start, duration: duration, raw: false)
	}
}
