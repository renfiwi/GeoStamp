import SwiftUI
import Charts
import MapKit

extension Walk {
	var exampleTitle: String? {
		#if DEBUG
		switch id.uuidString {
		case "00000000-0000-0000-0000-000000000385": "Смешанный маршрут"
		case "8406A1E2-274D-4C0C-913C-F91BFE112502": "Стромынка — Алексеевская"
		default: nil
		}
		#else
		nil
		#endif
	}
}

func durationLabel(_ value: Double) -> String {
	let seconds = Int(value.rounded())
	if seconds >= 3600 { return String(format: "%d:%02d:%02d", seconds/3600, seconds/60%60, seconds%60) }
	return String(format: "%d:%02d", seconds/60, seconds%60)
}

func distanceLabel(_ value: Double) -> String {
	value < 1000 ? "\(Int(value.rounded())) м" : String(format: "%.2f км", value / 1000).replacingOccurrences(of: ".", with: ",")
}

func speedLabel(_ value: Double?) -> String {
	guard let value else { return "—" }
	return String(format: "%.1f км/ч", value).replacingOccurrences(of: ".", with: ",")
}

func point(_ pair: [Double]) -> CLLocationCoordinate2D? {
	guard pair.count == 2 else { return nil }
	let c = CLLocationCoordinate2D(latitude: pair[1], longitude: pair[0])
	return CLLocationCoordinate2DIsValid(c) ? c : nil
}

enum TrackLayer: String, CaseIterable {
	case processed = "Маршрут", original = "GPS", comparison = "Сравнение"
}

enum Movement: String, CaseIterable {
	case walking, transport, stopped, unknown
	init(_ value: String?) { self = Self(rawValue: value ?? "") ?? .unknown }
	var title: String {
		switch self {
		case .walking: "Пешком"
		case .transport: "Транспорт"
		case .stopped: "Остановка"
		case .unknown: "Не определено"
		}
	}
	var color: Color {
		switch self {
		case .walking: .teal
		case .transport: .indigo
		case .stopped: .orange
		case .unknown: .gray
		}
	}
}

extension WalkRouteDTO {
	func color(at index: Int) -> Color {
		guard features.indices.contains(index), processingVersion >= 2 else { return .blue }
		return Movement(features[index].properties?.mode).color
	}

	func sample(at time: Date, raw: Bool) -> Sample? {
		let items = (raw ? rawTimeline : timeline) ?? []
		var lo = 0, hi = items.count
		while lo < hi {
			let mid = (lo + hi) / 2
			if items[mid].endedAt <= time { lo = mid + 1 } else { hi = mid }
		}
		guard lo < items.count, items[lo].startedAt <= time else { return nil }
		return items[lo]
	}

	func cursor(at time: Date?, raw: Bool) -> CLLocationCoordinate2D? {
		guard let time, let item = sample(at: time, raw: raw),
			  let a = point(item.startCoordinate), let b = point(item.endCoordinate) else { return nil }
		let ratio = time.timeIntervalSince(item.startedAt) / item.endedAt.timeIntervalSince(item.startedAt)
		return .init(latitude: a.latitude + ratio * (b.latitude - a.latitude),
					 longitude: a.longitude + ratio * (b.longitude - a.longitude))
	}
}

struct WalkAnalysis: View {
	let data: WalkRouteDTO
	let start: Date
	@Binding var layer: TrackLayer
	@Binding var selection: Date?
	private var info: WalkRouteDTO.Summary { data.summary }
	private var modes: [Movement] {
		Movement.allCases.filter { (info.byMode?[$0.rawValue]?.observedDurationS ?? 0) > 0 }
	}

