import SwiftUI
import Network
import UniformTypeIdentifiers
import Darwin

struct ShellyDevice: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let model: String
    var address: String
    let host: String
    let generation: String
    let firmware: String
    let mac: String
    let rssi: String
    var generationNumber: Int { Int(generation) ?? 2 }
}

struct ShellyComponentSummary: Identifiable, Sendable {
    let id: String
    let title: String
    let type: String
    let isOn: Bool?
    let powerWatts: Double?
    let voltageVolts: Double?
    let currentAmps: Double?
    let energyWattHours: Double?
    let brightness: Double?
    let position: Double?
}

struct ShellyFirmwareUpdateInfo: Sendable {
    let isAvailable: Bool?
    let version: String?
    let stage: String?
}

struct ShellyDeviceSummary: Sendable {
    let components: [ShellyComponentSummary]
    let isReachable: Bool
    let firmwareUpdate: ShellyFirmwareUpdateInfo
    var firmwareUpdateAvailable: Bool? { firmwareUpdate.isAvailable }
    var totalPowerWatts: Double? {
        let values = components.compactMap(\.powerWatts)
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +)
    }
}

private enum ShellyStatusParser {
    static func parse(_ status: [String: Any], generation: Int, appHint: String? = nil, installedFirmware: String? = nil, componentNames: [String: String] = [:]) -> ShellyDeviceSummary {
        if generation == 1 { return parseGen1(status, componentNames: componentNames) }
        return parseGen2(status, appHint: appHint, installedFirmware: installedFirmware, componentNames: componentNames)
    }

    private static func parseGen1(_ status: [String: Any], componentNames: [String: String]) -> ShellyDeviceSummary {
        var components: [ShellyComponentSummary] = []
        let meters = status["meters"] as? [[String: Any]] ?? []
        let relays = status["relays"] as? [[String: Any]] ?? []
        for (index, relay) in relays.enumerated() {
            components.append(ShellyComponentSummary(
                id: "relay:\(index)", title: componentNames["relay:\(index)"] ?? "Ausgang \(index + 1)", type: "switch",
                isOn: relay["ison"] as? Bool,
                powerWatts: number(meters[safe: index]?["power"]),
                voltageVolts: number(meters[safe: index]?["voltage"]),
                currentAmps: number(meters[safe: index]?["current"]),
                energyWattHours: number(meters[safe: index]?["total"]),
                brightness: nil, position: nil
            ))
        }

        let lights = status["lights"] as? [[String: Any]] ?? []
        for (index, light) in lights.enumerated() {
            components.append(ShellyComponentSummary(
                id: "light:\(index)", title: componentNames["light:\(index)"] ?? "Licht \(index + 1)", type: "light",
                isOn: light["ison"] as? Bool,
                powerWatts: number(meters[safe: index]?["power"]),
                voltageVolts: number(meters[safe: index]?["voltage"]),
                currentAmps: number(meters[safe: index]?["current"]),
                energyWattHours: number(meters[safe: index]?["total"]),
                brightness: number(light["brightness"]), position: nil
            ))
        }

        let rollers = status["rollers"] as? [[String: Any]] ?? []
        for (index, roller) in rollers.enumerated() {
            components.append(ShellyComponentSummary(
                id: "roller:\(index)", title: componentNames["roller:\(index)"] ?? "Rolladen \(index + 1)", type: "cover",
                isOn: nil, powerWatts: number(meters[safe: index]?["power"]),
                voltageVolts: number(meters[safe: index]?["voltage"]),
                currentAmps: number(meters[safe: index]?["current"]),
                energyWattHours: number(meters[safe: index]?["total"]),
                brightness: nil, position: number(roller["current_pos"]) ?? number(roller["pos"])
            ))
        }
        return ShellyDeviceSummary(components: components, isReachable: true, firmwareUpdate: firmwareUpdateInfo(status))
    }

    private static func parseGen2(_ status: [String: Any], appHint: String?, installedFirmware: String?, componentNames: [String: String]) -> ShellyDeviceSummary {
        var components: [ShellyComponentSummary] = []
        for key in status.keys.sorted() {
            guard let state = status[key] as? [String: Any] else { continue }
            if key.hasPrefix("switch:") {
                components.append(ShellyComponentSummary(
                    id: key, title: componentNames[key] ?? "Ausgang \(componentNumber(key) + 1)", type: "switch",
                    isOn: state["output"] as? Bool,
                    powerWatts: number(state["apower"]) ?? number(state["power"]),
                    voltageVolts: number(state["voltage"]),
                    currentAmps: number(state["current"]),
                    energyWattHours: number((state["aenergy"] as? [String: Any])?["total"]),
                    brightness: nil, position: nil
                ))
            } else if key.hasPrefix("light:") {
                components.append(ShellyComponentSummary(
                    id: key, title: componentNames[key] ?? "Licht \(componentNumber(key) + 1)", type: "light",
                    isOn: state["output"] as? Bool,
                    powerWatts: number(state["apower"]) ?? number(state["power"]),
                    voltageVolts: number(state["voltage"]),
                    currentAmps: number(state["current"]),
                    energyWattHours: number((state["aenergy"] as? [String: Any])?["total"]),
                    brightness: number(state["brightness"]), position: nil
                ))
            } else if key.hasPrefix("cover:") {
                components.append(ShellyComponentSummary(
                    id: key, title: componentNames[key] ?? "Rolladen \(componentNumber(key) + 1)", type: "cover",
                    isOn: nil, powerWatts: number(state["apower"]),
                    voltageVolts: number(state["voltage"]),
                    currentAmps: number(state["current"]),
                    energyWattHours: number((state["aenergy"] as? [String: Any])?["total"]),
                    brightness: nil,
                    position: number(state["current_pos"]) ?? number(state["pos"])
                ))
            } else if key == "em:0" {
                for phase in ["a", "b", "c"] {
                    let phaseTitle = "Phase \(phase.uppercased())"
                    components.append(ShellyComponentSummary(
                        id: "em:0:\(phase)",
                        title: componentNames["em:0:\(phase)"] ?? phaseTitle,
                        type: "energy",
                        isOn: nil,
                        powerWatts: number(state["\(phase)_act_power"]),
                        voltageVolts: number(state["\(phase)_voltage"]),
                        currentAmps: number(state["\(phase)_current"]),
                        energyWattHours: nil,
                        brightness: nil,
                        position: nil
                    ))
                }
            }
        }
        return ShellyDeviceSummary(components: components, isReachable: true, firmwareUpdate: firmwareUpdateInfo(status, appHint: appHint, installedFirmware: installedFirmware))
    }

    private static func firmwareUpdateInfo(_ status: [String: Any], appHint: String? = nil, installedFirmware: String? = nil) -> ShellyFirmwareUpdateInfo {
        let system = status["sys"] as? [String: Any]
        let update = (status["update"] as? [String: Any]) ?? (system?["update"] as? [String: Any])

        let availableUpdates = (status["firmware_check"] as? [String: Any])
            ?? (system?["available_updates"] as? [String: Any])
            ?? ((status["stable"] != nil || status["beta"] != nil || status["alt"] != nil) ? status : nil)

        if let availableUpdates {
            let alternatives = availableUpdates["alt"] as? [String: Any] ?? [:]
            let normalizedHint = appHint?.uppercased()
            let matchingKey = normalizedHint.flatMap { hint in
                alternatives.keys.sorted().first { key in
                    let candidate = key.uppercased()
                    return candidate == hint || candidate.hasPrefix(hint) || hint.hasPrefix(candidate)
                }
            }
            let matchingAlternative = matchingKey.flatMap { alternatives[$0] as? [String: Any] }

            // Shelly may publish a stable build under an app variant in "alt"
            // while the top-level update points at a beta build.
            let stableAlternative = matchingAlternative?["stable"] as? [String: Any]
                ?? (alternatives.count == 1
                    ? (alternatives.values.first as? [String: Any])?["stable"] as? [String: Any]
                    : nil)
            if let stable = stableAlternative,
               let version = stable["version"] as? String {
                return firmwareCandidate(version: version, stage: "stable", installedFirmware: installedFirmware)
            }

            if let stable = availableUpdates["stable"] as? [String: Any],
               let version = stable["version"] as? String {
                return firmwareCandidate(version: version, stage: "stable", installedFirmware: installedFirmware)
            }

            if let beta = matchingAlternative?["beta"] as? [String: Any],
               let version = beta["version"] as? String {
                return firmwareCandidate(version: version, stage: "beta", installedFirmware: installedFirmware)
            }

            if let beta = availableUpdates["beta"] as? [String: Any],
               let version = beta["version"] as? String {
                return firmwareCandidate(version: version, stage: "beta", installedFirmware: installedFirmware)
            }

            return ShellyFirmwareUpdateInfo(isAvailable: false, version: nil, stage: nil)
        }

        if let hasUpdate = update?["has_update"] as? Bool {
            guard hasUpdate, let version = update?["new_version"] as? String else {
                return ShellyFirmwareUpdateInfo(isAvailable: false, version: nil, stage: nil)
            }
            return firmwareCandidate(version: version, stage: nil, installedFirmware: installedFirmware)
        }

        return ShellyFirmwareUpdateInfo(isAvailable: nil, version: nil, stage: nil)
    }

    private static func firmwareCandidate(
        version: String,
        stage: String?,
        installedFirmware: String?
    ) -> ShellyFirmwareUpdateInfo {
        if let installedFirmware,
           canonicalFirmwareVersion(installedFirmware) == canonicalFirmwareVersion(version) {
            return ShellyFirmwareUpdateInfo(isAvailable: false, version: nil, stage: nil)
        }
        return ShellyFirmwareUpdateInfo(isAvailable: true, version: version, stage: stage)
    }

    private static func canonicalFirmwareVersion(_ value: String) -> String {
        var version = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let slash = version.lastIndex(of: "/") {
            version = String(version[version.index(after: slash)...])
        }
        if version.first == "v" || version.first == "V" {
            version.removeFirst()
        }
        guard let separator = version.firstIndex(of: "-") else { return version.lowercased() }
        let suffix = version[version.index(after: separator)...].lowercased()
        if suffix.hasPrefix("beta") || suffix.hasPrefix("alpha") || suffix.hasPrefix("rc") {
            return version.lowercased()
        }
        return String(version[..<separator]).lowercased()
    }

    static func componentNames(from configuration: [String: Any], generation: Int) -> [String: String] {
        var names: [String: String] = [:]
        if generation == 1 {
            let sections = [("relays", "relay"), ("lights", "light"), ("rollers", "roller")]
            for (section, componentType) in sections {
                let entries = configuration[section] as? [[String: Any]] ?? []
                for (index, entry) in entries.enumerated() {
                    if let name = entry["name"] as? String {
                        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cleaned.isEmpty {
                            names["\(componentType):\(index)"] = cleaned
                        }
                    }
                }
            }
            return names
        }

        for (key, value) in configuration {
            guard key.hasPrefix("switch:") || key.hasPrefix("light:") || key.hasPrefix("cover:"),
                  let entry = value as? [String: Any] else { continue }
            let nestedConfig = entry["config"] as? [String: Any]
            let name = (entry["name"] as? String) ?? (nestedConfig?["name"] as? String)
            if let name {
                let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    names[key] = cleaned
                }
            }
        }
        return names
    }

    private static func componentNumber(_ key: String) -> Int {
        Int(key.split(separator: ":").last ?? "0") ?? 0
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }
}

private extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

@MainActor
@Observable
final class DeviceScanner {
    private(set) var devices: [ShellyDevice] = []
    private(set) var liveSummaries: [String: ShellyDeviceSummary] = [:]
    private(set) var busyComponents: Set<String> = []
    private(set) var startedFirmwareUpdates: Set<String> = []
    private(set) var isScanning = false
    private var componentNameCache: [String: [String: String]] = [:]
    private var firmwareCheckCache: [String: [String: Any]] = [:]
    private var firmwareCheckDates: [String: Date] = [:]
    var errorMessage: String?
    var credentials: CredentialsStore?
    private var browser: NWBrowser?
    private var scanTask: Task<Void, Never>?
    private var scanSessionID: UUID?
    private var inspectionDrainTask: Task<Void, Never>?
    private var summaryRefreshTask: Task<Void, Never>?
    private var summaryRefreshID: UUID?
    private var inspectionDrainID: UUID?
    private var controlRevisions: [String: Int] = [:]
    private var pendingSwitchStates: [String: PendingSwitchState] = [:]
    private var pendingInspectionNames: [String] = []
    private var seen = Set<String>()
    private var inspectionRetryAfter: [String: Date] = [:]

