import Foundation
import Observation
import CryptoKit
import Security

enum CredentialScope: String, CaseIterable, Identifiable, Codable {
    case otherDevices
    case deviceType
    case device

    var id: String { rawValue }

    var title: String {
        switch self {
        case .otherDevices: "Sonstige Geräte (Fallback)"
        case .deviceType: "Gerätetypen"
        case .device: "Einzelne Geräte"
        }
    }
}

struct CredentialRule: Identifiable, Hashable, Codable {
    let id: UUID
    var scope: CredentialScope
    var targets: Set<String>
    var username: String
    var password: String

    init(
        id: UUID = UUID(),
        scope: CredentialScope,
        targets: Set<String> = [],
        username: String = "",
        password: String = ""
    ) {
        self.id = id
        self.scope = scope
        self.targets = targets
        self.username = username
        self.password = password
    }
}

@Observable
final class CredentialsStore {
    private(set) var rules: [CredentialRule] = []
    private(set) var revision = 0

    private let keychainService = "com.voodoo2man.shelly-studio"
    private let keychainAccount = "credential-rules"

    init() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let savedRules = try? JSONDecoder().decode([CredentialRule].self, from: data) else {
            return
        }
        rules = savedRules
    }

    func apply(rules: [CredentialRule]) throws {
        let data = try JSONEncoder().encode(rules)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        let updates: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, updates as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw KeychainSaveError(status: status)
        }
        self.rules = rules
        revision += 1
    }

    private struct KeychainSaveError: LocalizedError {
        let status: OSStatus

        var errorDescription: String? {
            "Der macOS-Schlüsselbund hat das Speichern abgelehnt (Fehler \(status))."
        }
    }

    func credentials(for device: ShellyDevice) -> (username: String?, password: String?) {
        let specific = rules.last { rule in
            rule.scope == .device
                && [device.host, device.id, device.name].contains { identity in
                    rule.targets.contains {
                        $0.localizedCaseInsensitiveCompare(identity) == .orderedSame
                    }
                }
        }
        let byType = rules.last {
            $0.scope == .deviceType
                && $0.targets.contains {
                    $0.localizedCaseInsensitiveCompare(device.model) == .orderedSame
                }
        }
        let fallback = rules.last { $0.scope == .otherDevices }
        let match = specific ?? byType ?? fallback
        guard let match else { return (nil, nil) }
        return (match.username.isEmpty ? nil : match.username,
                match.password.isEmpty ? nil : match.password)
    }

    func credentials(forHost host: String, modelHint: String? = nil) -> (username: String?, password: String?) {
        let specific = rules.last {
            $0.scope == .device
                && $0.targets.contains { $0.localizedCaseInsensitiveCompare(host) == .orderedSame }
        }
        let normalizedHint = modelHint?.filter { $0.isLetter || $0.isNumber }.lowercased() ?? ""
        let byType = rules.last { rule in
            guard rule.scope == .deviceType else { return false }
            return !normalizedHint.isEmpty && rule.targets.contains { value in
                let target = value.filter { $0.isLetter || $0.isNumber }.lowercased()
                return !target.isEmpty
                    && (normalizedHint.contains(target) || target.contains(normalizedHint))
            }
        }
        let fallback = rules.last { $0.scope == .otherDevices }
        guard let match = specific ?? byType ?? fallback else { return (nil, nil) }
        return (match.username.isEmpty ? nil : match.username,
                match.password.isEmpty ? nil : match.password)
    }
}

private actor ShellyRequestRateLimiter {
    private var nextRequest: [String: ContinuousClock.Instant] = [:]
    private var cooldownUntil: [String: ContinuousClock.Instant] = [:]
    private var clock = ContinuousClock()

    func waitTurn(for host: String, interactive: Bool = false) async {
        let now = clock.now
        let cooldown = cooldownUntil[host] ?? now
        let scheduled = interactive
            ? max(now, cooldown)
            : max(max(now, nextRequest[host] ?? now), cooldown)
        if !interactive {
            nextRequest[host] = scheduled.advanced(by: .milliseconds(750))
        }
        try? await clock.sleep(until: scheduled)
    }

    func deferRequests(for host: String, by duration: Duration) {
        let deferredUntil = clock.now.advanced(by: duration)
        cooldownUntil[host] = max(cooldownUntil[host] ?? deferredUntil, deferredUntil)
    }
}