	var body: some View {
		Picker("Вид маршрута", selection: $layer) {
			ForEach(TrackLayer.allCases, id: \.self) { Text($0.rawValue).tag($0) }
		}.pickerStyle(.segmented)
		if layer != .processed {
			HStack {
				Label("Исходный GPS", systemImage: "line.diagonal").foregroundStyle(.secondary)
				Spacer()
				Label("Исключено · \(data.rejectedPoints?.count ?? 0)", systemImage: "xmark.circle.fill").foregroundStyle(.red)
			}.font(.caption.weight(.medium))
		}
		if layer != .original {
			HStack(spacing: 12) {
				ForEach(modes, id: \.self) { mode in
					HStack(spacing: 4) {
						Circle().fill(mode.color).frame(width: 8, height: 8)
						Text(mode.title)
					}
				}
			}.font(.caption.weight(.medium)).minimumScaleFactor(0.7)
		}
		if !(data.timeline ?? []).isEmpty || !(data.rawTimeline ?? []).isEmpty {
			speedChart
		}
		if layer != .processed { exclusions }
		HStack(spacing: 8) {
			metric("Дистанция", distanceLabel(info.distanceM))
			metric("Время", durationLabel(info.elapsedDurationS))
			metric("Шаги", info.stepCount.map { String($0) } ?? "—")
		}
		VStack(alignment: .leading, spacing: 12) {
			Text("Движение").font(.headline)
			ForEach(modes, id: \.self) { mode in
				if let entry = info.byMode?[mode.rawValue] {
					HStack {
						Circle().fill(mode.color).frame(width: 9, height: 9)
						Text(mode.title)
						Spacer()
						if mode != .stopped { Text(distanceLabel(entry.distanceM)).foregroundStyle(.secondary) }
						Text(durationLabel(entry.observedDurationS)).frame(minWidth: 48, alignment: .trailing)
					}
				}
			}
			Divider()
			LabeledContent("В движении", value: durationLabel(info.movingDurationS ?? 0))
			LabeledContent("Средняя в движении", value: speedLabel(info.movingAverageSpeedKmh))
			LabeledContent("Средняя с остановками", value: speedLabel(info.averageSpeedKmh))
			LabeledContent("Время с GPS", value: durationLabel(info.observedDurationS))
			LabeledContent("Без данных", value: durationLabel(info.missingDurationS ?? 0))
			LabeledContent("Остановки", value: String(data.stops?.count ?? 0))
		}.panel()
		events
	}

