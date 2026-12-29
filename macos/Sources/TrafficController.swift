import AppKit
import Combine
import NetworkExtension
import SystemExtensions

/// Installation is separate from throttling. The user's limit lasts only
/// while this window owns a live, code-signed connection to our provider.
@MainActor
final class TrafficController: NSObject, ObservableObject, @preconcurrency OSSystemExtensionRequestDelegate {
    let service = TrafficService()
    @Published private(set) var busy = false
    @Published private(set) var ready = false
    @Published private(set) var active = false
    @Published private(set) var status = ""
    private var request: OSSystemExtensionRequest?
    private var channel: NSXPCConnection?
    private var target: NSRunningApplication?
    private var session = UUID()

    func activate() {
        guard service != nil, !busy, channel == nil else { return }
        busy = true
        status = String(localized: "Approve the network extension and filter in System Settings if asked.")
        let task = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: TrafficService.filterID, queue: .main)
        request = task
        task.delegate = self
        OSSystemExtensionManager.shared.submitRequest(task)
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        status = String(localized: "Approve the network extension and filter in System Settings if asked.")
    }

    func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        ext.bundleVersion.compare(existing.bundleVersion, options: .numeric) == .orderedAscending ? .cancel : .replace
    }

    func request(_ task: OSSystemExtensionRequest, didFailWithError error: Error) {
        guard task === request else { return }
        request = nil
        busy = false
        status = error.localizedDescription
    }

    func request(_ task: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        guard task === request else { return }
        request = nil
        busy = false
        if result == .completed { configure(true) }
        else { status = String(localized: "Restart your Mac to finish setting up the extension.") }
    }

    func updateState() {
        guard service != nil, !busy, channel == nil else { return }
        Task {
            let manager = NEFilterManager.shared()
            do {
                try await manager.loadFromPreferences()
                guard !busy, channel == nil else { return }
                ready = manager.isEnabled &&
                    manager.providerConfiguration?.filterDataProviderBundleIdentifier == TrafficService.filterID
            } catch {
                if !busy && channel == nil { ready = false }
            }
        }
    }

    func configure(_ enabled: Bool) {
        guard service != nil, !busy, channel == nil else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let manager = NEFilterManager.shared()
                try await manager.loadFromPreferences()
                if let current = manager.providerConfiguration?.filterDataProviderBundleIdentifier,
                   current != TrafficService.filterID {
                    throw QError("QUANT won’t change another filter.")
                }
                if enabled {
                    let config = NEFilterProviderConfiguration()
                    config.filterSockets = true
                    config.filterPackets = false
                    config.filterDataProviderBundleIdentifier = TrafficService.filterID
                    manager.providerConfiguration = config
                    manager.localizedDescription = "QUANT Download Limiter"
                }
                manager.isEnabled = enabled
                try await manager.saveToPreferences()
                try await manager.loadFromPreferences()
                ready = manager.isEnabled
                status = ready ? String(localized: "Filter enabled. Start a limit to apply it.") :
                                 String(localized: "Network filter disabled.")
            } catch {
                status = error.localizedDescription
            }
        }
    }

    func start(rate: Int, app: NSRunningApplication?) {
        guard let service, ready, !busy, channel == nil, TrafficBudget.rates.contains(rate) else { return }
        guard app?.isTerminated != true else { status = String(localized: "Choose an app that is running."); return }
        let id = UUID()
        let xpc = NSXPCConnection(machServiceName: service.name, options: .privileged)
        session = id
        target = app
        channel = xpc
        busy = true
        status = String(localized: "Connecting to the network filter…")
        xpc.setCodeSigningRequirement(service.requirement(for: TrafficService.filterID))
        xpc.remoteObjectInterface = NSXPCInterface(with: TrafficControl.self)
        let lost: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.lost(id) }
        }
        xpc.invalidationHandler = lost
        xpc.interruptionHandler = lost
        xpc.resume()
        guard let remote = xpc.remoteObjectProxyWithErrorHandler({ _ in lost() }) as? TrafficControl else {
            lost()
            return
        }
        remote.begin(bytesPerSecond: rate, process: app?.processIdentifier ?? 0) { [weak self] accepted in
            Task { @MainActor in
                guard let self, self.session == id else { return }
                guard accepted, self.target?.isTerminated != true else { self.lost(id); return }
                self.busy = false
                self.active = true
                self.status = String(localized: "Limit active for new connections. Restart existing transfers to include them.")
            }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, self.busy else { return }
            self.lost(id)
        }
    }

    private func lost(_ id: UUID) {
        guard session == id else { return }
        stop()
        status = String(localized: "No limit is active. Check the network filter in System Settings and try again.")
        updateState()
    }

    func stopIfTargetQuit(_ terminated: NSRunningApplication?) {
        guard let target else { return }
        if target.isTerminated || target == terminated { stop() }
    }

    func stop() {
        guard let channel else { return }
        session = UUID()
        self.channel = nil
        target = nil
        active = false
        busy = false
        status = String(localized: "Limit stopped.")
        // Invalidating the connection releases every paused flow, including
        // if QUANT quits before a reply could be delivered.
        channel.invalidate()
    }
}