private let shellyRequestRateLimiter = ShellyRequestRateLimiter()

struct ShellyClient {
    let host: String
    let generation: Int
    var username: String?
    var password: String?
    var isInteractive = false

    func rpc(_ method: String, params: [String: Any] = [:]) async throws -> Any {
        let url = URL(string: "http://\(host)/rpc")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "id": 1, "method": method, "params": params
        ])
        return try await perform(request)
    }

    func rpcGET(_ path: String) async throws -> Any {
        var request = URLRequest(url: URL(string: "http://\(host)/rpc/\(path)")!)
        request.timeoutInterval = 8
        return try await perform(request)
    }

    func gen1(_ path: String, query: [URLQueryItem] = []) async throws -> Any {
        var components = URLComponents(string: "http://\(host)\(path)")!
        components.queryItems = query.isEmpty ? nil : query
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 8
        return try await perform(request)
    }

    func rpcGET(_ method: String, query: [URLQueryItem]) async throws -> Any {
        var components = URLComponents(string: "http://\(host)/rpc/\(method)")!
        components.queryItems = query
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 8
        return try await perform(request)
    }

    func getText(_ path: String) async throws -> String {
        var request = URLRequest(url: URL(string: "http://\(host)\(path)")!)
        request.timeoutInterval = 10
        let (data, _) = try await performResponse(request)
        return String(data: data, encoding: .utf8) ?? ""
    }

    func authenticatedWebSocketRequest() async throws -> URLRequest {
        let url = URL(string: "http://\(host)/rpc")!
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        return try await ShellyHTTPAuthentication.requestWithAuthorization(
            request,
            username: username,
            password: password
        )
    }

    private func performResponse(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await ShellyHTTPAuthentication.data(
            for: request,
            username: username,
            password: password,
            isInteractive: isInteractive
        )
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            let message = http.statusCode == 401 && body.isEmpty
                ? "Zugangsdaten fehlen oder wurden vom Gerät abgewiesen."
                : body
            throw ClientError.http(http.statusCode, message)
        }
        return (data, http)
    }

    private func perform(_ request: URLRequest) async throws -> Any {
        let (data, _) = try await performResponse(request)
        return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    enum ClientError: LocalizedError {
        case http(Int, String)
        var errorDescription: String? {
            switch self {
            case let .http(code, body):
                return body.isEmpty ? "HTTP-Fehler \(code)" : "HTTP-Fehler \(code): \(body)"
            }
        }
    }
}

