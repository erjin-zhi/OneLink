import Foundation
import Network
import LinkCore
import SystemConfiguration

struct NearbyMac {
    let id: UUID
    let name: String
    let endpoint: NWEndpoint
}

/// Both Macs publish and browse. A discovery record never confers trust.
@MainActor
final class Discovery {
    static let service = "_onelink._tcp"
    // Wire protocol, independent of the app build number and of stored identities.
    private static let version = "4"
    let identity: LinkIdentity
    let name: String
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var browsing = false
    private var listening = false
    private var retry: Timer?
    private var stopped = false

    var onChange: ([NearbyMac]) -> Void = { _ in }
    var onAccept: (NWConnection) -> Void = { $0.cancel() }
    var onIssue: (String?) -> Void = { _ in }

    init(identity: LinkIdentity) {
        self.identity = identity
        name = Neighbor.displayName(SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Mac")
    }

    func start() {
        guard !stopped else { return }
        if listener == nil {
            do {
                let server = try NWListener(using: identity.parameters())
                listener = server
                let record = NWTXTRecord(["name": name, "v": Self.version])
                server.service = NWListener.Service(name: identity.id.uuidString, type: Self.service,
                                                    domain: "local.", txtRecord: record)
                server.newConnectionHandler = { [weak self, weak server] connection in
                    MainActor.assumeIsolated {
                        guard let self, self.listener === server else { connection.cancel(); return }
                        self.onAccept(connection)
                    }
                }
                server.stateUpdateHandler = { [weak self, weak server] state in
                    MainActor.assumeIsolated {
                        guard let self, let server, self.listener === server else { return }
                        switch state {
                        case .ready: self.listening = true; self.clearIssue()
                        case .waiting(let error): self.listening = false; self.report(error)
                        case .failed(let error):
                            server.cancel(); self.listener = nil; self.listening = false
                            self.report(error); self.scheduleRetry()
                        default: break
                        }
                    }
                }
                server.start(queue: .main)
            } catch { report(error); scheduleRetry() }
        }
        guard browser == nil else { return }
        let scan = NWBrowser(for: .bonjourWithTXTRecord(type: Self.service, domain: "local."), using: .tcp)
        browser = scan
        scan.stateUpdateHandler = { [weak self, weak scan] state in
            MainActor.assumeIsolated {
                guard let self, let scan, self.browser === scan else { return }
                switch state {
                case .ready: self.browsing = true; self.clearIssue()
                case .waiting(let error): self.browsing = false; self.report(error)
                case .failed(let error):
                    scan.cancel(); self.browser = nil; self.browsing = false
                    self.onChange([]); self.report(error); self.scheduleRetry()
                default: break
                }
            }
        }
        scan.browseResultsChangedHandler = { [weak self, weak scan] results, _ in
            MainActor.assumeIsolated {
                guard let self, self.browser === scan else { return }
                var peers = [UUID: NearbyMac]()
                for item in results {
                    guard case let .service(serviceName, _, _, _) = item.endpoint,
                          let id = UUID(uuidString: serviceName), id != self.identity.id,
                          case let .bonjour(txt) = item.metadata, txt["v"] == Self.version,
                          let name = txt["name"] else { continue }
                    peers[id] = NearbyMac(id: id, name: Neighbor.displayName(name), endpoint: item.endpoint)
                }
                self.onChange(peers.values.sorted { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) })
            }
        }
        scan.start(queue: .main)
    }

    private func clearIssue() { if browsing && listening { onIssue(nil) } }
    private func report(_ error: Error) {
        events.error("Local network unavailable: \(String(describing: error), privacy: .public)")
        onIssue("请检查网络，并在系统设置的“本地网络”中允许唤邻。")
    }

    private func scheduleRetry() {
        guard retry == nil, !stopped else { return }
        retry = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.retry = nil; self?.start() }
        }
    }

    func stop() {
        stopped = true
        retry?.invalidate()
        listener?.cancel()
        browser?.cancel()
        listener = nil
        browser = nil
    }
}
