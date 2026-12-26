import BOKKIBYOA
import Combine
import Foundation

@MainActor
enum CameraBYOANavigation {
    static let notification = Notification.Name("CameraBYOANavigation.connect")
    static var pending = false

    static func accept(_ url: URL) -> Bool {
        guard url.absoluteString == "bokki-byoa-cam://connect" else { return false }
        pending = true
        NotificationCenter.default.post(name: notification, object: nil)
        return true
    }
}

// The app supplies a device-scoped Keychain namespace and a pinned hub. Never take a host,
// account or ticket from a deep link, an agent request or a user preference.
struct CameraAgentAccount: Sendable {
    let id: UUID
    let host: AgentConnection
    let issueTicket: @Sendable () async throws -> String

    func connect() async throws -> BYOAHub {
        if let saved = try await HubKeychain.loadValidated(host, account: id),
           saved.session.expires > Int(Date().timeIntervalSince1970) {
            do { _ = try await saved.discovery(); return saved }
            catch BYOAHub.Failure.server(401) { try HubKeychain.forget(host, account: id) }
            catch BYOAHub.Failure.expired { try HubKeychain.forget(host, account: id) }
        }
        try Task.checkCancellation()
        let hub = try await BYOAHub.connect(to: host, ticket: issueTicket())
        do {
            try Task.checkCancellation()
            _ = try await hub.discovery()
            try Task.checkCancellation()
            try HubKeychain.save(hub, account: id)
        } catch {
            try? await hub.revoke()
            throw error
        }
        return hub
    }

    func disconnect(_ hub: BYOAHub) async throws {
        try await hub.revoke()
        try HubKeychain.forget(host, account: id)
    }
}

protocol CameraAgentTransport: Sendable {
    func publish(_ offers: [AgentProposal]) async throws
    func inbox() async throws -> [AgentStatus]
    func report(_ job: AgentStatus, _ update: BYOAHub.Update) async throws -> AgentStatus
    func claim(_ job: AgentStatus, approved: AgentProposal) async throws -> AgentStatus
}

extension BYOAHub: CameraAgentTransport {
    func claim(_ job: AgentStatus, approved: AgentProposal) async throws -> AgentStatus {
        try await begin(job) { $0 == approved }
    }
}

@MainActor
final class CameraGridAgent: ObservableObject {
    static let tool = "cam.grid_thirds"
    static let preview = "Show the rule of thirds grid in the viewfinder. Photos and videos stay unchanged."
    @Published private(set) var pending: AgentStatus?
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    private var offer: AgentProposal?
    private var selection: String?
    private var deadline = Date.distantPast
    private let defaults: UserDefaults
    private let key: String
    private let service: any CameraAgentTransport
    private struct Receipt: Codable {
        let proposal: AgentProposal
        let result: UUID
    }

    init(service: any CameraAgentTransport, account: UUID, defaults: UserDefaults = .standard) {
        self.service = service
        self.defaults = defaults
        key = "camera.agent.grid." + account.uuidString
    }