enum ShellyHTTPAuthentication {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: configuration)
    }()

    static func data(
        for request: URLRequest,
        username: String?,
        password: String?,
        isInteractive: Bool = false
    ) async throws -> (Data, URLResponse) {
        let host = request.url?.host ?? ""

        for attempt in 0...2 {
            await shellyRequestRateLimiter.waitTurn(for: host, interactive: isInteractive)
            let first = try await session.data(for: request)
            guard let response = first.1 as? HTTPURLResponse else { return first }
            if response.statusCode == 429, attempt < 2 {
                let retryAfter = Double(response.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 2
                await shellyRequestRateLimiter.deferRequests(
                    for: host,
                    by: .milliseconds(Int(max(retryAfter, 1) * 1_000))
                )
                continue
            }
            guard response.statusCode == 401,
                  let username, let password,
                  !username.isEmpty, !password.isEmpty,
                  let challenge = response.value(forHTTPHeaderField: "WWW-Authenticate"),
                  let header = authorizationHeader(
                    challenge: challenge,
                    method: request.httpMethod ?? "GET",
                    url: request.url,
                    username: username,
                    password: password
                  ) else {
                return first
            }

            var authenticatedRequest = request
            authenticatedRequest.setValue(header, forHTTPHeaderField: "Authorization")
            await shellyRequestRateLimiter.waitTurn(for: host, interactive: isInteractive)
            let authenticated = try await session.data(for: authenticatedRequest)
            if let authenticatedResponse = authenticated.1 as? HTTPURLResponse,
               authenticatedResponse.statusCode == 429,
               attempt < 2 {
                let retryAfter = Double(authenticatedResponse.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 2
                await shellyRequestRateLimiter.deferRequests(
                    for: host,
                    by: .milliseconds(Int(max(retryAfter, 1) * 1_000))
                )
                continue
            }
            return authenticated
        }

        throw URLError(.cannotLoadFromNetwork)
    }

    static func requestWithAuthorization(
        _ request: URLRequest,
        username: String?,
        password: String?
    ) async throws -> URLRequest {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }

        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              http.statusCode == 401,
              let username, let password,
              !username.isEmpty, !password.isEmpty,
              let challenge = http.value(forHTTPHeaderField: "WWW-Authenticate"),
              let header = authorizationHeader(
                challenge: challenge,
                method: request.httpMethod ?? "GET",
                url: request.url,
                username: username,
                password: password
              ) else {
            return request
        }

        var authenticatedRequest = request
        authenticatedRequest.setValue(header, forHTTPHeaderField: "Authorization")
        return authenticatedRequest
    }

    private static func authorizationHeader(
        challenge: String,
        method: String,
        url: URL?,
        username: String,
        password: String
    ) -> String? {
        guard let url else { return nil }
        let challenge = challenge.trimmingCharacters(in: .whitespacesAndNewlines)

        if challenge.lowercased().hasPrefix("basic ") {
            let token = Data("\(username):\(password)".utf8).base64EncodedString()
            return "Basic \(token)"
        }

        guard challenge.lowercased().hasPrefix("digest ") else { return nil }
        let values = parseParameters(String(challenge.dropFirst(7)))
        guard let realm = values["realm"],
              let nonce = values["nonce"] else { return nil }

        let algorithm = (values["algorithm"] ?? "MD5").uppercased()
        guard ["SHA-256", "SHA-256-SESS", "MD5", "MD5-SESS"].contains(algorithm) else { return nil }

        let qopOptions = values["qop"]?.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        } ?? []
        let qop = qopOptions.contains("auth") ? "auth" : nil
        if !qopOptions.isEmpty && qop == nil { return nil }

        var uri = url.path.isEmpty ? "/" : url.path
        if let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery {
            uri += "?\(query)"
        }

        let cnonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let nc = "00000001"
        let baseAlgorithm = algorithm.hasPrefix("SHA-256") ? "SHA-256" : "MD5"
        var ha1 = hash("\(username):\(realm):\(password)", algorithm: baseAlgorithm)
        if algorithm.hasSuffix("-SESS") {
            ha1 = hash("\(ha1):\(nonce):\(cnonce)", algorithm: baseAlgorithm)
        }
        let ha2 = hash("\(method.uppercased()):\(uri)", algorithm: baseAlgorithm)
        let response: String
        if let qop {
            response = hash("\(ha1):\(nonce):\(nc):\(cnonce):\(qop):\(ha2)", algorithm: baseAlgorithm)
        } else {
            response = hash("\(ha1):\(nonce):\(ha2)", algorithm: baseAlgorithm)
        }

        var fields = [
            "username=\(quoted(username))",
            "realm=\(quoted(realm))",
            "nonce=\(quoted(nonce))",
            "uri=\(quoted(uri))",
            "algorithm=\(algorithm)",
            "response=\(quoted(response))"
        ]
        if let qop {
            fields.append("qop=\(qop)")
            fields.append("nc=\(nc)")
            fields.append("cnonce=\(quoted(cnonce))")
        }
        if let opaque = values["opaque"] {
            fields.append("opaque=\(quoted(opaque))")
        }
        return "Digest " + fields.joined(separator: ", ")
    }

    private static func parseParameters(_ text: String) -> [String: String] {
        var parameters: [String: String] = [:]
        for part in text.split(separator: ",") {
            guard let separator = part.firstIndex(of: "=") else { continue }
            let key = part[..<separator].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var value = part[part.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if value.count >= 2, value.first == "\"", value.last == "\"" {
                value.removeFirst()
                value.removeLast()
            }
            parameters[key] = value.replacingOccurrences(of: "\\\"", with: "\"")
        }
        return parameters
    }

    private static func quoted(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private static func hash(_ value: String, algorithm: String) -> String {
        let data = Data(value.utf8)
        let bytes: [UInt8]
        if algorithm == "SHA-256" {
            bytes = Array(SHA256.hash(data: data))
        } else {
            bytes = Array(Insecure.MD5.hash(data: data))
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor
@Observable
final class DeviceController {
    let device: ShellyDevice
    let credentials: CredentialsStore
    private(set) var status: [String: Any] = [:]
    private(set) var config: [String: Any] = [:]
    private(set) var scripts: [[String: Any]] = []
    private(set) var schedules: [[String: Any]] = []
    private(set) var keyValues: [[String: Any]] = []
    private(set) var busy = false
    private(set) var logs: [String] = []
    private(set) var isReceivingLogs = false
    private(set) var firmwareReport: [String: Any] = [:]
    private(set) var firmwareOperation = ""
    private var logSession: URLSession?
    private var logSocket: URLSessionWebSocketTask?
    private var logTask: Task<Void, Never>?
    var errorMessage: String?
    var message: String?

    init(device: ShellyDevice, credentials: CredentialsStore) {
        self.device = device
        self.credentials = credentials
    }

    private var client: ShellyClient {
        let authentication = credentials.credentials(for: device)
        return ShellyClient(host: device.host, generation: device.generationNumber,
                            username: authentication.username,
                            password: authentication.password)
    }

    func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if device.generationNumber == 1 {
                status = (try await client.gen1("/status")) as? [String: Any] ?? [:]
                config = (try await client.gen1("/settings")) as? [String: Any] ?? [:]
            } else {
                status = (try await client.rpcGET("Shelly.GetStatus")) as? [String: Any] ?? [:]
                config = (try await client.rpcGET("Shelly.GetConfig")) as? [String: Any] ?? [:]
            }
            message = "Status aktualisiert"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setSwitch(id: Int, on: Bool) async {
        do {
            if device.generationNumber == 1 {
                _ = try await client.gen1("/relay/\(id)", query: [URLQueryItem(name: "turn", value: on ? "on" : "off")])
            } else {
                _ = try await client.rpc("Switch.Set", params: ["id": id, "on": on])
            }
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setLight(id: Int, on: Bool? = nil, brightness: Int? = nil) async {
        guard device.generationNumber >= 2, on != nil || brightness != nil else { return }
        var params: [String: Any] = ["id": id]
        if let on { params["on"] = on }
        if let brightness { params["brightness"] = min(max(brightness, 0), 100) }
        do {
            _ = try await client.rpc("Light.Set", params: params)
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func reboot() async {
        do {
            if device.generationNumber == 1 {
                _ = try await client.gen1("/reboot")
            } else {
                _ = try await client.rpc("Shelly.Reboot")
            }
            message = "Neustart angefordert"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setCloud(enabled: Bool) async {
        do {
            if device.generationNumber == 1 {
                _ = try await client.gen1("/settings/cloud", query: [URLQueryItem(name: "enabled", value: enabled ? "true" : "false")])
            } else {
                _ = try await client.rpc("Cloud.SetConfig", params: ["config": ["enable": enabled]])
            }
            await refresh()
        } catch { errorMessage = error.localizedDescription }
    }

    func checkFirmware() async {
        do {
            if device.generationNumber == 1 {
                firmwareReport = try await client.gen1("/ota/check") as? [String: Any] ?? [:]
            } else {
                firmwareReport = (try await client.rpcGET("Shelly.CheckForUpdate")) as? [String: Any] ?? [:]
            }
            firmwareOperation = "Update-Information geladen"
        } catch { errorMessage = error.localizedDescription }
    }

    func updateFirmware(stable: Bool) async {
        do {
            if device.generationNumber == 1 {
                _ = try await client.gen1("/ota", query: [
                    URLQueryItem(name: stable ? "update" : "beta", value: "true")
                ])
            } else {
                _ = try await client.rpc("Shelly.Update", params: ["stage": stable ? "stable" : "beta"])
            }
            firmwareOperation = stable ? "Stabiles Firmwareupdate gestartet" : "Beta-Firmwareupdate gestartet"
        } catch { errorMessage = error.localizedDescription }
    }

    func startLogs() async {
        stopLogSocket()
        logs = []
        do {
            if device.generationNumber == 1 {
                async let log = client.getText("/debug/log")
                async let log1 = client.getText("/debug/log1")
                let (first, second) = try await (log, log1)
                logs = [first, second].filter { !$0.isEmpty }
                    .flatMap { $0.components(separatedBy: .newlines) }
                return
            }
            _ = try await client.rpc("Sys.SetConfig", params: [
                "config": ["debug": ["websocket": ["enable": true]]]
            ])
            var request = try await client.authenticatedWebSocketRequest()
            guard var components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false) else {
                throw URLError(.badURL)
            }
            components.scheme = "ws"
            request.url = components.url
            let session = URLSession(configuration: .ephemeral)
            let socket = session.webSocketTask(with: request)
            logSession = session
            logSocket = socket
            socket.resume()
            isReceivingLogs = true
            logTask = Task { [weak self] in
                while !Task.isCancelled {
                    do {
                        let message = try await socket.receive()
                        let text: String
                        switch message {
                        case .string(let value): text = value
                        case .data(let data): text = String(data: data, encoding: .utf8) ?? ""
                        @unknown default: text = ""
                        }
                        await MainActor.run {
                            self?.logs.append(text)
                            if (self?.logs.count ?? 0) > 500 { self?.logs.removeFirst(100) }
                        }
                    } catch {
                        await MainActor.run {
                            self?.isReceivingLogs = false
                            if !Task.isCancelled { self?.errorMessage = error.localizedDescription }
                        }
                        break
                    }
                }
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func stopLogs() {
        logTask?.cancel()
        logTask = nil
        logSocket?.cancel(with: .normalClosure, reason: nil)
        logSocket = nil
        logSession?.invalidateAndCancel()
        logSession = nil
        isReceivingLogs = false
        if device.generationNumber > 1 {
            Task {
                _ = try? await client.rpc("Sys.SetConfig", params: [
                    "config": ["debug": ["websocket": ["enable": false]]]
                ])
            }
        }
    }

    private func stopLogSocket() {
        logTask?.cancel()
        logSocket?.cancel(with: .normalClosure, reason: nil)
        logSession?.invalidateAndCancel()
        logTask = nil
        logSocket = nil
        logSession = nil
        isReceivingLogs = false
    }

    func setMQTT(enabled: Bool) async {
        do {
            if device.generationNumber == 1 {
                _ = try await client.gen1("/settings", query: [URLQueryItem(name: "mqtt_enable", value: enabled ? "true" : "false")])
            } else {
                _ = try await client.rpc("Mqtt.SetConfig", params: ["config": ["enable": enabled]])
            }
            await refresh()
        } catch { errorMessage = error.localizedDescription }
    }

    func loadScripts() async {
        do {
            let value = device.generationNumber == 1 ? [:] as [String: Any] :
                (try await client.rpc("Script.List") as? [String: Any] ?? [:])
            scripts = value["scripts"] as? [[String: Any]] ?? []
        } catch { errorMessage = error.localizedDescription }
    }

    func createScript(name: String) async {
        do {
            _ = try await client.rpc("Script.Create", params: ["name": name])
            await loadScripts()
        } catch { errorMessage = error.localizedDescription }
    }

    func scriptCode(id: Int) async -> String {
        do {
            let result = try await client.rpcGET("Script.GetCode?id=\(id)") as? [String: Any] ?? [:]
            return result["data"] as? String ?? ""
        } catch {
            errorMessage = error.localizedDescription
            return ""
        }
    }

    func saveScript(id: Int, code: String) async {
        do {
            _ = try await client.rpc("Script.PutCode", params: ["id": id, "code": code])
            message = "Skript gespeichert"
        } catch { errorMessage = error.localizedDescription }
    }

    func setScript(id: Int, enabled: Bool) async {
        do {
            _ = try await client.rpc("Script.SetConfig", params: ["id": id, "config": ["enable": enabled]])
            await loadScripts()
        } catch { errorMessage = error.localizedDescription }
    }

    func runScript(id: Int, running: Bool) async {
        do {
            let action = running ? "Start" : "Stop"
            _ = try await client.rpcGET("Script.\(action)?id=\(id)")
            await loadScripts()
        } catch { errorMessage = error.localizedDescription }
    }

    func deleteScript(id: Int) async {
        do {
            _ = try await client.rpcGET("Script.Delete?id=\(id)")
            await loadScripts()
        } catch { errorMessage = error.localizedDescription }
    }

    func invoke(method: String, params: [String: Any]) async -> String {
        do {
            let result = try await client.rpc(method, params: params)
            if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]),
               let string = String(data: data, encoding: .utf8) { return string }
            return String(describing: result)
        } catch {
            return error.localizedDescription
        }
    }

    func loadSchedules() async {
        do {
            let value = try await client.rpc("Schedule.List") as? [String: Any] ?? [:]
            schedules = value["jobs"] as? [[String: Any]] ?? []
        } catch { errorMessage = error.localizedDescription }
    }

    func createSchedule(params: [String: Any]) async {
        do {
            var schedule = params
            schedule["enable"] = true
            _ = try await client.rpc("Schedule.Create", params: schedule)
            await loadSchedules()
        } catch { errorMessage = error.localizedDescription }
    }

    func setSchedule(id: Int, enabled: Bool) async {
        do {
            _ = try await client.rpc("Schedule.Update", params: ["id": id, "enable": enabled])
            await loadSchedules()
        } catch { errorMessage = error.localizedDescription }
    }

    func deleteSchedule(id: Int) async {
        do {
            _ = try await client.rpc("Schedule.Delete", params: ["id": id])
            await loadSchedules()
        } catch { errorMessage = error.localizedDescription }
    }

    func loadKVS() async {
        do {
            let value = try await client.rpcGET("KVS.GetMany") as? [String: Any] ?? [:]
            keyValues = value["items"] as? [[String: Any]] ?? []
        } catch { errorMessage = error.localizedDescription }
    }

    func setKVS(key: String, value: String) async {
        do {
            _ = try await client.rpc("KVS.Set", params: ["key": key, "value": value])
            await loadKVS()
        } catch { errorMessage = error.localizedDescription }
    }

    func deleteKVS(key: String) async {
        do {
            _ = try await client.rpcGET("KVS.Delete", query: [URLQueryItem(name: "key", value: key)])
            await loadKVS()
        } catch { errorMessage = error.localizedDescription }
    }

    func saveBackup() async throws -> Data {
        if device.generationNumber == 1 {
            let settings = try await client.gen1("/settings")
            let status = try await client.gen1("/status")
            return try JSONSerialization.data(withJSONObject: [
                "format": "Shelly Scanner Native Backup",
                "generation": 1,
                "device": device.name,
                "settings": settings,
                "status": status
            ], options: [.prettyPrinted, .sortedKeys])
        }
        let backup = try await client.rpc("Shelly.GetConfig")
        return try JSONSerialization.data(withJSONObject: [
            "format": "Shelly Scanner Native Backup",
            "generation": device.generationNumber,
            "device": device.name,
            "config": backup
        ], options: [.prettyPrinted, .sortedKeys])
    }

    func exportCSV() -> Data {
        let headers = ["Name", "Model", "Address", "Generation", "Firmware", "MAC"]
        let values = [device.name, device.model, device.host, device.generation, device.firmware, device.mac]
        return Data(([headers, values].map { $0.map(csvEscape).joined(separator: ",") }.joined(separator: "\n")).utf8)
    }

    private func csvEscape(_ value: String) -> String {
        "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    func rawJSON(_ value: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }
}


