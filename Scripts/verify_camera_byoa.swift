import Foundation
import BOKKIBYOA

// In-memory SDK grant and execution lifecycle, with no account, network or capture.
private actor TestHub: CameraAgentTransport {
    let flow: AgentWorkflow
    let scope: AgentScope
    let session: UUID
    let grant: UUID
    var job: AgentStatus?
    var loseReceipt = false
    let suite: String
    let account: UUID
    private struct Saved: Decodable, Sendable {
        let proposal: AgentProposal
        let result: UUID
    }

    init(suite: String, account: UUID, execute: Bool = true) async throws {
        self.suite = suite
        self.account = account
        let owner = UUID()
        scope = AgentScope(owner: owner, product: UUID(), room: UUID(), agent: UUID())
        flow = AgentWorkflow(owner: owner)
        grant = try await flow.issue(by: owner, scope: scope,
            permissions: execute ? [.preview, .execute, .result] : [.preview, .result],
            tools: ["cam.grid_thirds"], exchangeBy: Date().addingTimeInterval(30), expires: Date().addingTimeInterval(90))
        session = try await flow.exchange(grant, scope: scope)
    }

    func publish(_ offers: [AgentProposal]) async throws {
        guard let offer = offers.first else { return }
        job = try await flow.submit(offer, session: session, scope: scope)
    }
    func inbox() async throws -> [AgentStatus] {
        guard let job else { return [] }
        return [try await flow.status(job.proposal.command, session: session, scope: scope)]
    }
    func claim(_ job: AgentStatus, approved: AgentProposal) async throws -> AgentStatus {
        guard approved == job.proposal else { throw AgentFailure.forbidden }
        let running = try await flow.update(approved, session: session, scope: scope, action: .approve(scope.owner))
        try await requireIncomplete(approved)
        _ = try await flow.applyOnce(approved, session: session, scope: scope) { $0.command }
        return running
    }
    func requireIncomplete(_ proposal: AgentProposal) async throws {
        do {
            _ = try await flow.update(proposal, session: session, scope: scope, action: .complete(UUID()))
            fatalError("Completed without a saved receipt")
        } catch AgentFailure.conflict {}
    }
    func simulateLoss() { loseReceipt = true }
    func revoke() async throws { try await flow.revoke(grant, by: scope.owner) }
    func report(_ job: AgentStatus, _ update: BYOAHub.Update) async throws -> AgentStatus {
        let action: AgentWorkflow.Update
        switch update {
        case .previewReady: action = .previewReady
        case .reject: action = .reject(scope.owner)
        case .cancel: action = .cancel(scope.owner)
        case .complete(let result):
            let data = UserDefaults(suiteName: suite)?.data(forKey: "camera.agent.grid." + account.uuidString)
            let saved = try data.map { try JSONDecoder().decode(Saved.self, from: $0) }
            try await flow.confirmSaved(job.proposal, receipt: result, session: session, scope: scope) {
                saved?.proposal == $0 ? saved?.result : nil
            }
            if loseReceipt { loseReceipt = false; throw URLError(.networkConnectionLost) }
            action = .complete(result)
        default: action = .fail
        }
        return try await flow.update(job.proposal, session: session, scope: scope, action: action)
    }
}

@main struct VerifyCameraAgent {
    @MainActor static func main() async throws {
        let now = Date()
        for bad in ["", "12345", "1234567", "12345a", "１２３４５６"] {
            precondition(!CameraAgentPIN.valid(bad))
        }
        do {
            _ = try CameraAgentPIN(pin: "012345", confirmation: "543210", faceDomain: nil)
            fatalError("Accepted mismatched confirmation")
        } catch CameraAgentPIN.Failure.invalid {}
        var pin = try CameraAgentPIN(pin: "012345", confirmation: "012345", faceDomain: nil)
        for _ in 1...5 {
            do { try pin.check("123456", now: now); fatalError("Accepted incorrect PIN") }
            catch CameraAgentPIN.Failure.wrong {}
        }
        pin = try JSONDecoder().decode(CameraAgentPIN.self, from: JSONEncoder().encode(pin))
        do { try pin.check("012345", now: now); fatalError("Ignored lockout") }
        catch CameraAgentPIN.Failure.locked {}
        try pin.check("012345", now: now.addingTimeInterval(31))
        precondition(pin.failures == 0)
        print("PASS PIN format, confirmation, retry delay, recovery")
        let suite = "BYOATest." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for scenario in ["approve", "decline", "changed", "noPermission", "revoke", "staleAfterClaim", "delivery", "saveFailed"] {
            let account = UUID()
            let hub = try await TestHub(suite: suite, account: account, execute: scenario != "noPermission")
            let agent = CameraGridAgent(service: hub, account: account, defaults: defaults)
            var count = 0
            try await agent.refresh(selection: "photo/off")
            let offer = agent.pending!.proposal
            precondition(count == 0 && agent.pending?.phase == .pending)
            if scenario == "revoke" { try await hub.revoke() }
            if scenario == "delivery" { await hub.simulateLoss() }
            var checks = 0
            do {
                try await agent.respond(to: offer, approve: scenario != "decline", current: {
                    checks += 1
                    if scenario == "changed" || (checks > 1 && scenario == "staleAfterClaim") { return nil }
                    return "photo/off"
                }, apply: { count += 1; return scenario != "saveFailed" })
                precondition(["approve", "decline"].contains(scenario))
            } catch {
                precondition(!["approve", "decline"].contains(scenario))
            }
            if scenario == "delivery" {
                let restart = CameraGridAgent(service: hub, account: account, defaults: defaults)
                try await restart.refresh(selection: "photo/thirds")
            }
            if scenario == "approve" || scenario == "delivery" {
                let status = try await hub.flow.status(offer.command, session: hub.session, scope: hub.scope)
                precondition(status.phase == .completed && status.result != nil)
                do {
                    try await agent.respond(to: offer, approve: true, current: { "photo/off" },
                                            apply: { count += 1; return true })
                    fatalError("Duplicate command accepted")
                } catch AgentFailure.conflict {}
                precondition(count == 1)
            } else if scenario == "saveFailed" {
                let status = try await hub.flow.status(offer.command, session: hub.session, scope: hub.scope)
                precondition(count == 1 && status.phase == .failed && status.result == nil)
                try await hub.requireIncomplete(offer)
                precondition(defaults.data(forKey: "camera.agent.grid." + account.uuidString) == nil)
            } else { precondition(count == 0) }
            print("PASS", scenario, "executions", count)
        }
    }
}