	private func metric(_ label: String, _ value: String) -> some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(label).font(.caption).foregroundStyle(.secondary)
			Text(value).font(.title3.bold()).monospacedDigit()
		}.lineLimit(1).minimumScaleFactor(0.65)
			.frame(maxWidth: .infinity, alignment: .leading).padding(12)
			.background(.fill.tertiary, in: .rect(cornerRadius: 16))
	}

	private var speedChart: some View {
		let raw = layer == .processed ? [] : data.rawTimeline ?? []
		let processed = layer == .original ? [] : data.timeline ?? []
		let end = start.addingTimeInterval(max(1, info.elapsedDurationS))
		let strideSeconds = [1, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 14400]
			.first { Double($0) * 4 >= info.elapsedDurationS } ?? max(1, Int(info.elapsedDurationS/3))
		let ticks = stride(from: 0, to: max(1, Int(info.elapsedDurationS)), by: strideSeconds)
			.map { start.addingTimeInterval(Double($0)) }
		return VStack(alignment: .leading, spacing: 10) {
			HStack {
				Text("Скорость").font(.headline)
				Spacer()
				if let selection {
					Text(durationLabel(selection.timeIntervalSince(start)))
					let sample = data.sample(at: selection, raw: layer == .original)
					Text(sample == nil ? "Нет данных" : speedLabel(sample?.speedKmh)).bold()
				} else { Text("км/ч").foregroundStyle(.secondary) }
				Button {
					let series = layer == .original ? raw : processed
					if selection != nil { selection = nil }
					else if let peak = series.max(by: { ($0.speedKmh ?? 0) < ($1.speedKmh ?? 0) }) {
						selection = peak.startedAt.addingTimeInterval(peak.endedAt.timeIntervalSince(peak.startedAt)/2)
					}
				} label: {
					Image(systemName: selection == nil ? "scope" : "xmark.circle.fill")
						.frame(width: 26, height: 26)
				}.accessibilityLabel(selection == nil ? "Показать пик скорости" : "Снять выделение")
				.disabled(processed.isEmpty && layer != .original && selection == nil)
			}
			Chart {
				trace(raw, original: true)
				trace(processed, original: false)
				if let selection {
					RuleMark(x: .value("Время", selection)).foregroundStyle(.secondary).lineStyle(.init(dash: [4,3]))
				}
			}
			.chartXScale(domain: start...end)
			.chartYScale(domain: .automatic(includesZero: true))
			.chartXAxis {
				AxisMarks(values: ticks) { tick in
					AxisGridLine()
					AxisValueLabel {
						if let date = tick.as(Date.self) { Text(durationLabel(date.timeIntervalSince(start))) }
					}
				}
			}
			.chartXSelection(value: $selection)
			.frame(height: 124)
			if layer == .comparison && selection == nil {
				HStack {
					Text("Пик GPS · " + speedLabel(raw.compactMap(\.speedKmh).max()))
					Spacer()
					Text("После · " + speedLabel(processed.compactMap(\.speedKmh).max()))
				}.font(.caption.weight(.medium)).minimumScaleFactor(0.7)
			}
			if layer == .comparison, let selection {
				LabeledContent("Исходная скорость", value: speedLabel(data.sample(at: selection, raw: true)?.speedKmh))
			}
		}.panel()
	}

	@ChartContentBuilder
	private func trace(_ items: [WalkRouteDTO.Sample], original: Bool) -> some ChartContent {
		ForEach(items.indices, id: \.self) { i in
			let s = items[i]
			let color = original ? Color.gray : Movement(s.mode).color
			if let speed = s.speedKmh {
				RectangleMark(xStart: .value("Начало", s.startedAt), xEnd: .value("Конец", s.endedAt),
							  yStart: .value("Ноль", 0.0), yEnd: .value("км/ч", speed))
					.foregroundStyle(color.opacity(0.16))
				RuleMark(xStart: .value("Начало", s.startedAt), xEnd: .value("Конец", s.endedAt), y: .value("км/ч", speed))
					.foregroundStyle(color).lineStyle(.init(lineWidth: 3))
				if i > 0, items[i-1].endedAt == s.startedAt, let previous = items[i-1].speedKmh {
					RuleMark(x: .value("Начало", s.startedAt), yStart: .value("Было", previous), yEnd: .value("Стало", speed))
						.foregroundStyle(color).lineStyle(.init(lineWidth: 2))
				}
			}
		}
	}

	@ViewBuilder private var exclusions: some View {
		if let rejected = data.rejectedPoints?.sorted(by: { $0.measuredAt < $1.measuredAt }), !rejected.isEmpty {
			VStack(alignment: .leading, spacing: 10) {
				Text("Исключённые точки").font(.headline)
				ForEach(rejected.indices, id: \.self) { i in
					let p = rejected[i]
					let reason = ["spike":"Скачок GPS", "poor_accuracy":"Низкая точность", "duplicate_time":"Повтор времени"][p.reason] ?? p.reason
					LabeledContent(reason, value: durationLabel(p.measuredAt.timeIntervalSince(start)))
				}
			}.panel()
		}
	}

	private var events: some View {
		let rows = data.features.compactMap(\.properties).map { item in
			let title = ["cycling":"Велосипед", "automotive":"Автомобиль", "scooter":"Самокат"][item.transportType ?? ""] ?? Movement(item.mode).title
			return (item.startedAt, title, item.observedDurationS, Movement(item.mode).color)
		} + (data.gaps + (data.unobservedBounds ?? [])).compactMap { gap -> (Date,String,Double,Color)? in
			guard let date = gap.startedAt else { return nil }
			return (date, "Нет данных", gap.durationS, .secondary)
		}
		let ordered = rows.sorted { $0.0 < $1.0 }
		return VStack(alignment: .leading, spacing: 12) {
			Text("События").font(.headline)
			ForEach(ordered.indices, id: \.self) { i in
				let row = ordered[i]
				HStack {
					Text(durationLabel(row.0.timeIntervalSince(start))).foregroundStyle(.secondary)
					Circle().fill(row.3).frame(width: 8, height: 8)
					Text(row.1)
					Spacer()
					Text(durationLabel(row.2))
				}
			}
		}.panel()
	}
}

private extension View {
	func panel() -> some View {
		font(.subheadline).monospacedDigit().padding(16)
			.background(.fill.tertiary, in: .rect(cornerRadius: 20))
	}
}
