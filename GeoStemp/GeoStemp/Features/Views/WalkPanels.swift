import SwiftUI

struct WalkDisclosure<Content: View>: View {
	let title: String
	@ViewBuilder let content: () -> Content
	@State private var expanded = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			Button {
				withAnimation(reduceMotion ? nil : .smooth(duration: 0.28)) {
					expanded.toggle()
				}
			} label: {
				HStack {
					Text(expanded && title == "Подробнее" ? "Свернуть" : title)
					Spacer()
					Image(systemName: "chevron.down")
						.font(.caption.bold())
						.rotationEffect(.degrees(expanded ? 180 : 0))
				}
				.font(.subheadline.weight(.medium))
				.frame(minHeight: 40)
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.foregroundStyle(.tint)
			.accessibilityValue(expanded ? "Развёрнуто" : "Свёрнуто")
			if expanded {
				VStack(alignment: .leading, spacing: 12) { content() }
					.font(.subheadline)
					.monospacedDigit()
					.padding(.top, 12)
					.padding(.bottom, 4)
					.transition(.opacity.combined(with: .offset(y: -5)))
			}
		}
		.clipped()
	}
}

struct WalkEvents: View {
	struct Event {
		let time: Date
		let title: String
		let duration: Double
		let color: Color
		let gap: Bool
	}

	let rows: [Event]
	let start: Date
	@Binding var selection: Date?
	@State private var presented = false

	static func events(_ data: WalkRouteDTO) -> [Event] {
		let transport = ["cycling":"Велосипед", "automotive":"Автомобиль", "scooter":"Самокат"]
		let segments = data.features.compactMap(\.properties).map { item in
			let mode = Movement(item.mode)
			return Event(time: item.startedAt, title: transport[item.transportType ?? ""] ?? mode.title,
						 duration: item.observedDurationS, color: mode.color, gap: false)
		}
		let gaps = (data.gaps + (data.unobservedBounds ?? [])).compactMap { gap -> Event? in
			guard let date = gap.startedAt else { return nil }
			return Event(time: date, title: "Нет данных", duration: gap.durationS, color: .secondary, gap: true)
		}
		return (segments + gaps).sorted { $0.time < $1.time }
	}

	var body: some View {
		Button { presented = true } label: {
			HStack {
				Text("События").font(.headline)
				Spacer()
				Text(String(rows.count)).foregroundStyle(.secondary)
				Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.disabled(rows.isEmpty)
		.sheet(isPresented: $presented) {
			NavigationStack {
				List(rows.indices, id: \.self) { i in
					let row = rows[i]
					Button {
						selection = row.time.addingTimeInterval(row.duration / 2)
						presented = false
					} label: {
						HStack(spacing: 10) {
							Text(durationLabel(row.time.timeIntervalSince(start))).foregroundStyle(.secondary)
							Circle().fill(row.color).frame(width: 8, height: 8)
							Text(row.title)
							Spacer()
							Text(durationLabel(row.duration))
						}
						.font(.subheadline).monospacedDigit()
						.frame(minHeight: 32)
						.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
					.disabled(row.gap)
				}
				.navigationTitle("События")
				.navigationBarTitleDisplayMode(.inline)
				.toolbar {
					ToolbarItem(placement: .confirmationAction) {
						Button("Закрыть", systemImage: "xmark") { presented = false }
					}
				}
			}
			.presentationDetents([.medium, .large])
			.presentationDragIndicator(.visible)
		}
	}
}

private struct WavingFlag: Shape {
	func path(in rect: CGRect) -> Path {
		var path = Path()
		path.move(to: CGPoint(x: 0, y: 2))
		path.addCurve(to: CGPoint(x: 21, y: 2), control1: CGPoint(x: 9, y: -2), control2: CGPoint(x: 12, y: 6))
		path.addQuadCurve(to: CGPoint(x: 23, y: 4), control: CGPoint(x: 23, y: 1))
		path.addLine(to: CGPoint(x: 23, y: 17))
		path.addQuadCurve(to: CGPoint(x: 21, y: 19), control: CGPoint(x: 23, y: 18.5))
		path.addCurve(to: CGPoint(x: 0, y: 19), control1: CGPoint(x: 12, y: 23), control2: CGPoint(x: 9, y: 15))
		path.closeSubpath()
		return path.applying(.init(scaleX: rect.width / 23, y: rect.height / 21))
	}
}

struct StopFlag: View {
	let duration: Double
	let left: Bool
	// Only the dot defines the map anchor. The time label never moves it.
	static let anchor = UnitPoint(x: 0.5, y: 0.5)

	var body: some View {
		Circle().fill(.red).stroke(.white, lineWidth: 1.5)
			.frame(width: 9, height: 9)
			.overlay {
				Capsule().fill(.linearGradient(colors: [.gray, .white, .gray],
					startPoint: .leading, endPoint: .trailing))
					.frame(width: 3, height: 29).offset(y: -17)
				HStack(spacing: 5) {
					WavingFlag().fill(.linearGradient(colors: [.red, .red.opacity(0.83), .red],
						startPoint: .leading, endPoint: .trailing))
						.frame(width: 23, height: 21)
						.overlay {
							Image(systemName: "pause.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
						}
					Text(durationLabel(duration))
						.font(.caption.bold()).monospacedDigit()
						.foregroundStyle(.black)
						.padding(.horizontal, 8).frame(height: 23)
						.background(.white.opacity(0.96), in: .capsule)
						.scaleEffect(x: left ? -1 : 1, y: 1)
				}
				.fixedSize()
				.scaleEffect(x: left ? -1 : 1, y: 1)
				.visualEffect { content, proxy in content.offset(x: proxy.size.width / (left ? -2 : 2), y: -20) }
			}
			.shadow(color: .black.opacity(0.22), radius: 2, y: 1)
			.accessibilityElement(children: .ignore)
			.accessibilityLabel("Остановка, " + durationLabel(duration))
	}
}
