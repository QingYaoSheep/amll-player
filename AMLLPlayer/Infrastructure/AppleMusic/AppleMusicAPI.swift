import Foundation
import MusicKit

@MainActor
protocol AppleMusicRequesting: AnyObject {
    func send(_ request: URLRequest) async throws -> Data
}

/// Only this transport receives official MusicKit credentials. Discovery,
/// lyric providers, artwork requests and caches never receive these credentials.
@MainActor
final class AppleMusicAPI: AppleMusicRequesting {
    private var retryAfter: Date?

    func send(_ request: URLRequest) async throws -> Data {
        guard let url = request.url, Self.allowed(url) else { throw MusicCatalogError.invalidResponse }
        if let retryAfter, retryAfter > Date() {
            throw MusicCatalogError.rateLimited(until: retryAfter)
        }
        try Task.checkCancellation()
        let response: MusicDataResponse
        do { response = try await MusicDataRequest(urlRequest: request).response() }
        catch is CancellationError { throw CancellationError() }
        catch {
            if MusicAuthorization.currentStatus != .authorized {
                throw MusicServiceError.musicPermissionDenied
            }
            if let e = error as? URLError, [.notConnectedToInternet, .timedOut, .networkConnectionLost].contains(e.code) {
                throw MusicCatalogError.offline
            }
            throw MusicServiceError.musicFailure(error.localizedDescription)
        }
        try Task.checkCancellation()
        do {
            let http = response.urlResponse
            switch http.statusCode {
            case 200 ..< 300: break
            case 401: throw MusicServiceError.musicConfiguration
            case 403: throw MusicCatalogError.forbidden
            case 404: throw MusicCatalogError.unavailable
            case 429:
                let seconds = min(3600, max(1, Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 30))
                let until = Date().addingTimeInterval(seconds)
                retryAfter = until
                throw MusicCatalogError.rateLimited(until: until)
            default: throw MusicCatalogError.invalidResponse
            }
        }
        guard response.data.count <= 8 * 1024 * 1024 else { throw MusicCatalogError.invalidResponse }
        return response.data
    }

    nonisolated static func allowed(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let allowedHosts: Set<String> = ["api.music.apple.com", "amp-api.music.apple.com"]
        return url.scheme == "https" && allowedHosts.contains(host)
            && (url.port == nil || url.port == 443) && url.user == nil && url.password == nil
            && url.fragment == nil && url.path.hasPrefix("/v1/") && !url.path.contains("..")
    }

    nonisolated static func request(_ path: String, parameters: [URLQueryItem] = [], method: String = "GET", body: Data? = nil) throws -> URLRequest {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "api.music.apple.com"
        parts.path = path
        parts.queryItems = parameters.isEmpty ? nil : parameters
        guard let url = parts.url, allowed(url) else { throw MusicCatalogError.invalidResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.httpMethod = method
        request.httpBody = body
        if body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    nonisolated static func resourcePath(_ resource: MusicResourceID, storefront: String) throws -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        guard resource.service == .appleMusic, !resource.rawValue.isEmpty,
              resource.rawValue.unicodeScalars.allSatisfy(allowed.contains), !resource.rawValue.contains(".."),
              storefront.count == 2, storefront.allSatisfy(\.isLetter) else { throw MusicCatalogError.invalidResponse }
        return resource.scope == .library
            ? "/v1/me/library/\(resource.kind.appleType)/\(resource.rawValue)"
            : "/v1/catalog/\(storefront)/\(resource.kind.appleType)/\(resource.rawValue)"
    }

    nonisolated static func next(_ value: String?, from url: URL) throws -> URL? {
        guard let value else { return nil }
        guard let next = URL(string: value, relativeTo: url)?.absoluteURL, allowed(next) else {
            throw MusicCatalogError.invalidResponse
        }
        return next
    }
}

private final class AppleMusicWebRedirectBlocker: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
                    newRequest _: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void)
    {
        completionHandler(nil)
    }
}

