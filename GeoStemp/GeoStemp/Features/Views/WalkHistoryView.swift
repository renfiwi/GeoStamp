import SwiftUI
import SwiftData

struct WalkHistoryView: View {
	@Environment(\.modelContext) private var context
	let walks: [Walk]
	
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
						Text(walk.startedAt.formatted(date: .long, time: .shortened))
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
		WalkHistoryView(walks: [Walk()])
	}
}
