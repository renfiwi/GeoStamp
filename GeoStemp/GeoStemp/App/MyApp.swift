import SwiftUI
import SwiftData

@main struct MyApp: App {
	
    var body: some Scene {
        WindowGroup {
            ContentView()
		}.modelContainer(for: [Walk.self, GPSPoint.self, MotionEvent.self, PedometerInterval.self])
    }
}
