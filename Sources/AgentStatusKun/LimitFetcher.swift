import Foundation
import AgentStatusKunCore

/// collector の `GET /api/device/llm` を取得する。
/// HTTPS は MTKG Root CA で発行されている。macOS のシステムキーチェーンで信頼済みである前提
/// （M5MyDashboard は root_ca.h で検証しているが、Mac では OS の信頼ストアに任せる）。
struct LimitFetcher {
    enum FetchError: LocalizedError {
        case invalidURL(String)
        case http(Int)

        var errorDescription: String? {
            switch self {
            case .invalidURL(let url): return L.format("error.invalid_url", url)
            case .http(let code): return L.format("error.fetch_http", code)
            }
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    func fetch(urlString: String) async throws -> LimitResponse {
        guard let url = URL(string: urlString), url.scheme != nil, url.host != nil else {
            throw FetchError.invalidURL(urlString)
        }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("AgentStatusKun", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await Self.session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw FetchError.http(http.statusCode)
        }
        return try LimitResponse.decode(data)
    }

    /// API の URL から Web UI のトップ（`https://host/`）を導く。
    static func webUIURL(fromAPI urlString: String) -> URL? {
        guard var components = URLComponents(string: urlString), components.host != nil else { return nil }
        components.path = "/"
        components.query = nil
        components.fragment = nil
        return components.url
    }
}
