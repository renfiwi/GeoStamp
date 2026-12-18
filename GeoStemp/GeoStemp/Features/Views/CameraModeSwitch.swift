import SwiftUI

enum CameraMode: CaseIterable {
	case overview, navigator

	var pitch: Double { self == .overview ? 0 : 55 }
	var label: String { self == .overview ? "Вид сверху" : "Наклон 55°" }
	var symbol: String { self == .overview ? "map" : "location.north.fill" }
}

struct CameraModeSwitch: View {
	@Binding var mode: CameraMode
	@GestureState private var drag: CGFloat?
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	private let size: CGFloat = 44

	private var offset: CGFloat {
		drag ?? (mode == .overview ? 0 : size)
	}

	var body: some View {
		VStack(spacing: 0) {
			ForEach(CameraMode.allCases, id: \.self) { item in
				Image(systemName: item.symbol)
					.font(.system(size: 18, weight: .semibold))
					.foregroundStyle((offset < size / 2) == (item == .overview) ? Color.white : Color.primary)
					.frame(width: size, height: size)
			}
		}
		.background(alignment: .top) {
			Circle().fill(Color.blue.gradient)
				.padding(3)
				.frame(width: size, height: size)
				.offset(y: offset)
				.animation(reduceMotion || drag != nil ? nil : .snappy(duration: 0.26), value: offset)
		}
		.glassEffect(.regular.interactive(), in: .capsule)
		.contentShape(.capsule)
		.gesture(DragGesture(minimumDistance: 0)
			.updating($drag) { value, state, _ in
				guard abs(value.translation.height) >= 3 else { return }
				let origin = mode == .overview ? 0 : size
				state = min(size, max(0, origin + value.translation.height))
			}
			.onEnded { value in
				if abs(value.translation.height) < 3 {
					mode = value.location.y < size ? .overview : .navigator
				} else {
					let origin = mode == .overview ? 0 : size
					mode = origin + value.translation.height < size / 2 ? .overview : .navigator
				}
			})
		.sensoryFeedback(.selection, trigger: mode)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("Режим карты")
		.accessibilityValue(mode.label)
		.accessibilityAdjustableAction { direction in
			mode = direction == .increment ? .navigator : .overview
		}
		.accessibilityAction { mode = mode == .overview ? .navigator : .overview }
	}
}
