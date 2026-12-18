//
//  LocationService.swift
//  GeoStemp
//
//  Created by Владислав Бритвин on 02.12.2026.
//

import Foundation
import CoreLocation

@MainActor
final class LocationService: NSObject, @preconcurrency CLLocationManagerDelegate {
	private let manager = CLLocationManager()
	private var onLocations: (([CLLocation]) -> Void)?
	
	private var pendingCenter: ((CLLocation) -> Void)?

	override init() {
		super.init()
		manager.delegate = self
		manager.pausesLocationUpdatesAutomatically = false
	}
	
	var authorizationStatus: CLAuthorizationStatus {
		manager.authorizationStatus
	}
	
	func requestPermissionIfNeeded() {
		guard manager.authorizationStatus == .notDetermined else { return }
		manager.requestWhenInUseAuthorization()
	}
	
	// Share a fix with an active recording. A centering request never starts a walk.
	func requestCenter(_ action: @escaping (CLLocation) -> Void) {
		pendingCenter = action
		updateTracking()
	}

	func cancelCenter() {
		pendingCenter = nil
	}

	func startRecording(onLocations: @escaping ([CLLocation]) -> Void ) {
		self.onLocations = onLocations
		updateTracking()
	}
	
	func stopRecording() {
		onLocations = nil
		updateTracking()
	}
	
	func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
		updateTracking()
	}
	
	func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
		onLocations?(locations)
		if let fix = locations.last, fix.horizontalAccuracy >= 0,
		   abs(fix.timestamp.timeIntervalSinceNow) < 15 {
			let action = pendingCenter
			pendingCenter = nil
			action?(fix)
		}
	}

	func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
		pendingCenter = nil
		print("Core Location: \(error.localizedDescription)")
	}
	
	private func updateTracking() {
		let authorized = authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways
		
		manager.allowsBackgroundLocationUpdates = authorized && onLocations != nil
		if authorized && onLocations != nil {
			manager.startUpdatingLocation()
		} else {
			manager.stopUpdatingLocation()
			if authorized && pendingCenter != nil { manager.requestLocation() }
		}
	}
}
