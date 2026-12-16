//
//  WalkAPI.swift
//  GeoStemp
//
//  Created by Владислав Бритвин on 09.12.2026.
//

import Foundation

struct WalkAPI {
	private let baseURL: URL
	private let session: URLSession
	static let live: WalkAPI = {
		let local = URL(string: "http://127.0.0.1:8000")!
		var address = ProcessInfo.processInfo.environment["GEOSTEMP_API_URL"]
		#if DEBUG
		if address == nil {
			address = Bundle.main.object(forInfoDictionaryKey: "GeoStempDebugAPIURL") as? String
		}
		#endif
		if let address,
		   let url = URL(string: address), let scheme = url.scheme, ["http", "https"].contains(scheme),
		   url.host != nil {
			return WalkAPI(baseURL: url)
		}
		return WalkAPI(baseURL: local)
	}()

	init(baseURL: URL, session: URLSession = .shared) {
		self.baseURL = baseURL
		self.session = session
	}

	func checkHealth() async throws {
		let request = WalkEndpoint.health.makeRequest(baseURL: baseURL)
		let (_, response) = try await session.data(for: request)
		guard let httpResponse = response as? HTTPURLResponse else {
			throw WalkAPIError.invalidResponse
		}
		guard httpResponse.statusCode == 200 else {
			throw WalkAPIError.unexpectedStatusCode(httpResponse.statusCode)
		}

	}

	func upload(walk: WalkDTO) async throws -> Int {
		var request = WalkEndpoint.uploadWalk(walk.walk_id).makeRequest(baseURL: baseURL)
		request.setValue("application/json", forHTTPHeaderField: "Content-Type")
		request.httpBody = try walk.toJSONdata()

		let (_, response) = try await session.data(for: request)
		guard let httpResponse = response as? HTTPURLResponse else { throw WalkAPIError.invalidResponse }
		guard [200,201].contains(httpResponse.statusCode) else { throw WalkAPIError.unexpectedStatusCode(httpResponse.statusCode) }
		return httpResponse.statusCode
	}

	func fetchRoute(walkID: UUID) async throws -> Data {
		let request = WalkEndpoint.route(walkID).makeRequest(baseURL: baseURL)
		let (data, response) = try await session.data(for: request)
		guard let httpResponse = response as? HTTPURLResponse else { throw WalkAPIError.invalidResponse }
		if httpResponse.statusCode == 503,
		   let issue = try? JSONDecoder().decode(ServerIssue.self, from: data),
		   issue.detail == "Route is pending. Retry the original PUT." {
			throw WalkAPIError.routePending
		}
		guard httpResponse.statusCode == 200 else {
			throw WalkAPIError.unexpectedStatusCode(httpResponse.statusCode)
		}
		return data
	}

	private struct ServerIssue: Decodable {
		let detail: String
	}

	enum WalkAPIError: LocalizedError {
		case invalidResponse
		case unexpectedStatusCode(Int)
		case routePending

		var errorDescription: String? {
			switch self {
			case .invalidResponse: "Некорректный ответ сервера"
			case .unexpectedStatusCode(let code): "Ошибка сервера (HTTP \(code))"
			case .routePending: "Обработка не завершена"
			}
		}
	}

	private enum WalkEndpoint {
		case health
		case uploadWalk(UUID)
		case route(UUID)

		func makeRequest(baseURL: URL) -> URLRequest {
			let (method, url): (String, URL) = switch self {
			case .health:
				("GET", baseURL.appending(component: "health"))
			case .uploadWalk(let id):
				("PUT", baseURL.appending(components: "walks", id.uuidString))
			case .route(let id):
				("GET", baseURL.appending(components: "walks", id.uuidString, "route"))
			}
			var request = URLRequest(url: url)
			request.httpMethod = method
			return request
		}
	}
}