    private var receipt: Receipt? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Receipt.self, from: data)
    }

    func invalidate() {
        selection = nil
        pending = nil
        offer = nil
        deadline = .distantPast
    }

    func refresh(selection current: String) async throws {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        // Retry a lost completion acknowledgment without executing a second time.
        if let saved = receipt, let job = try await service.inbox().first(where: {
            $0.proposal == saved.proposal && $0.phase == .running
        }) {
            _ = try await service.report(job, .complete(saved.result))
        }
        try Task.checkCancellation()
        if selection != current || Date() >= deadline {
            invalidate()
            selection = current
            offer = AgentProposal(conversation: UUID(), command: UUID(), target: UUID(),
                                  options: UUID(), revision: 1, tool: Self.tool)
            deadline = Date().addingTimeInterval(295)
        }
        guard let proposal = offer else { return }
        try await service.publish([proposal])
        let jobs = try await service.inbox()
        guard offer == proposal, Date() < deadline else { return }
        message = "Waiting for a grid request."
        pending = nil
        guard var job = jobs.first(where: { $0.proposal == proposal }),
              receipt?.proposal.command != proposal.command else { return }
        if job.phase == .accepted {
            job = try await service.report(job, .previewReady)
        }
        guard job.phase == .pending, job.proposal == offer else { return }
        pending = job
        message = "Review the grid request."
    }

    func respond(to proposal: AgentProposal, approve: Bool,
                 current: () -> String?, apply: () -> Bool) async throws {
        guard !busy, let job = pending, job.proposal == proposal, proposal == offer,
              job.phase == .pending, receipt?.proposal.command != proposal.command
        else { throw AgentFailure.conflict }
        busy = true
        defer { busy = false }
        guard approve else {
            _ = try await service.report(job, .reject)
            invalidate()
            message = "Request declined."
            return
        }
        guard selection != nil, current() == selection, Date() < deadline else { throw AgentFailure.conflict }
        let running = try await service.claim(job, approved: proposal)
        guard running.phase == .running, running.proposal == proposal else { throw AgentFailure.conflict }
        guard !Task.isCancelled, offer == proposal, selection != nil, current() == selection,
              Date() < deadline, receipt?.proposal.command != proposal.command else {
            _ = try await service.report(running, .cancel)
            throw AgentFailure.conflict
        }
        invalidate()
        guard apply() else {
            _ = try await service.report(running, .fail)
            throw AgentFailure.conflict
        }
        let result = Receipt(proposal: proposal, result: UUID())
        defaults.set(try JSONEncoder().encode(result), forKey: key)
        message = "Grid applied. Confirming delivery…"
        _ = try await service.report(running, .complete(result.result))
        message = "Rule of thirds grid applied."
    }
}

import CommonCrypto
import CryptoKit
import Security

struct CameraAgentPIN: Codable {
    enum Failure: Error { case storage, invalid, locked, wrong }
    var localID = UUID()
    var deviceKey: String?
    let salt: Data
    let verifier: Data
    var failures = 0
    var retryAfter = Date.distantPast
    var faceDomain: Data?

    static func valid(_ pin: String) -> Bool {
        pin.utf8.count == 6 && pin.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func derive(_ pin: String, salt: Data) throws -> Data {
        guard valid(pin), salt.count == 16 else { throw Failure.invalid }
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { raw in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pin, 6,
                raw.bindMemory(to: UInt8.self).baseAddress, salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &bytes, 32)
        }
        guard status == kCCSuccess else { throw Failure.storage }
        return Data(bytes)
    }

    init(pin: String, confirmation: String, faceDomain: Data?) throws {
        guard pin == confirmation, Self.valid(pin) else { throw Failure.invalid }
        var bytes = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, 16, &bytes) == errSecSuccess else { throw Failure.storage }
        salt = Data(bytes)
        verifier = try Self.derive(pin, salt: salt)
        self.faceDomain = faceDomain
    }

    mutating func check(_ pin: String, now: Date) throws {
        guard now >= retryAfter else { throw Failure.locked }
        let candidate = try Self.derive(pin, salt: salt)
        guard SHA256.hash(data: candidate) == SHA256.hash(data: verifier) else {
            failures += 1
            if failures >= 5 {
                retryAfter = now.addingTimeInterval(min(3600, 30 * pow(2, Double(min(7, failures - 5)))))
            }
            throw Failure.wrong
        }
        failures = 0
        retryAfter = .distantPast
    }
}