/// Web API transport backed by the public WebPlay bearer discovered by
/// `AppleLyricsProvider` and the shared `media-user-token` stored in Keychain.
/// Does not use `MusicKit`.
@MainActor
final class AppleMusicWebAPI: AppleMusicRequesting {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    static let expiredWebTokenMessage = String(localized: "Apple 网页登录令牌已失效，请重新网页登录。")
    private static let responseByteLimit = 8 * 1024 * 1024
    nonisolated private static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        return URLSession(configuration: config, delegate: AppleMusicWebRedirectBlocker(), delegateQueue: nil)
    }()

    private let lyricsProvider: AppleLyricsProvider
    private let transport: Transport
    private var retryAfter: Date?

    init(lyricsProvider: AppleLyricsProvider, transport: Transport? = nil) {
        self.lyricsProvider = lyricsProvider
        self.transport = transport ?? { request in
            let (data, response) = try await Self.defaultSession.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw MusicCatalogError.invalidResponse
            }
            return (data, http)
        }
    }

    func ensurePublicCatalogAvailable() async throws {
        do {
            _ = try await lyricsProvider.bearer()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw MusicServiceError.musicFailure(error.localizedDescription)
        }
    }

    func send(_ request: URLRequest) async throws -> Data {
        try await send(request, allowBearerRetry: true)
    }

    private func send(_ request: URLRequest, allowBearerRetry: Bool) async throws -> Data {
        guard let url = request.url, AppleMusicAPI.allowed(url),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            throw MusicCatalogError.invalidResponse
        }
        components.host = "amp-api.music.apple.com"
        guard let rewrittenURL = components.url, AppleMusicAPI.allowed(rewrittenURL) else {
            throw MusicCatalogError.invalidResponse
        }
        if let retryAfter, retryAfter > Date() {
            throw MusicCatalogError.rateLimited(until: retryAfter)
        }
        let isPrivate = rewrittenURL.path.hasPrefix("/v1/me/")
        let mediaToken = try? lyricsProvider.credentials.optionalMediaToken()
        if isPrivate, mediaToken == nil {
            throw MusicCatalogError.signInRequired
        }
        try Task.checkCancellation()
        let bearerInfo: AppleBearerInfo
        do {
            bearerInfo = try await lyricsProvider.bearer()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw MusicServiceError.musicFailure(error.localizedDescription)
        }
        var outgoing = URLRequest(url: rewrittenURL)
        outgoing.httpMethod = request.httpMethod ?? "GET"
        outgoing.httpBody = request.httpBody
        outgoing.timeoutInterval = request.timeoutInterval > 0 ? request.timeoutInterval : 20
        outgoing.allHTTPHeaderFields = request.allHTTPHeaderFields
        outgoing.setValue("Bearer \(bearerInfo.token)", forHTTPHeaderField: "Authorization")
        outgoing.setValue(bearerInfo.origin, forHTTPHeaderField: "Origin")
        outgoing.setValue(bearerInfo.origin + "/", forHTTPHeaderField: "Referer")
        outgoing.setValue("application/json", forHTTPHeaderField: "Accept")
        if let mediaToken {
            outgoing.setValue(mediaToken, forHTTPHeaderField: "Media-User-Token")
        }
        let (data, http) = try await performTransport(outgoing)
        try Task.checkCancellation()
        switch http.statusCode {
        case 200 ..< 300:
            guard data.count <= Self.responseByteLimit else { throw MusicCatalogError.invalidResponse }
            return data
        case 401:
            let canRefreshBearer = allowBearerRetry && ((try? lyricsProvider.credentials.manualToken()) == nil)
            if !isPrivate {
                if canRefreshBearer {
                    do {
                        _ = try await lyricsProvider.bearer(force: true)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        throw MusicServiceError.musicFailure(LyricsError.bearer.localizedDescription)
                    }
                    return try await send(request, allowBearerRetry: false)
                }
                throw MusicServiceError.musicFailure(LyricsError.bearer.localizedDescription)
            }
            let probeStatus = try await probePublicCatalogStatus(using: bearerInfo)
            if probeStatus == 401, canRefreshBearer {
                do {
                    _ = try await lyricsProvider.bearer(force: true)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw MusicServiceError.musicFailure(LyricsError.bearer.localizedDescription)
                }
                return try await send(request, allowBearerRetry: false)
            }
            if (200 ..< 300).contains(probeStatus) {
                throw MusicServiceError.musicFailure(Self.expiredWebTokenMessage)
            }
            throw MusicServiceError.musicFailure(LyricsError.account.localizedDescription)
        case 403:
            throw MusicCatalogError.forbidden
        case 404:
            throw MusicCatalogError.unavailable
        case 429:
            let rawRetry = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 30
            let seconds = min(3600.0, max(1.0, rawRetry))
            let until = Date().addingTimeInterval(seconds)
            retryAfter = until
            throw MusicCatalogError.rateLimited(until: until)
        default:
            throw MusicCatalogError.invalidResponse
        }
    }

    private func probePublicCatalogStatus(using bearerInfo: AppleBearerInfo) async throws -> Int {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "amp-api.music.apple.com"
        components.path = "/v1/catalog/us/search"
        components.queryItems = [
            URLQueryItem(name: "types", value: "songs"),
            URLQueryItem(name: "limit", value: "1"),
            URLQueryItem(name: "term", value: "test"),
        ]
        guard let probeURL = components.url else {
            throw MusicCatalogError.invalidResponse
        }
        var probe = URLRequest(url: probeURL)
        probe.timeoutInterval = 15
        probe.httpMethod = "GET"
        probe.setValue("Bearer \(bearerInfo.token)", forHTTPHeaderField: "Authorization")
        probe.setValue(bearerInfo.origin, forHTTPHeaderField: "Origin")
        probe.setValue(bearerInfo.origin + "/", forHTTPHeaderField: "Referer")
        probe.setValue("application/json", forHTTPHeaderField: "Accept")
        let (_, response) = try await performTransport(probe)
        return response.statusCode
    }

    private func performTransport(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        do {
            let result = try await transport(request)
            try Task.checkCancellation()
            return result
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as MusicCatalogError {
            throw error
        } catch let error as MusicServiceError {
            throw error
        } catch let error as URLError {
            if [.notConnectedToInternet, .timedOut, .networkConnectionLost].contains(error.code) {
                throw MusicCatalogError.offline
            }
            throw MusicServiceError.musicFailure(error.localizedDescription)
        } catch {
            throw MusicServiceError.musicFailure(error.localizedDescription)
        }
    }
}

