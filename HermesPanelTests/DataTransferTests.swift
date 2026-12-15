import XCTest
@testable import HermesPanel

final class DataTransferTests: XCTestCase {
    func testBackupExportRemovesKeychainReferencesAndSecretValues() throws {
        var model = ModelEntry.seeded(provider: "test", model: "m1", displayName: "Model")
        model.keychainAccount = "secret-keychain-account"
        let state = PersistedState(conversations: [Conversation(title: "Keep this chat")],
                                   models: [model], serverURL: "https://example.com",
                                   selectedID: nil, appearance: nil, modelHealth: nil,
                                   defaultModelID: model.id, modelOrder: nil)
        let package = BackupPackage(activeServerID: "default", defaultServerID: "default",
                                    servers: [BackupServer(backend: Backend(id: "default", name: "Server", url: "https://example.com"), state: state)],
                                    preferences: [:])

        let data = try DataTransfer.encode(package, secrets: ["known-api-secret"])
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(text.contains("secret-keychain-account"))
        XCTAssertFalse(text.contains("known-api-secret"))
        XCTAssertTrue(text.contains("Keep this chat"))
        let normalized = text.replacingOccurrences(of: "\\/", with: "/")
        XCTAssertTrue(normalized.contains("https://example.com"))
    }

    func testImportRejectsCredentialBearingServerURL() throws {
        let package = BackupPackage(activeServerID: "default", defaultServerID: nil,
                                    servers: [BackupServer(backend: Backend(id: "default", name: "Server", url: "https://user:secret@example.com"), state: nil)],
                                    preferences: [:])
        XCTAssertThrowsError(try package.validate())
    }
}