    func start() {
        stopDiscovery()
        errorMessage = nil
        let sessionID = UUID()
        scanSessionID = sessionID
        beginBrowseSession(sessionID: sessionID)
        scanTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled, self.scanSessionID == sessionID {
                do {
                    try await Task.sleep(for: .seconds(15))
                } catch {
                    return
                }
                guard !Task.isCancelled, self.scanSessionID == sessionID else { return }
                self.browser?.cancel()
                self.browser = nil
                self.isScanning = false

                do {
                    try await Task.sleep(for: .seconds(15))
                } catch {
                    return
                }
                guard !Task.isCancelled, self.scanSessionID == sessionID else { return }
                self.beginBrowseSession(sessionID: sessionID)
            }
        }
    }

    private func beginBrowseSession(sessionID: UUID) {
        guard scanSessionID == sessionID else { return }
        isScanning = true
        let browser = NWBrowser(for: .bonjour(type: "_http._tcp", domain: "local."), using: .tcp)
        self.browser = browser
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, self.scanSessionID == sessionID else { return }
                if case .failed(let error) = state {
                    self.errorMessage = error.localizedDescription
                    self.isScanning = false
                }
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            Task { @MainActor [weak self] in
                guard let self, self.scanSessionID == sessionID else { return }
                for result in results {
                    guard case let .service(name, _, _, _) = result.endpoint else { continue }
                    let key = name.lowercased()
                    if self.seen.insert(key).inserted {
                        self.enqueueInspection(name: name)
                    } else if let retryAfter = self.inspectionRetryAfter[key], retryAfter <= Date() {
                        self.inspectionRetryAfter.removeValue(forKey: key)
                        self.enqueueInspection(name: name)
                    }
                }
            }
        }
        browser.start(queue: .global(qos: .userInitiated))
    }

    private func stopDiscovery() {
        scanSessionID = nil
        browser?.cancel()
        browser = nil
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
    }

    func cancel() {
        stopDiscovery()
    }

    private func enqueueInspection(name: String) {
        pendingInspectionNames.append(name)
        guard inspectionDrainTask == nil else { return }

        let drainID = UUID()
        inspectionDrainID = drainID
        inspectionDrainTask = Task {
            while !Task.isCancelled, !pendingInspectionNames.isEmpty {
                let batch = Array(pendingInspectionNames.prefix(6))
                pendingInspectionNames.removeFirst(batch.count)
                let results = await withTaskGroup(
                    of: (ShellyDevice?, ShellyDeviceSummary?).self,
                    returning: [(ShellyDevice?, ShellyDeviceSummary?)].self
                ) { group in
                    for serviceName in batch {
                        group.addTask { await self.inspect(name: serviceName) }
                    }
                    var values: [(ShellyDevice?, ShellyDeviceSummary?)] = []
                    for await result in group {
                        values.append(result)
                    }
                    return values
                }
                guard !Task.isCancelled, inspectionDrainID == drainID else { return }
                applyInspectionResults(results)
            }
            if inspectionDrainID == drainID {
                inspectionDrainTask = nil
                inspectionDrainID = nil
            }
        }
    }

    private func applyInspectionResults(_ results: [(ShellyDevice?, ShellyDeviceSummary?)]) {
        var updatedDevices = devices
        var updatedSummaries = liveSummaries
        var knownHosts = Set(updatedDevices.map { normalizedHost($0.host) })
        var knownIdentities = Set(updatedDevices.map(deviceIdentity))
        for (device, summary) in results {
            guard let device else { continue }
            let hostKey = normalizedHost(device.host)
            let identity = deviceIdentity(device)
            if let existing = updatedDevices.first(where: {
                normalizedHost($0.host) == hostKey || deviceIdentity($0) == identity
            }) {
                if let summary {
                    updatedSummaries[existing.host] = summary
                }
                continue
            }
            if !knownHosts.contains(hostKey) && !knownIdentities.contains(identity) {
                updatedDevices.append(device)
                knownHosts.insert(hostKey)
                knownIdentities.insert(identity)
                if let summary {
                    updatedSummaries[device.host] = summary
                }
            }
        }
        updatedDevices.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        devices = updatedDevices
        liveSummaries = updatedSummaries
    }

    func clearComponentNameCache() {
        componentNameCache.removeAll()
    }

    func refreshSummaries() {
        guard summaryRefreshTask == nil else { return }
        let devicesToRefresh = devices
        var startingControlRevisions: [String: Int] = [:]
        for device in devicesToRefresh {
            startingControlRevisions[device.host] = controlRevisions[device.host, default: 0]
        }
        let refreshID = UUID()
        summaryRefreshID = refreshID
        summaryRefreshTask = Task {
            defer {
                if summaryRefreshID == refreshID {
                    summaryRefreshTask = nil
                    summaryRefreshID = nil
                }
            }
            var refreshedSummaries: [String: ShellyDeviceSummary] = [:]
            for startIndex in stride(from: 0, to: devicesToRefresh.count, by: 6) {
                guard !Task.isCancelled else { return }
                let batch = Array(devicesToRefresh[startIndex..<min(startIndex + 6, devicesToRefresh.count)])
                let results = await withTaskGroup(of: (String, ShellyDeviceSummary).self) { group in
                    for device in batch {
                        group.addTask {
                            (device.host, await self.loadSummary(for: device))
                        }
                    }
                    var values: [(String, ShellyDeviceSummary)] = []
                    for await result in group {
                        values.append(result)
                    }
                    return values
                }
                for (host, summary) in results {
                    refreshedSummaries[host] = summary
                }
            }
            guard !Task.isCancelled, summaryRefreshID == refreshID else { return }
            // Publish one coherent snapshot per refresh. Updating the observable
            // dictionary after every small batch invalidated every visible card
            // repeatedly while the user was scrolling.
            var updatedSummaries = liveSummaries
            for (host, summary) in refreshedSummaries where
                controlRevisions[host, default: 0] == startingControlRevisions[host, default: 0] {
                updatedSummaries[host] = summaryWithPendingSwitchState(summary, host: host)
            }
            liveSummaries = updatedSummaries
        }
    }

    private func refreshSummary(for device: ShellyDevice, controlRevision: Int? = nil) async {
        let revision = controlRevision ?? controlRevisions[device.host, default: 0]
        let summary = await loadSummary(for: device)
        guard controlRevisions[device.host, default: 0] == revision else { return }
        liveSummaries[device.host] = summaryWithPendingSwitchState(summary, host: device.host)
    }

    private func summaryWithPendingSwitchState(_ summary: ShellyDeviceSummary, host: String) -> ShellyDeviceSummary {
        let now = Date()
        let components = summary.components.map { component -> ShellyComponentSummary in
            let key = "\(host)|\(component.id)"
            guard let pending = pendingSwitchStates[key] else { return component }
            guard pending.expiresAt > now else {
                pendingSwitchStates.removeValue(forKey: key)
                return component
            }
            if component.isOn == pending.isOn {
                pendingSwitchStates.removeValue(forKey: key)
                return component
            }
            return ShellyComponentSummary(
                id: component.id,
                title: component.title,
                type: component.type,
                isOn: pending.isOn,
                powerWatts: component.powerWatts,
                voltageVolts: component.voltageVolts,
                currentAmps: component.currentAmps,
                energyWattHours: component.energyWattHours,
                brightness: component.brightness,
                position: component.position
            )
        }
        return ShellyDeviceSummary(
            components: components,
            isReachable: summary.isReachable,
            firmwareUpdate: summary.firmwareUpdate
        )
    }

    private func updateComponentImmediately(
        _ component: ShellyComponentSummary,
        on: Bool? = nil,
        brightness: Double? = nil,
        for device: ShellyDevice
    ) {
        guard let current = liveSummaries[device.host],
              let index = current.components.firstIndex(where: { $0.id == component.id }) else { return }
        var components = current.components
        let previous = components[index]
        components[index] = ShellyComponentSummary(
            id: previous.id,
            title: previous.title,
            type: previous.type,
            isOn: on ?? previous.isOn,
            powerWatts: previous.powerWatts,
            voltageVolts: previous.voltageVolts,
            currentAmps: previous.currentAmps,
            energyWattHours: previous.energyWattHours,
            brightness: brightness ?? previous.brightness,
            position: previous.position
        )
        liveSummaries[device.host] = ShellyDeviceSummary(
            components: components,
            isReachable: current.isReachable,
            firmwareUpdate: current.firmwareUpdate
        )
    }

    private func loadSummary(for device: ShellyDevice) async -> ShellyDeviceSummary {
        let authentication = credentials?.credentials(
            forHost: device.host,
            modelHint: device.model
        ) ?? (username: nil, password: nil)
        let client = ShellyClient(
            host: device.host,
            generation: device.generationNumber,
            username: authentication.username,
            password: authentication.password
        )
        do {
            var status: [String: Any]
            if device.generationNumber == 1 {
                status = try await client.gen1("/status") as? [String: Any] ?? [:]
            } else {
                status = try await client.rpcGET("Shelly.GetStatus") as? [String: Any] ?? [:]
                if Date().timeIntervalSince(firmwareCheckDates[device.host] ?? .distantPast) >= 300 {
                    if let firmwareCheck = try? await client.rpcGET("Shelly.CheckForUpdate") as? [String: Any] {
                        firmwareCheckCache[device.host] = firmwareCheck
                        firmwareCheckDates[device.host] = Date()
                    }
                }
                if let firmwareCheck = firmwareCheckCache[device.host] {
                    status["firmware_check"] = firmwareCheck
                }
            }

            var componentNames = componentNameCache[device.host] ?? [:]
            if componentNameCache[device.host] == nil {
                let configuration: [String: Any]?
                if device.generationNumber == 1 {
                    configuration = try? await client.gen1("/settings") as? [String: Any]
                } else {
                    configuration = try? await client.rpcGET("Shelly.GetConfig") as? [String: Any]
                }
                if let configuration {
                    componentNames = ShellyStatusParser.componentNames(
                        from: configuration,
                        generation: device.generationNumber
                    )
                    componentNameCache[device.host] = componentNames
                }
            }

            return ShellyStatusParser.parse(
                status,
                generation: device.generationNumber,
                appHint: device.model,
                installedFirmware: device.firmware,
                componentNames: componentNames
            )
        } catch {
            return ShellyDeviceSummary(components: [], isReachable: false, firmwareUpdate: ShellyFirmwareUpdateInfo(isAvailable: nil, version: nil, stage: nil))
        }
    }

    func setComponent(_ component: ShellyComponentSummary, on: Bool, for device: ShellyDevice) async {
        let key = "\(device.host)|\(component.id)"
        let revision = controlRevisions[device.host, default: 0] + 1
        controlRevisions[device.host] = revision
        pendingSwitchStates[key] = PendingSwitchState(isOn: on, expiresAt: Date().addingTimeInterval(6))
        busyComponents.insert(key)
        updateComponentImmediately(component, on: on, for: device)
        let client = makeClient(for: device, interactive: true)
        do {
            if device.generationNumber == 1 {
                let route = component.type == "light" ? "/light/\(componentIndex(component.id))" : "/relay/\(componentIndex(component.id))"
                _ = try await client.gen1(route, query: [URLQueryItem(name: "turn", value: on ? "on" : "off")])
            } else if component.type == "light" {
                _ = try await client.rpc("Light.Set", params: ["id": componentIndex(component.id), "on": on])
            } else {
                _ = try await client.rpc("Switch.Set", params: ["id": componentIndex(component.id), "on": on])
            }
            busyComponents.remove(key)
            Task { await refreshSummary(for: device, controlRevision: revision) }
        } catch {
            busyComponents.remove(key)
            pendingSwitchStates.removeValue(forKey: key)
            Task { await refreshSummary(for: device, controlRevision: revision) }
            errorMessage = "\(device.name): \(error.localizedDescription)"
        }
    }

    func setBrightness(_ component: ShellyComponentSummary, value: Int, for device: ShellyDevice) async {
        let key = "\(device.host)|\(component.id)"
        busyComponents.insert(key)
        defer { busyComponents.remove(key) }
        let brightness = min(max(value, 0), 100)
        updateComponentImmediately(component, brightness: Double(brightness), for: device)
        let client = makeClient(for: device, interactive: true)
        do {
            if device.generationNumber == 1 {
                _ = try await client.gen1("/light/\(componentIndex(component.id))", query: [
                    URLQueryItem(name: "turn", value: "on"),
                    URLQueryItem(name: "brightness", value: String(brightness))
                ])
            } else {
                _ = try await client.rpc("Light.Set", params: [
                    "id": componentIndex(component.id), "on": true, "brightness": brightness
                ])
            }
            Task { await refreshSummary(for: device) }
        } catch {
            Task { await refreshSummary(for: device) }
            errorMessage = "\(device.name): \(error.localizedDescription)"
        }
    }

    func moveCover(_ component: ShellyComponentSummary, action: String, for device: ShellyDevice) async {
        let key = "\(device.host)|\(component.id)"
        busyComponents.insert(key)
        let client = makeClient(for: device, interactive: true)
        do {
            if device.generationNumber == 1 {
                _ = try await client.gen1("/roller/\(componentIndex(component.id))", query: [
                    URLQueryItem(name: "go", value: action)
                ])
            } else {
                let method = action == "open" ? "Cover.Open" : action == "close" ? "Cover.Close" : "Cover.Stop"
                _ = try await client.rpc(method, params: ["id": componentIndex(component.id)])
            }
            busyComponents.remove(key)
            Task { await refreshSummary(for: device) }
        } catch {
            busyComponents.remove(key)
            errorMessage = "\(device.name): \(error.localizedDescription)"
        }
    }

    private func makeClient(for device: ShellyDevice, interactive: Bool = false) -> ShellyClient {
        let authentication = credentials?.credentials(forHost: device.host, modelHint: device.model)
            ?? (username: nil, password: nil)
        return ShellyClient(host: device.host, generation: device.generationNumber,
                            username: authentication.username, password: authentication.password,
                            isInteractive: interactive)
    }

    func startFirmwareUpdate(for device: ShellyDevice, stage: String?) async {
        let key = "\(device.host)|firmware-update"
        guard !busyComponents.contains(key), !startedFirmwareUpdates.contains(device.host) else { return }
        busyComponents.insert(key)
        defer { busyComponents.remove(key) }

        let client = makeClient(for: device)
        do {
            if device.generationNumber == 1 {
                _ = try await client.gen1("/ota", query: [
                    URLQueryItem(name: "update", value: "true")
                ])
            } else {
                _ = try await client.rpc("Shelly.Update", params: ["stage": stage ?? "stable"])
            }
            startedFirmwareUpdates.insert(device.host)
        } catch {
            errorMessage = "\(device.name): Firmware-Update konnte nicht gestartet werden. \(error.localizedDescription)"
        }
    }

    private func componentIndex(_ id: String) -> Int {
        Int(id.split(separator: ":").last ?? "0") ?? 0
    }

    func refreshConfiguredNames() async {
        for (index, device) in devices.enumerated() {
            guard let configuredName = await fetchConfiguredName(
                host: device.host,
                generation: device.generationNumber,
                modelHint: device.model
            ) else { continue }
            devices[index] = ShellyDevice(
                id: device.id,
                name: configuredName,
                model: device.model,
                address: device.address,
                host: device.host,
                generation: device.generation,
                firmware: device.firmware,
                mac: device.mac,
                rssi: device.rssi
            )
        }
        devices.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func add(host: String) async {
        let cleanedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanedHost.isEmpty else { return }
        let result = await inspect(name: cleanedHost)
        applyInspectionResults([result])
    }

    private func inspect(name: String) async -> (ShellyDevice?, ShellyDeviceSummary?) {
        let host = name.contains(".") ? name : "\(name).local"
        let candidates: [(path: String, method: String)] = [
            ("/shelly", "GET"),
            ("/rpc/Shelly.GetDeviceInfo", "POST")
        ]
        for candidate in candidates {
            guard !Task.isCancelled,
                  let url = URL(string: "http://\(host)\(candidate.path)") else { return (nil, nil) }
            do {
                var request = URLRequest(url: url)
                request.httpMethod = candidate.method
                request.timeoutInterval = 2.5
                request.setValue("Shelly Scanner Native", forHTTPHeaderField: "User-Agent")
                if candidate.method == "POST" {
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.httpBody = Data(#"{"id":1,"method":"Shelly.GetDeviceInfo"}"#.utf8)
                }
                let (data, response) = try await authenticatedData(for: request, modelHint: name)
                guard (response as? HTTPURLResponse)?.statusCode == 200,
                      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                var json = root["result"] as? [String: Any] ?? root
                if candidate.path == "/shelly", json["gen"] == nil { json["gen"] = 1 }
                let modelHint = json["app"] as? String
                    ?? json["model"] as? String
                    ?? json["type"] as? String
                    ?? name
                let configuredName = await fetchConfiguredName(
                    host: host,
                    generation: json["gen"] as? Int ?? 2,
                    modelHint: modelHint
                )
                if let configuredName {
                    json["name"] = configuredName
                }
                let deviceAddress = await resolveIPv4Address(for: host) ?? host
                let device = makeDevice(name: name, json: json, address: deviceAddress)
                let summary = await loadSummary(for: device)
                return (device, summary)
            } catch {
                continue
            }
        }
        inspectionRetryAfter[name.lowercased()] = Date().addingTimeInterval(60)
        return (nil, nil)
    }

    private func fetchConfiguredName(host: String, generation: Int, modelHint: String) async -> String? {
        let isGen1Host = generation == 1
        let path = isGen1Host ? "/settings" : "/rpc/Shelly.GetConfig"
        guard let url = URL(string: "http://\(host)\(path)") else { return nil }

        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 2.5
            if !isGen1Host {
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = Data(#"{"id":1,"method":"Shelly.GetConfig"}"#.utf8)
            }
            let (data, response) = try await authenticatedData(for: request, modelHint: modelHint)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

            let result = root["result"] as? [String: Any] ?? root
            let sys = result["sys"] as? [String: Any]
            let device = result["device"] as? [String: Any]
            let sysDevice = sys?["device"] as? [String: Any]
            let relayNames = (result["relays"] as? [[String: Any]] ?? [])
                .compactMap { $0["name"] as? String }
            let candidates = [
                result["name"] as? String,
                device?["name"] as? String,
                sysDevice?["name"] as? String,
                relayNames.first,
                device?["hostname"] as? String,
                sysDevice?["hostname"] as? String
            ]
            return candidates
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty && $0.lowercased() != "null" }
        } catch {
            return nil
        }
    }

    private func authenticatedData(for request: URLRequest, modelHint: String? = nil) async throws -> (Data, URLResponse) {
        let authentication = credentials?.credentials(
            forHost: request.url?.host ?? "",
            modelHint: modelHint
        ) ?? (username: nil, password: nil)
        return try await ShellyHTTPAuthentication.data(
            for: request,
            username: authentication.username,
            password: authentication.password
        )
    }

    private func resolveIPv4Address(for host: String) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var hints = addrinfo()
                hints.ai_family = AF_INET
                hints.ai_socktype = SOCK_STREAM

                var result: UnsafeMutablePointer<addrinfo>?
                let lookupStatus = getaddrinfo(host, nil, &hints, &result)
                guard lookupStatus == 0, let result else {
                    continuation.resume(returning: nil)
                    return
                }
                defer { freeaddrinfo(result) }

                var addressBuffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                let socketAddress = result.pointee.ai_addr
                let address = socketAddress?.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    inet_ntop(AF_INET, &$0.pointee.sin_addr, &addressBuffer, socklen_t(addressBuffer.count))
                }
                continuation.resume(returning: address == nil ? nil : String(cString: addressBuffer))
            }
        }
    }

    private func makeDevice(name: String, json: [String: Any], address: String? = nil) -> ShellyDevice {
        let host = (name.contains(".") ? name : "\(name).local").lowercased()
        let model = json["app"] as? String ?? json["model"] as? String ?? json["type"] as? String ?? "Shelly"
        let mac = json["mac"] as? String ?? "—"
        let normalizedMAC = mac.filter { $0.isLetter || $0.isNumber }
        let id = normalizedMAC.count == 12 ? normalizedMAC.uppercased() : (json["id"] as? String ?? host)
        let generation = (json["gen"] as? Int).map(String.init) ?? "2"
        let rawName = (json["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = rawName.flatMap { $0.isEmpty ? nil : $0 } ?? name
        return ShellyDevice(
            id: id,
            name: displayName,
            model: model,
            address: address ?? host,
            host: host,
            generation: generation,
            firmware: json["ver"] as? String
                ?? json["fw_id"] as? String
                ?? json["fw"] as? String
                ?? json["fw_version"] as? String
                ?? json["version"] as? String
                ?? "—",
            mac: mac,
            rssi: "—"
        )
    }

    private func normalizedHost(_ host: String) -> String {
        host.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
    }

    private func deviceIdentity(_ device: ShellyDevice) -> String {
        let mac = device.mac.filter { $0.isLetter || $0.isNumber }.lowercased()
        if mac.count == 12 { return "mac:\(mac)" }
        let id = device.id.filter { $0.isLetter || $0.isNumber }.lowercased()
        return id.isEmpty ? "host:\(normalizedHost(device.host))" : "id:\(id)"
    }
}

struct ContentView: View {
    @State private var scanner = DeviceScanner()
    @State private var credentials = CredentialsStore()
    @State private var showingCredentials = false
    @State private var selection: ShellyDevice.ID?
    @State private var markedDevices: Set<ShellyDevice.ID> = []
    @State private var restartTargets: [ShellyDevice] = []
    @State private var showingRestartConfirmation = false
    @State private var restartProgress: String?
    @State private var isRestarting = false
    @State private var query = ""
    @State private var manualHost = ""

    private var filteredDevices: [ShellyDevice] {
        guard !query.isEmpty else { return scanner.devices }
        return scanner.devices.filter {
            [$0.name, $0.model, $0.address, $0.mac].contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                HStack {
                    Label("Shelly Geräte", systemImage: "sensor")
                        .font(.headline)
                    Spacer()
                    Text("\(scanner.devices.count)")
                        .foregroundStyle(.secondary)
                    Button {
                        showingCredentials = true
                    } label: {
                        Image(systemName: "key")
                    }
                    .help("Zentrale Shelly-Zugangsdaten")
                    .accessibilityLabel("Zugangsdaten")
                }
                .padding(.horizontal)
                .padding(.top)
                HStack(spacing: 6) {
                    Button("Alle neu starten") {
                        requestRestart(scanner.devices)
                    }
                    .disabled(scanner.devices.isEmpty || isRestarting)
                    Button("Markierte (\(markedDevices.count))") {
                        requestRestart(scanner.devices.filter { markedDevices.contains($0.id) })
                    }
                    .disabled(markedDevices.isEmpty || isRestarting)
                    Menu {
                        Button("Alle markieren") {
                            markedDevices = Set(scanner.devices.map(\.id))
                        }
                        Button("Auswahl aufheben") {
                            markedDevices.removeAll()
                        }
                    } label: {
                        Image(systemName: "checkmark.circle")
                    }
                    .help("Geräte für Sammelaktionen markieren")
                }
                .controlSize(.small)
                .padding(.horizontal)
                .padding(.vertical, 8)
                if let restartProgress {
                    Text(restartProgress)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal)
                        .padding(.bottom, 6)
                }
                List(selection: $selection) {
                    ForEach(filteredDevices) { device in
                        HStack(spacing: 8) {
                            Button {
                                if markedDevices.contains(device.id) {
                                    markedDevices.remove(device.id)
                                } else {
                                    markedDevices.insert(device.id)
                                }
                            } label: {
                                Image(systemName: markedDevices.contains(device.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(markedDevices.contains(device.id) ? Color.accentColor : Color.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help(markedDevices.contains(device.id) ? "Markierung entfernen" : "Für Sammelaktionen markieren")
                            Label {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(device.name).fontWeight(.medium)
                                    Text("\(device.model) · \(device.host)")
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    Text(compactSummary(for: device))
                                        .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                }
                            } icon: {
                                Image(systemName: "network")
                                    .foregroundStyle(scanner.liveSummaries[device.host]?.isReachable == false ? Color.orange : Color.green)
                            }
                        }
                        .tag(device.id)
                    }
                }
                .searchable(text: $query, prompt: "Geräte filtern")
                Divider()
                HStack(spacing: 8) {
                    TextField("IP oder Hostname", text: $manualHost)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await addManualHost() } }
                    Button {
                        Task { await addManualHost() }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .help("Gerät über Hostname hinzufügen")
                }
                .padding(10)
                HStack {
                    if scanner.isScanning {
                        ProgressView().controlSize(.small)
                        Text("Suche im lokalen Netzwerk …").font(.caption)
                        Spacer()
                        Button("Abbrechen") { scanner.cancel() }
                    } else {
                        Text(scanner.devices.isEmpty ? "Keine Geräte gefunden" : "Suche abgeschlossen")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
            }
            .navigationSplitViewColumnWidth(min: 260, ideal: 310)
            .toolbar {
                ToolbarItem {
                    Button { scanner.start() } label: {
                        Label("Erneut suchen", systemImage: "arrow.clockwise")
                    }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(scanner.isScanning)
                }
            }
        } detail: {
            if let device = scanner.devices.first(where: { $0.id == selection }) {
                DeviceDetail(
                    device: device,
                    credentials: credentials,
                    showingCredentials: $showingCredentials,
                    onBack: { selection = nil }
                )
                .id(device.id)
            } else {
                DeviceDashboard(devices: filteredDevices, scanner: scanner) { device in
                    selection = device.id
                }
            }
        }
        .frame(minWidth: 900, minHeight: 620)
        .onAppear {
            scanner.credentials = credentials
            scanner.start()
        }
        .task {
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(15))
                } catch {
                    break
                }
                guard !Task.isCancelled else { break }
                scanner.refreshSummaries()
            }
        }
        .sheet(isPresented: $showingCredentials) {
            CredentialsSettings(credentials: credentials, devices: scanner.devices) {
                Task {
                    scanner.clearComponentNameCache()
                    await scanner.refreshConfiguredNames()
                    scanner.refreshSummaries()
                }
            }
        }
        .confirmationDialog(
            "Shelly-Geräte neu starten?",
            isPresented: $showingRestartConfirmation,
            titleVisibility: .visible
        ) {
            Button("Neustart", role: .destructive) {
                let targets = restartTargets
                Task { await restartDevices(targets) }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text(restartTargets.count == scanner.devices.count
                 ? "Alle \(restartTargets.count) gefundenen Geräte werden neu gestartet."
                 : "\(restartTargets.count) markierte Geräte werden neu gestartet.")
        }
        .alert("Fehler", isPresented: Binding(
            get: { scanner.errorMessage != nil },
            set: { if !$0 { scanner.errorMessage = nil } }
        )) {
            Button("OK") { scanner.errorMessage = nil }
        } message: {
            Text(scanner.errorMessage ?? "")
        }
    }

    private func compactSummary(for device: ShellyDevice) -> String {
        guard let summary = scanner.liveSummaries[device.host] else { return "Status wird geladen …" }
        guard summary.isReachable else { return "Nicht erreichbar · Anmeldung oder Netzwerk prüfen" }
        guard !summary.components.isEmpty else { return "Keine schaltbaren Ausgänge gemeldet" }
        return summary.components.map { component in
            var parts = [component.title]
            if let state = component.isOn { parts.append(state ? "Ein" : "Aus") }
            if let power = component.powerWatts {
                parts.append("\(power.formatted(.number.precision(.fractionLength(1)))) W")
            }
            if let brightness = component.brightness {
                parts.append("\(Int(brightness.rounded())) %")
            }
            if let position = component.position {
                parts.append("\(Int(position.rounded())) %")
            }
            return parts.joined(separator: " · ")
        }.joined(separator: "\n")
    }

    private func requestRestart(_ devices: [ShellyDevice]) {
        guard !devices.isEmpty else { return }
        restartTargets = devices
        showingRestartConfirmation = true
    }

    private func restartDevices(_ targets: [ShellyDevice]) async {
        guard !targets.isEmpty else { return }
        isRestarting = true
        restartProgress = "Neustart 0 von \(targets.count)"
        var failures: [String] = []
        for (index, device) in targets.enumerated() {
            restartProgress = "Neustart \(index + 1) von \(targets.count): \(device.name)"
            let authentication = credentials.credentials(for: device)
            let client = ShellyClient(host: device.host, generation: device.generationNumber,
                                      username: authentication.username, password: authentication.password)
            do {
                if device.generationNumber == 1 {
                    _ = try await client.gen1("/reboot")
                } else {
                    _ = try await client.rpc("Shelly.Reboot")
                }
            } catch {
                failures.append("\(device.name): \(error.localizedDescription)")
            }
        }
        restartProgress = failures.isEmpty
            ? "Neustart für \(targets.count) Geräte angefordert"
            : "\(targets.count - failures.count) von \(targets.count) Neustarts angefordert"
        if !failures.isEmpty { scanner.errorMessage = failures.joined(separator: "\n") }
        markedDevices.subtract(targets.map(\.id))
        isRestarting = false
    }

    private func addManualHost() async {
        let host = manualHost
        manualHost = ""
        await scanner.add(host: host)
    }
}

private enum DashboardGrouping: String, CaseIterable, Identifiable {
    case none
    case room
    case deviceType
    case firmwareUpdate
    case reachability

    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: "Keine Gruppierung"
        case .room: "Raum"
        case .deviceType: "Gerätetyp"
        case .firmwareUpdate: "Firmware-Update"
        case .reachability: "Erreichbarkeit"
        }
    }
}

