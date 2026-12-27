import Foundation
import CoreServices
import ServiceManagement

protocol LoginService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginService {}

/// macOS owns this setting. A denied login item is still registered, but
/// re-registering it cannot grant the user's approval.
public struct LoginItem {
    private let service: LoginService
    public init() { service = SMAppService.mainApp }
    init(service: LoginService) { self.service = service }

    public var status: SMAppService.Status { service.status }

    public func setEnabled(_ enabled: Bool) throws {
        switch (enabled, status) {
        // On a new install macOS can return .notFound until the main app
        // has a record. It must still be possible to register it the first time.
        case (true, .notRegistered), (true, .notFound): try service.register()
        case (false, .enabled), (false, .requiresApproval): try service.unregister()
        default: break
        }
    }

    public static func launchesInBackground(arguments: [String], event: NSAppleEventDescriptor?) -> Bool {
        if arguments.contains("--background") { return true }
        guard let event, event.eventID == kAEOpenApplication else { return false }
        if let marker = event.paramDescriptor(forKeyword: keyAELaunchedAsLogInItem) {
            return marker.descriptorType == typeNull || marker.booleanValue
        }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}