#if os(iOS)
import SwiftUI
private actor CameraAgentVault {
    static let shared = CameraAgentVault()
    private struct DeviceIdentity: Codable { let id: UUID; let keyID: String }
    private var deviceQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.taption.shotguide.byoa.device.v1",
         kSecAttrAccount as String: "local"]
    }

    // Preserve the legacy PIN entry. Existing device registrations keep their identity,
    // while new registrations use a separate device-only Keychain entry.
    func identity() async throws -> UUID {
        if let legacy = try load() { return legacy.localID }
        var query = deviceQuery
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecSuccess, let data = value as? Data {
            return try JSONDecoder().decode(DeviceIdentity.self, from: data).id
        }
        guard status == errSecItemNotFound else { throw CameraAgentPIN.Failure.storage }
        let item = DeviceIdentity(id: UUID(), keyID: try await BYOAHub.makeDeviceKey())
        let fields = deviceQuery.merging([
            kSecValueData as String: try JSONEncoder().encode(item),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        ]) { _, new in new }
        guard SecItemAdd(fields as CFDictionary, nil) == errSecSuccess else {
            throw CameraAgentPIN.Failure.storage
        }
        return item.id
    }
    private var key: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.taption.shotguide.byoa.pin.v1",
         kSecAttrAccount as String: "local"]
    }

    func load() throws -> CameraAgentPIN? {
        var query = key
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &value)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = value as? Data else { throw CameraAgentPIN.Failure.storage }
        return try JSONDecoder().decode(CameraAgentPIN.self, from: data)
    }

    private func save(_ value: CameraAgentPIN, create: Bool) throws {
        var fields: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(value)]
        let status: OSStatus
        if create {
            fields[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
            status = SecItemAdd(key.merging(fields) { _, new in new } as CFDictionary, nil)
        } else {
            status = SecItemUpdate(key as CFDictionary, fields as CFDictionary)
        }
        guard status == errSecSuccess else { throw CameraAgentPIN.Failure.storage }
    }

    func create(_ pin: String, confirmation: String, domain: Data?) throws {
        try save(CameraAgentPIN(pin: pin, confirmation: confirmation, faceDomain: domain), create: true)
    }

    func unlock(_ pin: String) throws {
        guard var item = try load() else { throw CameraAgentPIN.Failure.storage }
        do { try item.check(pin, now: Date()) }
        catch CameraAgentPIN.Failure.wrong {
            try save(item, create: false)
            throw item.failures >= 5 ? CameraAgentPIN.Failure.locked : CameraAgentPIN.Failure.wrong
        }
        try save(item, create: false)
    }

    func key(for id: UUID) async throws -> String {
        if try load() == nil {
            var query = deviceQuery
            query[kSecReturnData as String] = true
            var value: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess,
                  let data = value as? Data,
                  let item = try? JSONDecoder().decode(DeviceIdentity.self, from: data),
                  item.id == id else { throw CameraAgentPIN.Failure.storage }
            return item.keyID
        }
        guard let saved = try load(), saved.localID == id else { throw CameraAgentPIN.Failure.storage }
        if let key = saved.deviceKey { return key }
        let newKey = try await BYOAHub.makeDeviceKey()
        try Task.checkCancellation()
        guard var latest = try load(), latest.localID == id else { throw CameraAgentPIN.Failure.storage }
        if let key = latest.deviceKey { return key }
        latest.deviceKey = newKey
        try save(latest, create: false)
        return newKey
    }

}

@MainActor
struct CameraAgentRow: View {
    let selection: () -> String?
    let apply: () -> Bool
    @Environment(\.scenePhase) private var phase
    @State private var open = false
    @State private var unlocked: UUID?
    @State private var account: CameraAgentAccount?
    @State private var hub: BYOAHub?
    @State private var working = false
    @State private var error = false
    @State private var grant = UUID()
    @State private var work: Task<Void, Never>?

    private var host: AgentConnection? {
        guard let name = Bundle.main.object(forInfoDictionaryKey: "CameraBYOAHost") as? String,
              !name.isEmpty, !name.contains("$(") else { return nil }
        return AgentConnection(host: name)
    }

    private func lock() {
        work?.cancel()
        grant = UUID()
        unlocked = nil
        account = nil
        hub = nil
        working = false
        error = false
    }

    private func connect(_ host: AgentConnection) {
        guard phase == .active, !working, open else { return }
        let request = grant
        working = true
        error = false
        work = Task {
            defer { if request == grant { working = false } }
            do {
                let id = try await CameraAgentVault.shared.identity()
                guard !Task.isCancelled, request == grant, phase == .active else { return }
                unlocked = id
                let user = CameraAgentAccount(id: id, host: host) {
                    let key = try await CameraAgentVault.shared.key(for: id)
                    return try await BYOAHub.deviceTicket(to: host, product: "cam", keyID: key) {
                        await MainActor.run {
                            open && phase == .active && grant == request && unlocked == id
                        }
                    }
                }
                let connected = try await user.connect()
                guard !Task.isCancelled, open, request == grant, phase == .active else { return }
                account = user
                hub = connected
            } catch { if request == grant { self.error = true } }
        }
    }

