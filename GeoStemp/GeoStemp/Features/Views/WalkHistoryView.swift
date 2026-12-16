import SwiftUI
import SwiftData

struct WalkHistoryView: View {
	@Environment(\.modelContext) private var context
	let walks: [Walk]
	#if DEBUG
	@State private var importedWalk: Walk?
	@State private var importError: String?
	#endif
	
	var body: some View {
		Group {
			if walks.isEmpty {
				ContentUnavailableView(
					"Пока нет прогулок",
					systemImage: "figure.walk",
					description: Text("Завершённые прогулки появятся здесь.")
				)
			} else {
				List(walks) { walk in
					NavigationLink {
						WalkDetailView(walk: walk)
					} label: {
						VStack(alignment: .leading, spacing: 4) {
							Text(walk.startedAt.formatted(date: .long, time: .shortened))
							if walk.syncStatus != .synced {
								Text(walk.lastSyncError != nil ? "Синхронизация не завершена" :
									(walk.syncStatus == .uploaded ? "Получение маршрута" : "Ожидает отправки"))
									.font(.caption)
									.foregroundStyle(.secondary)
							}
						}
					}.swipeActions(allowsFullSwipe: false) {
						Button(role: .destructive) {
						 delete(walk)
					 } label: {
						 Image(systemName: "trash")
					 }
				 }
				}
			}
		}
		.navigationTitle("Мои прогулки")
		.navigationBarTitleDisplayMode(.inline)
		#if DEBUG
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				Button("Импорт примера", systemImage: "square.and.arrow.down") {
					do {
						importedWalk = try DebugWalkImporter.load(in: context)
					} catch {
						importError = error.localizedDescription
					}
				}
			}
		}
		.navigationDestination(item: $importedWalk) { walk in
			WalkDetailView(walk: walk)
		}
		.alert("Ошибка импорта", isPresented: Binding(
			get: { importError != nil }, set: { if !$0 { importError = nil } }
		)) {
			Button("Закрыть", role: .cancel) {}
		} message: {
			Text(importError ?? "")
		}
		#endif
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
