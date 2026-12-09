//
//  SwiftUIView.swift
//  GeoStemp
//
//  Created by Владислав Бритвин on 03.12.2026.
//

import SwiftUI

enum WalkState: Equatable {
	case idle
	case active
	case paused
}

struct WalkControlButton: View {
	@Binding var state: WalkState
	var onStart: () -> Void
	var onPauseToggle: () -> Void
	var onStop: () -> Void

	@Namespace private var glassNamespace

	// Чистый акцентный синий (#3B5BF6) для главного действия
	private let accentBlue = Color(red: 0.231, green: 0.357, blue: 0.965)

	var body: some View {
		GlassEffectContainer(spacing: 12) {
			HStack(spacing: 12) {
				switch state {
				case .idle:
					startButton

				case .active, .paused:
					pauseResumeButton
					stopButton
				}
			}
		}
		.animation(.spring(duration: 0.38, bounce: 0.22), value: state)
		.sensoryFeedback(.impact(weight: .medium, intensity: 0.8), trigger: state)
	}

	// MARK: - Состояние покоя: главная CTA-кнопка

	private var startButton: some View {
		Button {
			onStart()
			state = .active
		} label: {
			Label("Начать прогулку", systemImage: "figure.walk")
				.font(.headline)
				.foregroundStyle(.white)
				.frame(maxWidth: .infinity, minHeight: 54)
				.contentShape(.capsule)
		}
		.buttonStyle(.plain)
		.glassEffect(.regular.tint(accentBlue).interactive(), in: .capsule)
		.glassEffectID("primaryAction", in: glassNamespace)
		.accessibilityLabel("Начать отслеживание прогулки")
	}

	// MARK: - Активная прогулка: Пауза / Продолжить

	private var pauseResumeButton: some View {
		let isPaused = (state == .paused)

		return Button {
			onPauseToggle()
			state = isPaused ? .active : .paused
		} label: {
			Label(
				isPaused ? "Продолжить" : "Пауза",
				systemImage: isPaused ? "play.fill" : "pause.fill"
			)
			.font(.headline)
			.contentTransition(.symbolEffect(.replace))
			.frame(maxWidth: .infinity, minHeight: 54)
			.contentShape(.capsule)
		}
		.buttonStyle(.plain)
		.glassEffect(
			isPaused
				? .regular.tint(accentBlue).interactive()
				: .regular.interactive(),
			in: .capsule
		)
		.foregroundStyle(isPaused ? .white : .primary)
		.glassEffectID("primaryAction", in: glassNamespace)
	}

	// MARK: - Кнопка завершения

	private var stopButton: some View {
		Button {
			onStop()
			state = .idle
		} label: {
			Image(systemName: "stop.fill")
				.font(.title3.weight(.semibold))
				.foregroundStyle(.white)
				.frame(width: 54, height: 54)
				.contentShape(.circle)
		}
		.buttonStyle(.plain)
		.glassEffect(.regular.tint(.red).interactive(), in: .circle)
		.glassEffectID("stopAction", in: glassNamespace)
		.accessibilityLabel("Завершить прогулку")
	}
}

// MARK: - Preview (на контрастном фоне, чтобы увидеть преломление стекла)

#Preview {
	@Previewable @State var state: WalkState = .idle

	ZStack(alignment: .bottom) {
		LinearGradient(
			colors: [.blue.opacity(0.35), .teal.opacity(0.25), .indigo.opacity(0.4)],
			startPoint: .topLeading,
			endPoint: .bottomTrailing
		)
		.ignoresSafeArea()

		WalkControlButton(
			state: $state,
			onStart: {},
			onPauseToggle: {},
			onStop: {}
		)
		.padding(.horizontal, 24)
		.padding(.bottom, 32)
	}
}