    var body: some View {
        Button { lock(); open = true } label: {
            Label("AI Agents", systemImage: "link")
                .font(CameraSettingsUIStyle.rowFont)
                .frame(maxWidth: .infinity, minHeight: CameraSettingsUIStyle.rowMinimumHeight)
                .cameraSettingsRowSurface()
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $open, onDismiss: lock) {
            NavigationStack {
                Group {
                    if let account, let hub {
                        CameraAgentSession(hub: hub, account: account, selection: {
                            guard unlocked == account.id, open else { return nil }
                            return selection()
                        }, apply: apply, disconnected: lock)
                    } else {
                        Form {
                            BYOAAppSettings(product: "cam", hub: nil) {
                                LabeledContent("Feature", value: "Rule of thirds grid")
                                LabeledContent("Apply", value: "After your review")
                                Text("Photos and videos stay on this device.")
                            }
                            if let host {
                                Button("Connect this app") { connect(host) }.disabled(working)
                                if working { ProgressView("Connecting…") }
                                if error { Text("Connection failed. Check your network and try again.") }
                            } else {
                                Text("Server connection is not enabled yet. No agent is connected.")
                            }
                        }
                    }
                }
                .navigationTitle("AI Agents")
                .toolbar { Button("Done") { lock(); open = false } }
            }
        }
        .onAppear {
            if CameraBYOANavigation.pending {
                CameraBYOANavigation.pending = false
                lock()
                open = true
            }
        }
        .onChange(of: phase) { _, value in
            if value == .background { lock(); open = false }
        }
    }
}

private struct CameraAgentSession: View {
    let hub: BYOAHub
    let account: CameraAgentAccount
    let selection: () -> String?
    let apply: () -> Bool
    let disconnected: () -> Void
    @StateObject private var agent: CameraGridAgent
    @Environment(\.scenePhase) private var phase
    @State private var visible = false
    @State private var failed = false
    @State private var revoking = false

    init(hub: BYOAHub, account: CameraAgentAccount, selection: @escaping () -> String?,
         apply: @escaping () -> Bool, disconnected: @escaping () -> Void) {
        self.hub = hub
        self.account = account
        self.selection = selection
        self.apply = apply
        self.disconnected = disconnected
        _agent = StateObject(wrappedValue: CameraGridAgent(service: hub, account: account.id))
    }

    private func current() -> String? {
        guard visible, phase == .active else { return nil }
        return selection()
    }

    private func refresh() async {
        guard let state = current(), !revoking else { return }
        do { try await agent.refresh(selection: state); failed = false }
        catch { failed = true }
    }

    var body: some View {
        List {
            BYOAAppSettings(product: "cam", hub: hub) {
                LabeledContent("Feature", value: "Rule of thirds grid")
                LabeledContent("Apply", value: "After your review")
                Text("Photos and videos stay on this device.")
            }
            Section("Viewfinder") {
                Text(CameraGridAgent.preview)
                Text(agent.message)
                if let job = agent.pending {
                    ForEach([true, false], id: \.self) { approve in
                        Button(approve ? "Apply Grid" : "Decline") {
                            Task {
                                do {
                                    try await agent.respond(to: job.proposal, approve: approve, current: current, apply: apply)
                                    failed = false
                                } catch { failed = true }
                            }
                        }
                    }
                }
                Button("Refresh Requests") { Task { await refresh() } }
                if failed { Text("Request not confirmed. Refresh to check its status.") }
            }
            Button("Disconnect", role: .destructive) {
                revoking = true
                agent.invalidate()
                Task {
                    defer { revoking = false }
                    do { try await account.disconnect(hub); disconnected() }
                    catch { failed = true }
                }
            }
        }
        .disabled(agent.busy || revoking)
        .task { visible = true; await refresh() }
        .onChange(of: phase) { _, new in
            if new == .active { Task { await refresh() } }
            else { agent.invalidate() }
        }
        .onDisappear { visible = false; agent.invalidate() }
    }
}
#endif
