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
	}
	
	func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
		print("Core Location: \(error.localizedDescription)")
	}
	
	private func updateTracking() {
		let authorized = authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways
		
		if onLocations != nil && authorized {
			manager.allowsBackgroundLocationUpdates = true
			manager.startUpdatingLocation()
		} else {
			manager.stopUpdatingLocation()
			manager.allowsBackgroundLocationUpdates = false
		}
	}
}