/// Routes Apple Music REST requests between `AppleMusicWebAPI` and official
/// `AppleMusicAPI` according to the active `AppleMusicConnectionMode`.
@MainActor
final class AppleMusicRoutingAPI: AppleMusicRequesting {
    private let mode: @MainActor () -> AppleMusicConnectionMode
    private let webAPI: any AppleMusicRequesting
    private let musicKitAPI: any AppleMusicRequesting

    init(
        mode: @escaping @MainActor () -> AppleMusicConnectionMode,
        webAPI: any AppleMusicRequesting,
        musicKitAPI: any AppleMusicRequesting
    ) {
        self.mode = mode
        self.webAPI = webAPI
        self.musicKitAPI = musicKitAPI
    }

    func send(_ request: URLRequest) async throws -> Data {
        switch mode() {
        case .webAlternative:
            try await webAPI.send(request)
        case .musicKit:
            try await musicKitAPI.send(request)
        }
    }
}

extension MusicCatalogKind {
    var appleType: String {
        switch self {
        case .track: "songs"
        case .album: "albums"
        case .artist: "artists"
        case .playlist: "playlists"
        case .station: "stations"
        case .musicVideo: "music-videos"
        }
    }

    static func apple(_ type: String) -> Self? {
        allCases.first { $0.appleType == type.replacingOccurrences(of: "library-", with: "") }
    }
}