private struct DashboardDeviceGroup: Identifiable {
    let id: String
    let title: String
    let devices: [ShellyDevice]
}

private struct DashboardDevicePair: Identifiable {
    let id: String
    let devices: [ShellyDevice]
}

private struct PendingSwitchState {
    let isOn: Bool
    let expiresAt: Date
}

private struct DeviceDashboard: View {
    let devices: [ShellyDevice]
    let scanner: DeviceScanner
    let onSelect: (ShellyDevice) -> Void
    @AppStorage("shellyRoomNames") private var storedRoomNames = "[]"
    @AppStorage("shellyDeviceRooms") private var storedDeviceRooms = "{}"
    @AppStorage("shellyExcludedPowerSources") private var storedExcludedPowerSources = "[]"
    @State private var grouping: DashboardGrouping = .none
    @State private var isManagingRooms = false
    @State private var isChoosingPowerSources = false

    private var roomNames: [String] {
        ((try? JSONDecoder().decode([String].self, from: Data(storedRoomNames.utf8))) ?? [])
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var deviceRooms: [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(storedDeviceRooms.utf8))) ?? [:]
    }

    private var excludedPowerSourceIDs: Set<String> {
        Set((try? JSONDecoder().decode([String].self, from: Data(storedExcludedPowerSources.utf8))) ?? [])
    }

    private var powerSourceDevices: [ShellyDevice] {
        devices.filter { scanner.liveSummaries[$0.host]?.totalPowerWatts != nil }
    }

    private var groupedDevices: [DashboardDeviceGroup] {
        guard grouping != .none else {
            return [DashboardDeviceGroup(id: "all-devices", title: "", devices: devices)]
        }

        let groups = Dictionary(grouping: devices) { device in
            switch grouping {
            case .none:
                ""
            case .room:
                deviceRooms[device.host] ?? "Ohne Raum"
            case .deviceType:
                device.model
            case .firmwareUpdate:
                switch scanner.liveSummaries[device.host]?.firmwareUpdateAvailable {
                case true: "Update verfügbar"
                case false: "Kein Update verfügbar"
                case nil: "Update-Status unbekannt"
                }
            case .reachability:
                switch scanner.liveSummaries[device.host]?.isReachable {
                case true: "Erreichbar"
                case false: "Nicht erreichbar"
                case nil: "Status unbekannt"
                }
            }
        }

        return groups.keys.sorted {
            if grouping == .firmwareUpdate {
                let order = ["Update verfügbar": 0, "Update-Status unbekannt": 1, "Kein Update verfügbar": 2]
                return order[$0, default: 3] < order[$1, default: 3]
            }
            if grouping == .reachability {
                let order = ["Erreichbar": 0, "Status unbekannt": 1, "Nicht erreichbar": 2]
                return order[$0, default: 3] < order[$1, default: 3]
            }
            return $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }.map { title in
            DashboardDeviceGroup(id: title, title: title, devices: groups[title] ?? [])
        }
    }

    private let metricColumns = [
        GridItem(.flexible(), spacing: 16, alignment: .top),
        GridItem(.flexible(), spacing: 16, alignment: .top),
        GridItem(.flexible(), spacing: 16, alignment: .top),
        GridItem(.flexible(), spacing: 16, alignment: .top)
    ]
    private func devicePairs(in group: DashboardDeviceGroup) -> [DashboardDevicePair] {
        stride(from: 0, to: group.devices.count, by: 2).map { index in
            let endIndex = min(index + 2, group.devices.count)
            let pair = Array(group.devices[index..<endIndex])
            return DashboardDevicePair(id: pair[0].id, devices: pair)
        }
    }

    private var reachableCount: Int {
        scanner.liveSummaries.values.filter(\.isReachable).count
    }

    private var totalPower: Double {
        devices
            .filter { !excludedPowerSourceIDs.contains($0.id) }
            .compactMap { scanner.liveSummaries[$0.host]?.totalPowerWatts }
            .reduce(0, +)
    }

    private var includedPowerSourceCount: Int {
        powerSourceDevices.filter { !excludedPowerSourceIDs.contains($0.id) }.count
    }

    private func togglePowerSource(_ device: ShellyDevice) {
        var excluded = excludedPowerSourceIDs
        if excluded.contains(device.id) {
            excluded.remove(device.id)
        } else {
            excluded.insert(device.id)
        }
        storedExcludedPowerSources = String(
            data: (try? JSONEncoder().encode(excluded.sorted())) ?? Data("[]".utf8),
            encoding: .utf8
        ) ?? "[]"
    }

    private var activeComponentCount: Int {
        scanner.liveSummaries.values.flatMap(\.components).filter { $0.isOn == true }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 16) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 54, height: 54)
                    .background(
                        LinearGradient(
                            colors: [Color.green, Color.teal],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 17, style: .continuous)
                    )
                    .shadow(color: .green.opacity(0.22), radius: 12, y: 5)

                VStack(alignment: .leading, spacing: 3) {
                    Text("SMART HOME  /  LIVE")
                        .font(.caption.weight(.bold))
                        .tracking(1.6)
                        .foregroundStyle(.green)
                    Text("Geräteübersicht")
                        .font(.largeTitle.weight(.bold))
                    Text("Dein Zuhause auf einen Blick")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Label("\(reachableCount) von \(devices.count) online", systemImage: "wifi")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.thinMaterial, in: Capsule())

                Button {
                    scanner.refreshSummaries()
                } label: {
                    Label("Aktualisieren", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .tint(.green)
                .disabled(devices.isEmpty)
            }

            if !devices.isEmpty {
                GlassEffectContainer(spacing: 14) {
                    LazyVGrid(columns: metricColumns, spacing: 14) {
                        DashboardMetricCard(
                            title: "Geräte",
                            value: "\(devices.count)",
                            detail: "im Netzwerk gefunden",
                            icon: "sensor",
                            tint: .cyan
                        )
                        DashboardMetricCard(
                            title: "Erreichbar",
                            value: "\(reachableCount)",
                            detail: "Shellys antworten",
                            icon: "wifi",
                            tint: .green
                        )
                        DashboardMetricCard(
                            title: "Eingeschaltet",
                            value: "\(activeComponentCount)",
                            detail: "aktive Kanäle",
                            icon: "power",
                            tint: .orange
                        )
                        Button {
                            isChoosingPowerSources = true
                        } label: {
                            DashboardMetricCard(
                                title: "Momentanverbrauch",
                                value: "\(totalPower.formatted(.number.precision(.fractionLength(1)))) W",
                                detail: "\(includedPowerSourceCount) Shellys einbezogen · Auswahl öffnen",
                                icon: "bolt.fill",
                                tint: .yellow
                            )
                        }
                        .buttonStyle(.plain)
                        .popover(isPresented: $isChoosingPowerSources, arrowEdge: .bottom) {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Quellen für Momentanverbrauch")
                                    .font(.headline)
                                Text("Wähle die Shellys aus, deren Leistung in die Summe eingeht.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Divider()
                                if powerSourceDevices.isEmpty {
                                    ContentUnavailableView(
                                        "Keine Messwerte verfügbar",
                                        systemImage: "bolt.slash",
                                        description: Text("Sobald Shellys aktuelle Leistungswerte melden, erscheinen sie hier.")
                                    )
                                    .frame(width: 320)
                                } else {
                                    ScrollView {
                                        VStack(alignment: .leading, spacing: 2) {
                                            ForEach(powerSourceDevices) { device in
                                                Button {
                                                    togglePowerSource(device)
                                                } label: {
                                                    HStack(spacing: 9) {
                                                        Image(systemName: excludedPowerSourceIDs.contains(device.id)
                                                              ? "circle"
                                                              : "checkmark.circle.fill")
                                                            .foregroundStyle(excludedPowerSourceIDs.contains(device.id)
                                                                             ? Color.secondary
                                                                             : Color.accentColor)
                                                        VStack(alignment: .leading, spacing: 2) {
                                                            Text(device.name)
                                                            Text(device.model)
                                                                .font(.caption)
                                                                .foregroundStyle(.secondary)
                                                        }
                                                        Spacer()
                                                        if let watts = scanner.liveSummaries[device.host]?.totalPowerWatts {
                                                            Text("\(watts.formatted(.number.precision(.fractionLength(1)))) W")
                                                                .font(.caption.monospacedDigit())
                                                                .foregroundStyle(.secondary)
                                                        }
                                                    }
                                                    .contentShape(Rectangle())
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 6)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                    .frame(width: 320)
                                    .frame(maxHeight: 300)
                                }
                            }
                            .padding(14)
                        }
                    }
                }
            }

            HStack(spacing: 12) {
                Label("Gruppieren nach", systemImage: "square.grid.2x2")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("Gruppieren nach", selection: $grouping) {
                    ForEach(DashboardGrouping.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                Spacer()
                Button {
                    isManagingRooms = true
                } label: {
                    Label("Räume verwalten", systemImage: "square.and.pencil")
                }
                .buttonStyle(.bordered)
            }

            if devices.isEmpty {
                ContentUnavailableView(
                    "Noch keine Shellys gefunden",
                    systemImage: "dot.radiowaves.left.and.right",
                    description: Text("Starte die Suche oder gib links einen Hostnamen ein.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(groupedDevices) { group in
                            VStack(alignment: .leading, spacing: 10) {
                                if grouping != .none {
                                    HStack(spacing: 8) {
                                        Text(group.title)
                                            .font(.headline)
                                        Text("\(group.devices.count)")
                                            .font(.caption.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(.quaternary, in: Capsule())
                                    }
                                    .padding(.leading, 2)
                                }

                                LazyVStack(spacing: 14) {
                                    ForEach(devicePairs(in: group)) { pair in
                                        HStack(alignment: .top, spacing: 14) {
                                            ForEach(pair.devices) { device in
                                                DeviceDashboardRow(
                                                    device: device,
                                                    summary: scanner.liveSummaries[device.host],
                                                    scanner: scanner,
                                                    roomNames: roomNames,
                                                    assignedRoom: deviceRooms[device.host],
                                                    onAssignRoom: { assignRoom($0, to: device) },
                                                    onSelect: { onSelect(device) }
                                                )
                                                .frame(maxWidth: .infinity, alignment: .topLeading)
                                            }
                                            if pair.devices.count == 1 {
                                                Spacer(minLength: 0)
                                                    .frame(maxWidth: .infinity)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .topLeading)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 8)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: 1_600, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(isPresented: $isManagingRooms) {
            RoomManagementView(
                rooms: roomNames,
                onAdd: addRooms,
                onRename: renameRoom,
                onDelete: deleteRoom
            )
            .frame(minWidth: 420, minHeight: 420)
        }
    }

    private func addRooms(_ proposedRooms: [String]) {
        var names = roomNames
        for proposedRoom in proposedRooms {
            let room = proposedRoom.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !room.isEmpty,
                  !names.contains(where: { $0.localizedCaseInsensitiveCompare(room) == .orderedSame }) else { continue }
            names.append(room)
        }
        guard names.count != roomNames.count else { return }
        storedRoomNames = String(data: (try? JSONEncoder().encode(names)) ?? Data(), encoding: .utf8) ?? "[]"
        grouping = .room
    }

    private func assignRoom(_ room: String?, to device: ShellyDevice) {
        var assignments = deviceRooms
        if let room {
            assignments[device.host] = room
        } else {
            assignments.removeValue(forKey: device.host)
        }
        storedDeviceRooms = String(data: (try? JSONEncoder().encode(assignments)) ?? Data(), encoding: .utf8) ?? "{}"
    }

    private func renameRoom(_ oldName: String, to proposedName: String) {
        let newName = proposedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty,
              let index = roomNames.firstIndex(of: oldName),
              !roomNames.contains(where: {
                  $0 != oldName && $0.localizedCaseInsensitiveCompare(newName) == .orderedSame
              }) else { return }

        var names = roomNames
        names[index] = newName
        storedRoomNames = String(data: (try? JSONEncoder().encode(names)) ?? Data(), encoding: .utf8) ?? "[]"

        let assignments = deviceRooms.mapValues { room in
            room == oldName ? newName : room
        }
        storedDeviceRooms = String(data: (try? JSONEncoder().encode(assignments)) ?? Data(), encoding: .utf8) ?? "{}"
    }

    private func deleteRoom(_ name: String) {
        let names = roomNames.filter { $0 != name }
        storedRoomNames = String(data: (try? JSONEncoder().encode(names)) ?? Data(), encoding: .utf8) ?? "[]"

        let assignments = deviceRooms.filter { $0.value != name }
        storedDeviceRooms = String(data: (try? JSONEncoder().encode(assignments)) ?? Data(), encoding: .utf8) ?? "{}"
    }
}

private struct RoomManagementView: View {
    @Environment(\.dismiss) private var dismiss
    let rooms: [String]
    let onAdd: ([String]) -> Void
    let onRename: (String, String) -> Void
    let onDelete: (String) -> Void
    @State private var newRoomNames = ""

    private var parsedNewRoomNames: [String] {
        newRoomNames
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Mehrere Räume anlegen") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Ein Raum pro Zeile")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        TextEditor(text: $newRoomNames)
                            .font(.body)
                            .frame(minHeight: 72, maxHeight: 120)
                            .overlay {
                                RoundedRectangle(cornerRadius: 7)
                                    .strokeBorder(.quaternary, lineWidth: 1)
                                    .allowsHitTesting(false)
                            }

                        HStack {
                            Spacer()
                            Button {
                                onAdd(parsedNewRoomNames)
                                newRoomNames = ""
                            } label: {
                                Label("Räume anlegen", systemImage: "plus")
                            }
                            .disabled(parsedNewRoomNames.isEmpty)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Vorhandene Räume") {
                    if rooms.isEmpty {
                        Text("Noch keine Räume angelegt.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(rooms, id: \.self) { room in
                            RoomManagementRow(room: room, onRename: onRename, onDelete: onDelete)
                        }
                    }
                }
            }
            .navigationTitle("Räume verwalten")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
    }
}

private struct RoomManagementRow: View {
    let room: String
    let onRename: (String, String) -> Void
    let onDelete: (String) -> Void
    @State private var draft: String
    @State private var showingDeleteConfirmation = false

    init(room: String, onRename: @escaping (String, String) -> Void, onDelete: @escaping (String) -> Void) {
        self.room = room
        self.onRename = onRename
        self.onDelete = onDelete
        _draft = State(initialValue: room)
    }

    private var hasChanges: Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines) != room
    }

    var body: some View {
        HStack(spacing: 10) {
            TextField("Raumname", text: $draft)
                .onSubmit(save)

            Button("Speichern", action: save)
                .controlSize(.small)
                .disabled(!hasChanges || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Button(role: .destructive) {
                showingDeleteConfirmation = true
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Raum löschen")
            .confirmationDialog(
                "Raum „\(room)“ löschen?",
                isPresented: $showingDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Raum löschen", role: .destructive) { onDelete(room) }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Geräte in diesem Raum werden keiner Raumgruppe mehr zugeordnet.")
            }
        }
        .padding(.vertical, 4)
    }

    private func save() {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hasChanges, !name.isEmpty else { return }
        onRename(room, name)
    }
}

private struct DashboardMetricCard: View {
    let title: String
    let value: String
    let detail: String
    let icon: String
    let tint: Color

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 42, height: 42)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 13, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.title2.weight(.bold).monospacedDigit())
                    .contentTransition(.numericText())
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
        .glassEffect(
            .regular.tint(tint.opacity(0.13)),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.16), lineWidth: 1)
        }
    }
}

private struct FirmwareUpdateAction: View {
    let device: ShellyDevice
    let update: ShellyFirmwareUpdateInfo
    let scanner: DeviceScanner

    private var updateKey: String {
        "\(device.host)|firmware-update"
    }

    private var isStarting: Bool {
        scanner.busyComponents.contains(updateKey)
    }

    private var hasStarted: Bool {
        scanner.startedFirmwareUpdates.contains(device.host)
    }

    var body: some View {
        Button {
            Task {
                await scanner.startFirmwareUpdate(for: device, stage: update.stage)
            }
        } label: {
            HStack(spacing: 5) {
                if isStarting {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: hasStarted ? "checkmark.circle.fill" : "arrow.triangle.2.circlepath")
                }
                Text("FW \(device.firmware) → \(update.version ?? "unbekannt")")
                    .lineLimit(1)
            }
            .font(.caption2.weight(.medium).monospacedDigit())
            .foregroundStyle(hasStarted ? Color.secondary : Color.orange)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background((hasStarted ? Color.secondary : Color.orange).opacity(0.10), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isStarting || hasStarted)
        .help("Firmware auf Version \(update.version ?? "unbekannt") aktualisieren")
    }
}

private struct DeviceDashboardRow: View {
    let device: ShellyDevice
    let summary: ShellyDeviceSummary?
    let scanner: DeviceScanner
    let roomNames: [String]
    let assignedRoom: String?
    let onAssignRoom: (String?) -> Void
    let onSelect: () -> Void
    @State private var brightnessDrafts: [String: Double] = [:]

    private var activeChannels: Int {
        summary?.components.filter { $0.isOn == true }.count ?? 0
    }

    private var deviceIcon: String {
        if device.model.localizedCaseInsensitiveContains("dimmer") { return "lightbulb"}
        if device.model.localizedCaseInsensitiveContains("plug") { return "powerplug.fill"}
        if device.model.localizedCaseInsensitiveContains("roller") { return "blinds.horizontal.closed"}
        if device.model.localizedCaseInsensitiveContains("pm") { return "bolt"}
        return "sensor"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: deviceIcon)
                    .font(.headline)
                    .foregroundStyle(activeChannels > 0 ? .green : .secondary)
                    .frame(width: 40, height: 40)
                    .background(
                        activeChannels > 0 ? Color.green.opacity(0.14) : Color.secondary.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Button(action: onSelect) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(device.name)
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("\(device.model)  ·  Gen \(device.generation)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if let webURL = URL(string: "http://\(device.address)") {
                        Link(destination: webURL) {
                            Label(device.address, systemImage: "arrow.up.right.square")
                                .font(.caption2.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .help("Shelly-Weboberfläche unter \(device.address) öffnen")
                        .accessibilityLabel("IP-Adresse \(device.address), Weboberfläche öffnen")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 7) {
                    if let watts = summary?.totalPowerWatts {
                        Label("\(watts.formatted(.number.precision(.fractionLength(1)))) W",
                              systemImage: "bolt.fill")
                            .font(.callout.weight(.semibold).monospacedDigit())
                            .foregroundStyle(watts > 0 ? .yellow : .secondary)
                    } else if summary?.isReachable == false {
                        Label("Offline", systemImage: "wifi.slash")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    } else if summary == nil {
                        ProgressView().controlSize(.small)
                    }

                    HStack(spacing: 8) {
                        Menu {
                            Button("Ohne Raum") { onAssignRoom(nil) }
                            if !roomNames.isEmpty {
                                Divider()
                                ForEach(roomNames, id: \.self) { room in
                                    Button(room) { onAssignRoom(room) }
                                }
                            } else {
                                Text("Über „Raum hinzufügen“ Räume anlegen")
                            }
                        } label: {
                            Label(assignedRoom ?? "Raum", systemImage: "door.left.hand.open")
                        }
                        .menuStyle(.borderlessButton)
                        .controlSize(.small)
                        .help("Gerät einem Raum zuweisen")

                        Button("Details", action: onSelect)
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                    }
                }
            }

            HStack(spacing: 8) {
                statusBadge(
                    title: summary == nil ? "Status wird geladen" : summary?.isReachable == false ? "Nicht erreichbar" : "Erreichbar",
                    icon: summary == nil ? "arrow.clockwise" : summary?.isReachable == false ? "wifi.slash" : "checkmark.circle.fill",
                    tint: summary == nil ? .secondary : summary?.isReachable == false ? .orange : .green
                )
                if let summary {
                    statusBadge(
                        title: "\(activeChannels) / \(summary.components.count) aktiv",
                        icon: "switch.2",
                        tint: activeChannels > 0 ? .green : .secondary
                    )
                }
                if let summary, summary.firmwareUpdateAvailable == true {
                    FirmwareUpdateAction(device: device, update: summary.firmwareUpdate, scanner: scanner)
                } else if device.firmware != "—" {
                    statusBadge(title: "FW \(device.firmware)", icon: "arrow.triangle.2.circlepath", tint: .secondary)
                }
                Spacer(minLength: 0)
            }

            if let summary, !summary.components.isEmpty {
                Rectangle()
                    .fill(.quaternary)
                    .frame(height: 1)

                VStack(spacing: 9) {
                    ForEach(summary.components) { component in
                        componentRow(component)
                    }
                }
            } else if summary?.isReachable == true {
                Text("Keine schaltbaren Ausgänge oder Rolladen gemeldet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if summary?.isReachable == false {
                Label("Prüfe Netzwerk oder Zugangsdaten.", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Status wird geladen …")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Avoid a live blur/material layer for every card in the scrolling grid.
        // Dozens of independently composited materials were causing costly
        // AppKit layout/transaction work during scroll updates.
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    activeChannels > 0 ? Color.green.opacity(0.28) : Color.primary.opacity(0.07),
                    lineWidth: 1
                )
        }
    }

    private func statusBadge(title: String, icon: String, tint: Color) -> some View {
        Label(title, systemImage: icon)
            .font(.caption2.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(tint.opacity(0.10), in: Capsule())
            .lineLimit(1)
    }

    @ViewBuilder
    private func componentRow(_ component: ShellyComponentSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Label(component.title, systemImage: icon(for: component.type))
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)

                if let power = component.powerWatts {
                    Text("\(power.formatted(.number.precision(.fractionLength(1)))) W")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let voltage = component.voltageVolts {
                    metricPill("\(voltage.formatted(.number.precision(.fractionLength(1)))) V", icon: "waveform.path")
                }
                if let current = component.currentAmps {
                    metricPill("\(current.formatted(.number.precision(.fractionLength(2)))) A", icon: "arrow.left.arrow.right")
                }
                if let energy = component.energyWattHours {
                    metricPill("\(energy.formatted(.number.precision(.fractionLength(0)))) Wh", icon: "sum")
                }

                Spacer(minLength: 5)

                if component.type == "switch" || component.type == "light" {
                    Toggle("Ein", isOn: Binding(
                        get: { component.isOn ?? false },
                        set: { enabled in
                            Task { await scanner.setComponent(component, on: enabled, for: device) }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(scanner.busyComponents.contains("\(device.host)|\(component.id)"))
                    .accessibilityLabel("\(component.title) schalten")
                } else if component.type == "cover" {
                    Text(component.position.map { "\(Int($0.rounded())) %" } ?? "—")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)
                    Button("Auf") { Task { await scanner.moveCover(component, action: "open", for: device) } }
                        .controlSize(.small)
                        .disabled(scanner.busyComponents.contains("\(device.host)|\(component.id)"))
                    Button("Stopp") { Task { await scanner.moveCover(component, action: "stop", for: device) } }
                        .controlSize(.small)
                        .disabled(scanner.busyComponents.contains("\(device.host)|\(component.id)"))
                    Button("Ab") { Task { await scanner.moveCover(component, action: "close", for: device) } }
                        .controlSize(.small)
                        .disabled(scanner.busyComponents.contains("\(device.host)|\(component.id)"))
                }
            }

            if component.type == "light", let brightness = component.brightness {
                HStack(spacing: 10) {
                    Label("Dimmen", systemImage: "sun.max")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 78, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { brightnessDrafts[component.id] ?? brightness },
                            set: { brightnessDrafts[component.id] = $0 }
                        ),
                        in: 1...100,
                        step: 1,
                        onEditingChanged: { editing in
                            guard !editing else { return }
                            let value = Int((brightnessDrafts[component.id] ?? brightness).rounded())
                            brightnessDrafts[component.id] = nil
                            Task { await scanner.setBrightness(component, value: value, for: device) }
                        }
                    )
                    .disabled(scanner.busyComponents.contains("\(device.host)|\(component.id)"))
                    Text("\(Int((brightnessDrafts[component.id] ?? brightness).rounded())) %")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .frame(width: 42, alignment: .trailing)
                }
                .padding(.leading, 2)
            }
        }
    }

    private func metricPill(_ value: String, icon: String) -> some View {
        Label(value, systemImage: icon)
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private func icon(for type: String) -> String {
        switch type {
        case "light": "lightbulb"
        case "cover": "blinds.horizontal.closed"
        default: "powerplug"
        }
    }
}

private struct CredentialsSettings: View {
    @Environment(\.dismiss) private var dismiss
    let credentials: CredentialsStore
    let devices: [ShellyDevice]
    let onApply: () -> Void
    @State private var rules: [CredentialRule]
    @State private var saveError: String?

    init(credentials: CredentialsStore, devices: [ShellyDevice], onApply: @escaping () -> Void) {
        self.credentials = credentials
        self.devices = devices
        self.onApply = onApply
        _rules = State(initialValue: credentials.rules)
    }

    private var deviceTypes: [String] {
        Array(Set(devices.map(\.model))).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Shelly-Zugangsdaten")
                .font(.title2).fontWeight(.semibold)
            Text("Ordne dieselben Zugangsdaten mehreren Gerätetypen oder Geräten zu. Eine optionale Fallback-Regel gilt für alle übrigen Geräte.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if rules.isEmpty {
                ContentUnavailableView(
                    "Keine Zuordnungen",
                    systemImage: "key",
                    description: Text("Füge eine Zuordnung für Gerätetypen oder einzelne Geräte hinzu. Sonstige Geräte können eine eigene Fallback-Zuordnung erhalten.")
                )
                .frame(minHeight: 130)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach($rules) { $rule in
                            GroupBox {
                                VStack(alignment: .leading, spacing: 9) {
                                    HStack {
                                        Picker("Gilt für", selection: $rule.scope) {
                                            ForEach(CredentialScope.allCases) { scope in
                                                Text(scope.title).tag(scope)
                                            }
                                        }
                                        Spacer()
                                        Button(role: .destructive) {
                                            rules.removeAll { $0.id == rule.id }
                                        } label: {
                                            Image(systemName: "trash")
                                        }
                                        .buttonStyle(.borderless)
                                        .help("Zuordnung entfernen")
                                    }

                                    if rule.scope == .deviceType {
                                        CredentialMultiSelectPicker(
                                            title: rule.targets.isEmpty ? "Gerätetypen auswählen" : "\(rule.targets.count) Gerätetypen ausgewählt",
                                            systemImage: "square.stack.3d.up",
                                            options: Array(Set(deviceTypes + rule.targets)).sorted().map {
                                                CredentialSelectionOption(id: $0, title: $0)
                                            },
                                            selection: $rule.targets
                                        )
                                    } else if rule.scope == .device {
                                        let knownOptions = devices.map {
                                            CredentialSelectionOption(id: $0.host, title: "\($0.name) · \($0.host)")
                                        }
                                        let unknownOptions = rule.targets
                                            .filter { target in
                                                !devices.contains(where: { $0.host.localizedCaseInsensitiveCompare(target) == .orderedSame })
                                            }
                                            .sorted()
                                            .map { CredentialSelectionOption(id: $0, title: $0) }
                                        CredentialMultiSelectPicker(
                                            title: rule.targets.isEmpty ? "Geräte auswählen" : "\(rule.targets.count) Geräte ausgewählt",
                                            systemImage: "sensor.tag.radiowaves.forward",
                                            options: knownOptions + unknownOptions,
                                            selection: $rule.targets
                                        )
                                    } else {
                                        Text("Diese Anmeldedaten gelten für alle Geräte ohne passende Geräte- oder Gerätetyp-Zuordnung.")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }

                                    TextField("Benutzername", text: $rule.username)
                                    SecureField("Passwort", text: $rule.password)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .frame(minHeight: 160, maxHeight: 420)
            }

            Menu("Zuordnung hinzufügen", systemImage: "plus") {
                ForEach(CredentialScope.allCases) { scope in
                    Button(scope.title) { addRule(scope) }
                }
            }

            HStack {
                Text("Wird verschlüsselt im macOS-Schlüsselbund gespeichert.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Abbrechen") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Anwenden") {
                    do {
                        try credentials.apply(rules: rules)
                        onApply()
                        dismiss()
                    } catch {
                        saveError = error.localizedDescription
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(minWidth: 520, idealWidth: 520, maxWidth: 520, minHeight: 400, maxHeight: 620)
        .alert("Zugangsdaten konnten nicht gespeichert werden", isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button("OK", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? "Bitte prüfe den Zugriff auf den macOS-Schlüsselbund.")
        }
    }

    private func addRule(_ scope: CredentialScope) {
        let targets: Set<String>
        switch scope {
        case .otherDevices:
            targets = []
        case .deviceType:
            targets = []
        case .device:
            targets = []
        }
        rules.append(CredentialRule(scope: scope, targets: targets))
    }
}

private struct CredentialSelectionOption: Identifiable {
    let id: String
    let title: String
}

private struct CredentialMultiSelectPicker: View {
    let title: String
    let systemImage: String
    let options: [CredentialSelectionOption]
    @Binding var selection: Set<String>
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Label(title, systemImage: systemImage)
        }
        .buttonStyle(.borderless)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Mehrfachauswahl")
                    .font(.headline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(options) { option in
                            Button {
                                if selection.contains(option.id) {
                                    selection.remove(option.id)
                                } else {
                                    selection.insert(option.id)
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: selection.contains(option.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selection.contains(option.id) ? Color.accentColor : Color.secondary)
                                    Text(option.title)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                }
                .frame(minWidth: 280, maxWidth: 360, minHeight: 100, maxHeight: 280)
                Divider()
                HStack {
                    Text("\(selection.count) ausgewählt")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Fertig") { isPresented = false }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(10)
            }
        }
    }
}

private struct DeviceDetail: View {
    let device: ShellyDevice
    let credentials: CredentialsStore
    let onBack: () -> Void
    @Binding var showingCredentials: Bool
    @State private var controller: DeviceController
    @State private var tab = "Status"
    @State private var confirmReboot = false

    init(device: ShellyDevice, credentials: CredentialsStore, showingCredentials: Binding<Bool>, onBack: @escaping () -> Void) {
        self.device = device
        self.credentials = credentials
        self.onBack = onBack
        _showingCredentials = showingCredentials
        _controller = State(initialValue: DeviceController(device: device, credentials: credentials))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: onBack) {
                    Label("Übersicht", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                VStack(alignment: .leading, spacing: 3) {
                    Text(device.name).font(.title2).fontWeight(.semibold)
                    Text("\(device.model) · Gen \(device.generation) · \(device.host)")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let url = URL(string: "http://\(device.host)") {
                    Link(destination: url) {
                        Label("Web UI", systemImage: "safari")
                    }
                }
                Button {
                    Task { await controller.refresh() }
                } label: {
                    Label("Aktualisieren", systemImage: "arrow.clockwise")
                }
                Button(role: .destructive) {
                    confirmReboot = true
                } label: {
                    Label("Neustart", systemImage: "restart")
                }
            }
            .padding()
            Divider()
            TabView(selection: $tab) {
                DeviceStatusPanel(device: device, controller: controller)
                    .tabItem { Label("Übersicht", systemImage: "waveform.path.ecg") }
                    .tag("Status")
                DeviceControlsPanel(controller: controller)
                    .tabItem { Label("Steuerung", systemImage: "switch.2") }
                    .tag("Steuerung")
                DeviceSettingsPanel(controller: controller)
                    .tabItem { Label("Einstellungen", systemImage: "gearshape") }
                    .tag("Einstellungen")
                DeviceAdvancedPanel(controller: controller)
                    .tabItem { Label("Erweitert", systemImage: "ellipsis.circle") }
                    .tag("Erweitert")
            }
            .padding(.horizontal, 12)
        }
        .task { await controller.refresh() }
        .onChange(of: credentials.revision) { _, _ in
            Task { await controller.refresh() }
        }
        .alert("Neustart bestätigen", isPresented: $confirmReboot) {
            Button("Abbrechen", role: .cancel) {}
            Button("Neustart", role: .destructive) { Task { await controller.reboot() } }
        } message: {
            Text("Das Gerät \(device.name) wird neu gestartet.")
        }
        .alert(
            controller.errorMessage?.contains("401") == true ? "Anmeldung erforderlich" : "Gerätefehler",
            isPresented: Binding(
                get: { controller.errorMessage != nil },
                set: { if !$0 { controller.errorMessage = nil } }
            )
        ) {
            if controller.errorMessage?.contains("401") == true {
                Button("Zugangsdaten zuordnen") {
                    controller.errorMessage = nil
                    showingCredentials = true
                }
            }
            Button("OK") { controller.errorMessage = nil }
        } message: {
            if controller.errorMessage?.contains("401") == true {
                Text("Das Gerät hat die Anfrage abgewiesen. Prüfe in der zentralen Zugangsdatenverwaltung Benutzername, Passwort und die Zuordnung für diesen Gerätetyp oder dieses Gerät.")
            } else {
                Text(controller.errorMessage ?? "")
            }
        }
    }
}

private struct DeviceStatusPanel: View {
    let device: ShellyDevice
    let controller: DeviceController

    private var summary: ShellyDeviceSummary {
        ShellyStatusParser.parse(controller.status, generation: device.generationNumber)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Gerät") {
                    Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 10) {
                        GridRow { Text("Modell"); Text(device.model); Text("Generation"); Text(device.generation) }
                        GridRow { Text("Firmware"); Text(device.firmware); Text("MAC"); Text(device.mac) }
                        GridRow { Text("Adresse"); Text(device.host); Text("Signal"); Text(device.rssi) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Aktueller Verbrauch") {
                    if controller.status.isEmpty {
                        ContentUnavailableView("Status wird geladen", systemImage: "arrow.clockwise",
                                               description: Text("Die App fragt das Gerät ab."))
                            .frame(minHeight: 100)
                    } else if summary.components.contains(where: { $0.powerWatts != nil }) {
                        VStack(alignment: .leading, spacing: 8) {
                            if let total = summary.totalPowerWatts {
                                Label("\(total.formatted(.number.precision(.fractionLength(1)))) W gesamt",
                                      systemImage: "bolt.fill")
                                    .font(.title3.weight(.semibold))
                            }
                            ForEach(summary.components.filter { $0.type == "energy" || $0.powerWatts != nil }) { component in
                                if component.powerWatts != nil || component.currentAmps != nil {
                                    LabeledContent(component.title) {
                                        VStack(alignment: .trailing, spacing: 2) {
                                            if let power = component.powerWatts {
                                                Text("\(power.formatted(.number.precision(.fractionLength(1)))) W")
                                                    .monospacedDigit()
                                            }
                                            if let current = component.currentAmps {
                                                Text("\(current.formatted(.number.precision(.fractionLength(2)))) A")
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .monospacedDigit()
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text("Dieses Gerät meldet keinen aktuellen Stromverbrauch.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                GroupBox("Ausgänge und Positionen") {
                    if summary.components.isEmpty {
                        Text("Keine schaltbaren Ausgänge oder Positionen gemeldet.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(summary.components.filter { $0.type != "energy" }) { component in
                                HStack {
                                    Label(component.title, systemImage: component.type == "cover" ? "blinds.horizontal.closed" : component.type == "light" ? "lightbulb" : "powerplug")
                                    Spacer()
                                    if let isOn = component.isOn {
                                        Text(isOn ? "Ein" : "Aus")
                                    }
                                    if let brightness = component.brightness {
                                        Text("\(Int(brightness.rounded())) %")
                                    }
                                    if let position = component.position {
                                        Text("Position \(Int(position.rounded())) %")
                                    }
                                }
                                .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding()
        }
    }
}

private struct DeviceAdvancedPanel: View {
    let controller: DeviceController
    @State private var section = "Protokolle"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Erweiterte Werkzeuge")
                    .font(.headline)
                Spacer()
                Picker("Bereich", selection: $section) {
                    ForEach(["Protokolle", "Skripte", "KVS", "Zeitpläne", "Export", "RPC", "Rohdaten"], id: \.self) {
                        Text($0).tag($0)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 200)
            }
            Group {
                switch section {
                case "Skripte": ScriptManagerPanel(controller: controller)
                case "KVS": KVSPanel(controller: controller)
                case "Zeitpläne": SchedulePanel(controller: controller)
                case "Export": DeviceBackupPanel(controller: controller)
                case "RPC": RPCConsolePanel(controller: controller)
                case "Rohdaten": DeviceRawDataPanel(controller: controller)
                default: DeviceLogsPanel(controller: controller)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding()
    }
}

private struct DeviceRawDataPanel: View {
    let controller: DeviceController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                GroupBox("Statusdaten (JSON)") {
                    JSONText(controller.rawJSON(controller.status))
                }
                GroupBox("Konfiguration (JSON)") {
                    JSONText(controller.rawJSON(controller.config))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct SwitchViewState: Identifiable {
    let id: Int
    let isOn: Bool
}

private struct LightViewState: Identifiable {
    let id: Int
    let isOn: Bool
    let brightness: Double
}

private struct DeviceLogsPanel: View {
    let controller: DeviceController
    @State private var autoScroll = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Geräteprotokoll").font(.headline)
                Spacer()
                Toggle("Automatisch", isOn: $autoScroll)
                    .toggleStyle(.switch)
                    .labelsHidden()
                Button(controller.isReceivingLogs ? "Stoppen" : "Protokoll starten") {
                    if controller.isReceivingLogs {
                        controller.stopLogs()
                    } else {
                        Task { await controller.startLogs() }
                    }
                }
            }
            if controller.logs.isEmpty {
                ContentUnavailableView("Keine Protokolleinträge",
                                       systemImage: "text.alignleft",
                                       description: Text("Starte die Protokollübertragung."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(controller.logs.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(8)
                }
                .background(.background.secondary)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding()
        .onDisappear { controller.stopLogs() }
    }
}

private struct DeviceControlsPanel: View {
    let controller: DeviceController
    @State private var busySwitch: Int?
    @State private var busyLight: Int?
    @State private var brightnessDrafts: [Int: Double] = [:]

    private var switches: [SwitchViewState] {
        if controller.device.generationNumber == 1 {
            let relays = controller.status[" relays"] as? [[String: Any]]
                ?? controller.status["relays"] as? [[String: Any]] ?? []
            return relays.enumerated().map { index, relay in
                SwitchViewState(id: index, isOn: relay["ison"] as? Bool ?? false)
            }
        }
        return controller.status.keys.compactMap { key in
            guard key.hasPrefix("switch:"),
                  let index = Int(key.dropFirst("switch:".count)),
                  let state = controller.status[key] as? [String: Any] else { return nil }
            return SwitchViewState(id: index, isOn: state["output"] as? Bool ?? false)
        }.sorted { $0.id < $1.id }
    }

    private var lights: [LightViewState] {
        guard controller.device.generationNumber >= 2 else { return [] }
        return controller.status.keys.compactMap { key in
            guard key.hasPrefix("light:"),
                  let index = Int(key.dropFirst("light:".count)),
                  let state = controller.status[key] as? [String: Any] else { return nil }
            let brightness = (state["brightness"] as? NSNumber)?.doubleValue ?? 100
            return LightViewState(id: index,
                                  isOn: state["output"] as? Bool ?? false,
                                  brightness: min(max(brightness, 0), 100))
        }.sorted { $0.id < $1.id }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                GroupBox("Steuergeräte") {
                    if switches.isEmpty && lights.isEmpty {
                        ContentUnavailableView("Keine Steuergeräte gefunden",
                                               systemImage: "switch.2",
                                               description: Text("Für dieses Gerät wurden keine schaltbaren Komponenten im Status gemeldet."))
                            .frame(minHeight: 120)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(switches) { item in
                                HStack {
                                    Label("Ausgang \(item.id + 1)", systemImage: "powerplug")
                                    Spacer()
                                    Toggle("Ein", isOn: Binding(
                                        get: { item.isOn },
                                        set: { enabled in
                                            busySwitch = item.id
                                            Task {
                                                await controller.setSwitch(id: item.id, on: enabled)
                                                busySwitch = nil
                                            }
                                        }
                                    ))
                                    .labelsHidden()
                                    .disabled(busySwitch != nil)
                                }
                                .padding(.vertical, 5)
                            }

                            ForEach(lights) { item in
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Label("Licht \(item.id + 1)", systemImage: "lightbulb")
                                        Spacer()
                                        Toggle("Ein", isOn: Binding(
                                            get: { item.isOn },
                                            set: { enabled in
                                                busyLight = item.id
                                                Task {
                                                    await controller.setLight(id: item.id, on: enabled)
                                                    busyLight = nil
                                                }
                                            }
                                        ))
                                        .labelsHidden()
                                        .disabled(busyLight != nil)
                                    }
                                    HStack(spacing: 12) {
                                        Image(systemName: "sun.min")
                                            .foregroundStyle(.secondary)
                                        Slider(
                                            value: Binding(
                                                get: { brightnessDrafts[item.id] ?? item.brightness },
                                                set: { brightnessDrafts[item.id] = $0 }
                                            ),
                                            in: 1...100,
                                            step: 1,
                                            onEditingChanged: { editing in
                                                guard !editing else { return }
                                                let value = Int((brightnessDrafts[item.id] ?? item.brightness).rounded())
                                                brightnessDrafts[item.id] = nil
                                                busyLight = item.id
                                                Task {
                                                    await controller.setLight(id: item.id, brightness: value)
                                                    busyLight = nil
                                                }
                                            }
                                        )
                                        .disabled(busyLight != nil)
                                        Text("\(Int((brightnessDrafts[item.id] ?? item.brightness).rounded())) %")
                                            .monospacedDigit()
                                            .frame(width: 42, alignment: .trailing)
                                        Image(systemName: "sun.max")
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.leading, 24)
                                }
                                .padding(.vertical, 5)
                            }
                        }
                    }
                }
                GroupBox("Information") {
                    Text("Schalt- und Dimmwerte werden direkt an das Gerät gesendet. Statusdaten werden nach dem Befehl neu geladen.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
        }
    }
}

private struct DeviceSettingsPanel: View {
    let controller: DeviceController
    @State private var updateStage: Bool?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox("Zugriff") {
                    Label("Zugangsdaten zentral über die Schlüssel-Schaltfläche neben der Geräteliste verwalten. Einzelne Geräte überschreiben Gerätetypen; Gerätetypen überschreiben den Standard.", systemImage: "key")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Dienste") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("Shelly Cloud", systemImage: "cloud")
                            Spacer()
                            Button("Aktivieren") { Task { await controller.setCloud(enabled: true) } }
                            Button("Deaktivieren") { Task { await controller.setCloud(enabled: false) } }
                        }
                        HStack {
                            Label("MQTT", systemImage: "point.3.connected.trianglepath.dotted")
                            Spacer()
                            Button("Aktivieren") { Task { await controller.setMQTT(enabled: true) } }
                            Button("Deaktivieren") { Task { await controller.setMQTT(enabled: false) } }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Firmware") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Button("Updates prüfen") { Task { await controller.checkFirmware() } }
                            Button("Stabil aktualisieren") { updateStage = true }
                            Button("Beta aktualisieren") { updateStage = false }
                        }
                        if !controller.firmwareReport.isEmpty {
                            JSONText(controller.rawJSON(controller.firmwareReport))
                        }
                        if !controller.firmwareOperation.isEmpty {
                            Text(controller.firmwareOperation).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Konfigurationsdaten") {
                    JSONText(controller.rawJSON(controller.config))
                }
            }
            .padding()
        }
        .confirmationDialog("Firmware aktualisieren?", isPresented: Binding(
            get: { updateStage != nil },
            set: { if !$0 { updateStage = nil } }
        )) {
            Button("Jetzt installieren", role: .destructive) {
                if let stable = updateStage { Task { await controller.updateFirmware(stable: stable) } }
                updateStage = nil
            }
            Button("Abbrechen", role: .cancel) { updateStage = nil }
        } message: {
            Text("Das Gerät wird die Firmware laden und anschließend möglicherweise neu starten.")
        }
    }
}

private struct ScriptManagerPanel: View {
    let controller: DeviceController
    @State private var newName = ""
    @State private var selectedID: Int?
    @State private var code = ""
    @State private var isLoadingCode = false
    @State private var confirmDeleteID: Int?

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Skripte").font(.headline)
                    Spacer()
                    Button { Task { await controller.loadScripts() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                HStack {
                    TextField("Neuer Skriptname", text: $newName)
                    Button {
                        let name = newName
                        newName = ""
                        Task { await controller.createScript(name: name) }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                List(selection: $selectedID) {
                    ForEach(0..<controller.scripts.count, id: \.self) { index in
                        let script = controller.scripts[index]
                        VStack(alignment: .leading) {
                            Text(script["name"] as? String ?? "Skript")
                            Text("ID \(script.scriptID) · \((script["enable"] as? Bool ?? false) ? "aktiv" : "inaktiv")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(Optional(script.scriptID))
                    }
                }
                .listStyle(.bordered)
            }
            .frame(minWidth: 210, idealWidth: 260)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Skript-Editor").font(.headline)
                    Spacer()
                    if let id = selectedID {
                        Button("Laden") {
                            isLoadingCode = true
                            Task {
                                code = await controller.scriptCode(id: id)
                                isLoadingCode = false
                            }
                        }
                        Button("Speichern") { Task { await controller.saveScript(id: id, code: code) } }
                        Button("Start") { Task { await controller.runScript(id: id, running: true) } }
                        Button("Stopp") { Task { await controller.runScript(id: id, running: false) } }
                    }
                }
                if let id = selectedID {
                    HStack {
                        Button("Aktivieren") { Task { await controller.setScript(id: id, enabled: true) } }
                        Button("Deaktivieren") { Task { await controller.setScript(id: id, enabled: false) } }
                        Button("Löschen", role: .destructive) { confirmDeleteID = id }
                    }
                }
                TextEditor(text: $code)
                    .font(.system(.body, design: .monospaced))
                    .overlay { RoundedRectangle(cornerRadius: 6).stroke(.quaternary) }
                    .disabled(selectedID == nil || isLoadingCode)
            }
            .padding(.leading, 12)
        }
        .padding()
        .task { await controller.loadScripts() }
        .confirmationDialog("Skript löschen?", isPresented: Binding(
            get: { confirmDeleteID != nil },
            set: { if !$0 { confirmDeleteID = nil } }
        )) {
            Button("Löschen", role: .destructive) {
                if let id = confirmDeleteID { Task { await controller.deleteScript(id: id) } }
                confirmDeleteID = nil
            }
        }
    }
}

private struct KVSPanel: View {
    let controller: DeviceController
    @State private var key = ""
    @State private var value = ""
    @State private var editingKey: String?
    @State private var confirmDeleteKey: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Key-Value Storage").font(.headline)
                Spacer()
                Button("Neu laden") { Task { await controller.loadKVS() } }
            }
            if controller.device.generationNumber == 1 {
                ContentUnavailableView("KVS nicht verfügbar", systemImage: "key",
                                       description: Text("Die Shelly-KVS-API ist in dieser App für Gen2+ Geräte vorgesehen."))
            } else {
                HStack(spacing: 12) {
                    List(0..<controller.keyValues.count, id: \.self) { index in
                        let entry = controller.keyValues[index]
                        let itemKey = entry["key"] as? String ?? ""
                        VStack(alignment: .leading) {
                            Text(itemKey).fontWeight(.medium)
                            Text(String(describing: entry["value"] ?? ""))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        .contextMenu {
                            Button("Bearbeiten") {
                                key = itemKey
                                value = String(describing: entry["value"] ?? "")
                                editingKey = itemKey
                            }
                            Button("Löschen", role: .destructive) { confirmDeleteKey = itemKey }
                        }
                    }
                    .frame(minWidth: 250)
                    Form {
                        TextField("Schlüssel", text: $key)
                            .disabled(editingKey != nil)
                        TextField("Wert", text: $value, axis: .vertical)
                            .lineLimit(3...8)
                        HStack {
                            Button(editingKey == nil ? "Hinzufügen" : "Speichern") {
                                Task {
                                    await controller.setKVS(key: key, value: value)
                                    key = ""
                                    value = ""
                                    editingKey = nil
                                }
                            }
                            .disabled(key.isEmpty)
                            if editingKey != nil {
                                Button("Abbrechen") {
                                    key = ""
                                    value = ""
                                    editingKey = nil
                                }
                            }
                        }
                    }
                    .formStyle(.grouped)
                    .frame(minWidth: 300)
                }
                .task { await controller.loadKVS() }
            }
        }
        .padding()
        .confirmationDialog("KVS-Eintrag löschen?", isPresented: Binding(
            get: { confirmDeleteKey != nil },
            set: { if !$0 { confirmDeleteKey = nil } }
        )) {
            Button("Löschen", role: .destructive) {
                if let key = confirmDeleteKey { Task { await controller.deleteKVS(key: key) } }
                confirmDeleteKey = nil
            }
        }
    }
}

private struct SchedulePanel: View {
    let controller: DeviceController
    @State private var newJobJSON = #"{"timespec":"0 0 * * *","calls":[]}"#
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Zeitpläne").font(.headline)
                Spacer()
                Button("Neu laden") { Task { await controller.loadSchedules() } }
            }
            List(0..<controller.schedules.count, id: \.self) { index in
                let schedule = controller.schedules[index]
                let id = schedule["id"] as? Int
                HStack {
                    VStack(alignment: .leading) {
                        Text("Zeitplan \(schedule["id"].map(String.init(describing:)) ?? "")")
                            .fontWeight(.medium)
                        Text(controller.rawJSON(schedule))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let id {
                        Button("Aktivieren") { Task { await controller.setSchedule(id: id, enabled: true) } }
                        Button("Deaktivieren") { Task { await controller.setSchedule(id: id, enabled: false) } }
                        Button(role: .destructive) {
                            Task { await controller.deleteSchedule(id: id) }
                        } label: { Image(systemName: "trash") }
                    }
                }
            }
            Text("Neuen Zeitplan als Shelly Schedule.Create JSON-Payload anlegen. Das JSON enthält zum Beispiel timespec und calls.")
                .font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $newJobJSON)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 100, maxHeight: 150)
                .overlay { RoundedRectangle(cornerRadius: 6).stroke(.quaternary) }
            HStack {
                Button("Zeitplan anlegen") {
                    do {
                        let data = Data(newJobJSON.utf8)
                        guard let params = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                            throw URLError(.cannotParseResponse)
                        }
                        Task { await controller.createSchedule(params: params) }
                    } catch { errorText = error.localizedDescription }
                }
                Spacer()
                if let errorText { Text(errorText).foregroundStyle(.red) }
            }
        }
        .padding()
        .task { await controller.loadSchedules() }
    }
}

private struct DeviceBackupPanel: View {
    let controller: DeviceController
    @State private var document: ExportDocument?
    @State private var isExporting = false
    @State private var exportError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ContentUnavailableView("Geräteexport",
                                   systemImage: "archivebox",
                                   description: Text("Exportiert Gerätekonfiguration und Statusdaten als JSON."))
            HStack {
                Button("Konfiguration exportieren") {
                    Task {
                        do {
                            document = ExportDocument(data: try await controller.saveBackup())
                            isExporting = true
                        } catch { exportError = error.localizedDescription }
                    }
                }
                Button("Gerätedaten als CSV exportieren") {
                    document = ExportDocument(data: controller.exportCSV())
                    isExporting = true
                }
            }
            Text("Der native JSON-Export ist ein Diagnoseexport. Das mehrteilige Backup- und Restore-Archiv der Vorlage wird noch nicht vollständig unterstützt.")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer()
        }
        .padding()
        .fileExporter(isPresented: $isExporting,
                      document: document,
                      contentType: .json,
                      defaultFilename: "\(controller.device.name)-shelly-export") { result in
            if case .failure(let error) = result { exportError = error.localizedDescription }
        }
        .alert("Export fehlgeschlagen", isPresented: Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )) {
            Button("OK") { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
    }
}

private struct RPCConsolePanel: View {
    let controller: DeviceController
    @State private var method = "Shelly.GetStatus"
    @State private var paramsText = "{}"
    @State private var response = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("RPC-Konsole").font(.headline)
            Text("Sendet den angegebenen Shelly-RPC-Aufruf. Schreibende Methoden ändern das Gerät unmittelbar.")
                .foregroundStyle(.secondary)
            HStack {
                TextField("Methode", text: $method)
                Button("Aufrufen") {
                    do {
                        let data = Data(paramsText.utf8)
                        let params = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
                        Task { response = await controller.invoke(method: method, params: params) }
                    } catch { response = error.localizedDescription }
                }
            }
            Text("Parameter (JSON)")
                .font(.subheadline).foregroundStyle(.secondary)
            TextEditor(text: $paramsText)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 90, maxHeight: 140)
                .overlay { RoundedRectangle(cornerRadius: 6).stroke(.quaternary) }
            Text("Antwort")
                .font(.subheadline).foregroundStyle(.secondary)
            TextEditor(text: $response)
                .font(.system(.body, design: .monospaced))
                .overlay { RoundedRectangle(cornerRadius: 6).stroke(.quaternary) }
                .disabled(true)
        }
        .padding()
    }
}

private struct JSONText: View {
    let value: String
    init(_ value: String) { self.value = value }
    var body: some View {
        Text(value)
            .font(.system(.caption, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private extension Dictionary where Key == String, Value == Any {
    var scriptID: Int { self["id"] as? Int ?? -1 }
    var stableJSONID: String {
        if let id = self["id"] { return String(describing: id) }
        return String(describing: self)
    }
}

#Preview {
    ContentView()
}
