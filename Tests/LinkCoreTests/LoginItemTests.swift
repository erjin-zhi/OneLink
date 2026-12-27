import XCTest
import CoreServices
import ServiceManagement
@testable import LinkCore

final class LoginItemTests: XCTestCase {
    private final class Service: LoginService {
        var status: SMAppService.Status = .notRegistered
        var registerCount = 0
        var unregisterCount = 0
        var fail = false
        func register() throws {
            registerCount += 1
            if fail { throw CocoaError(.fileWriteNoPermission) }
            status = .enabled
        }
        func unregister() throws {
            unregisterCount += 1
            if fail { throw CocoaError(.fileWriteNoPermission) }
            status = .notRegistered
        }
    }

    func testReadingStatusNeverEnablesLoginAndChangesAreIdempotent() throws {
        let service = Service()
        let item = LoginItem(service: service)
        XCTAssertEqual(item.status, .notRegistered)
        XCTAssertEqual(service.registerCount, 0)
        try item.setEnabled(true)
        try item.setEnabled(true)
        XCTAssertEqual(item.status, .enabled)
        XCTAssertEqual(service.registerCount, 1)
        try item.setEnabled(false)
        try item.setEnabled(false)
        XCTAssertEqual(item.status, .notRegistered)
        XCTAssertEqual(service.unregisterCount, 1)
    }

    func testFirstRegistrationWhenSystemHasNoRecord() throws {
        let service = Service()
        service.status = .notFound
        let item = LoginItem(service: service)
        try item.setEnabled(false)
        XCTAssertEqual(service.unregisterCount, 0)
        try item.setEnabled(true)
        XCTAssertEqual(service.registerCount, 1)
        XCTAssertEqual(item.status, .enabled)
    }

    func testExternalRevocationAndApprovalAreSeenWithoutReRegistering() throws {
        let service = Service()
        let item = LoginItem(service: service)
        service.status = .requiresApproval
        try item.setEnabled(true)
        XCTAssertEqual(service.registerCount, 0)
        XCTAssertEqual(item.status, .requiresApproval)
        service.status = .enabled
        XCTAssertEqual(item.status, .enabled)
        service.status = .requiresApproval
        try item.setEnabled(false)
        XCTAssertEqual(item.status, .notRegistered)
    }

    func testFailedChangesDoNotLeaveStaleSwitchValues() {
        let service = Service()
        let item = LoginItem(service: service)
        service.fail = true
        XCTAssertThrowsError(try item.setEnabled(true))
        XCTAssertEqual(item.status, .notRegistered)
        service.status = .enabled
        XCTAssertThrowsError(try item.setEnabled(false))
        XCTAssertEqual(item.status, .enabled)
    }

    func testManualLaunchAndBackgroundFlag() {
        XCTAssertFalse(LoginItem.launchesInBackground(arguments: [], event: nil))
        XCTAssertFalse(LoginItem.launchesInBackground(arguments: [], event: openEvent()))
        XCTAssertTrue(LoginItem.launchesInBackground(arguments: ["--background"], event: nil))
    }

    func testOpenApplicationEventLoginMarkers() {
        let direct = openEvent()
        direct.setParam(NSAppleEventDescriptor(boolean: true), forKeyword: keyAELaunchedAsLogInItem)
        XCTAssertTrue(LoginItem.launchesInBackground(arguments: [], event: direct))
        direct.setParam(NSAppleEventDescriptor(boolean: false), forKeyword: keyAELaunchedAsLogInItem)
        XCTAssertFalse(LoginItem.launchesInBackground(arguments: [], event: direct))
        let property = openEvent()
        property.setParam(NSAppleEventDescriptor(enumCode: keyAELaunchedAsLogInItem), forKeyword: keyAEPropData)
        XCTAssertTrue(LoginItem.launchesInBackground(arguments: [], event: property))
    }

    private func openEvent() -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication),
                               targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                               transactionID: AETransactionID(kAnyTransactionID))
    }
}
