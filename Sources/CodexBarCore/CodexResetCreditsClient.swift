import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public struct CodexResetCreditsClient: Sendable {
    struct Credentials: Equatable {
        let accessToken: String
        let accountID: String?
    }

    struct HTTPResponse {
        let data: Data
        let statusCode: Int
    }

    typealias CredentialsLoader = @Sendable ([String: String]) throws -> Credentials?
    typealias ResponseLoader = @Sendable (URLRequest) async throws -> HTTPResponse

    private let environment: [String: String]
    private let timeout: TimeInterval
    private let loadCredentials: CredentialsLoader
    private let loadResponse: ResponseLoader

    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        timeout: TimeInterval = 4)
    {
        self.init(
            environment: environment,
            timeout: timeout,
            loadCredentials: { environment in
                try Self.credentials(environment: environment)
            },
            loadResponse: { request in
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let response = response as? HTTPURLResponse else {
                    throw CodexResetCreditsError.invalidResponse
                }
                return HTTPResponse(data: data, statusCode: response.statusCode)
            })
    }

    init(
        environment: [String: String],
        timeout: TimeInterval,
        loadCredentials: @escaping CredentialsLoader,
        loadResponse: @escaping ResponseLoader)
    {
        self.environment = environment
        self.timeout = timeout
        self.loadCredentials = loadCredentials
        self.loadResponse = loadResponse
    }

    public func fetchAvailableCount() async throws -> Int? {
        guard let credentials = try self.loadCredentials(self.environment),
              let endpoint = URL(string: "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits")
        else {
            return nil
        }

        var request = URLRequest(
            url: endpoint,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: self.timeout)
        request.httpMethod = "GET"
        request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("CodexBar", forHTTPHeaderField: "User-Agent")
        request.setValue("codex-1", forHTTPHeaderField: "OpenAI-Beta")
        request.setValue("Codex Desktop", forHTTPHeaderField: "originator")
        if let accountID = credentials.accountID, !accountID.isEmpty {
            request.setValue(accountID, forHTTPHeaderField: "ChatGPT-Account-ID")
        }

        let response = try await self.loadResponse(request)
        guard (200 ... 299).contains(response.statusCode) else {
            throw CodexResetCreditsError.invalidResponse
        }
        return try Self.availableCount(from: response.data)
    }

    static func credentials(
        environment: [String: String],
        fileManager: FileManager = .default) throws -> Credentials?
    {
        let codexHome: URL
        if let rawPath = environment["CODEX_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawPath.isEmpty
        {
            let expandedPath = (rawPath as NSString).expandingTildeInPath
            guard (expandedPath as NSString).isAbsolutePath else { return nil }
            codexHome = URL(fileURLWithPath: expandedPath, isDirectory: true)
        } else {
            codexHome = fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent(".codex", isDirectory: true)
        }

        let authURL = codexHome.appendingPathComponent("auth.json", isDirectory: false)
        guard fileManager.fileExists(atPath: authURL.path) else { return nil }
        let data = try Data(contentsOf: authURL)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = root["tokens"] as? [String: Any],
              let accessToken = Self.string(
                  in: tokens,
                  snakeCaseKey: "access_token",
                  camelCaseKey: "accessToken")
        else {
            return nil
        }
        let accountID = Self.string(
            in: tokens,
            snakeCaseKey: "account_id",
            camelCaseKey: "accountId")
        return Credentials(accessToken: accessToken, accountID: accountID)
    }

    static func availableCount(from data: Data) throws -> Int {
        struct Payload: Decodable {
            let availableCount: Int

            private enum CodingKeys: String, CodingKey {
                case availableCount = "available_count"
            }
        }

        let count = try JSONDecoder().decode(Payload.self, from: data).availableCount
        guard count >= 0 else {
            throw CodexResetCreditsError.invalidResponse
        }
        return count
    }

    private static func string(
        in dictionary: [String: Any],
        snakeCaseKey: String,
        camelCaseKey: String) -> String?
    {
        for key in [snakeCaseKey, camelCaseKey] {
            if let value = dictionary[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        return nil
    }
}

enum CodexResetCreditsError: Error {
    case invalidResponse
}
