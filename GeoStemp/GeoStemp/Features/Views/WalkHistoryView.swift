import SwiftUI
import SwiftData

struct WalkHistoryView: View {
	@Environment(\.modelContext) private var context
	let walks: [Walk]

	var body: some View {
		List {
			Section("Пример") {
				switch ExampleWalk.moscow {
				case .success(let example):
					row(example)
				case .failure:
					Label("Не удалось открыть пример", systemImage: "exclamationmark.triangle")
				}
			}
			Section("История") {
				if walks.isEmpty {
					Text("Завершённые прогулки появятся здесь.")
						.foregroundStyle(.secondary)
				}
				ForEach(walks) { walk in
					row(walk)
						.swipeActions(allowsFullSwipe: false) {
							Button("Удалить", systemImage: "trash", role: .destructive) {
								delete(walk)
							}
						}
				}
			}
		}
		.navigationTitle("Мои прогулки")
		.navigationBarTitleDisplayMode(.inline)
	}

	private func row(_ walk: Walk) -> some View {
		NavigationLink {
			WalkDetailView(walk: walk)
		} label: {
			VStack(alignment: .leading, spacing: 4) {
				Text(walk.exampleTitle ?? walk.startedAt.formatted(
					.dateTime.day().month(.wide).year().hour().minute().locale(Locale(identifier: "ru_RU"))
				))
				if let info = walk.savedRoute?.summary {
					Text("\(distanceLabel(info.distanceM))   ·   \(durationLabel(info.elapsedDurationS))")
						.font(.subheadline).foregroundStyle(.secondary)
				}
				if walk.syncStatus != .synced {
					Text(walk.lastSyncError != nil ? "Синхронизация не завершена" :
						(walk.syncStatus == .uploaded ? "Получение маршрута" : "Ожидает отправки"))
						.font(.caption).foregroundStyle(.secondary)
				}
			}
			.padding(.vertical, 4)
		}
	}

	private func delete(_ model: Walk) {
		context.delete(model)
		do {
			try context.save()
		} catch {
			context.rollback()
			print("Ошибка удаления прогулки \(error)")
		}
	}
}

#Preview {
	NavigationStack{
		WalkHistoryView(walks: [Walk()]).environment(WalkSyncService())
	}
}
