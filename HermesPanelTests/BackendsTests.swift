import XCTest
@testable import HermesPanel

/// 多服务器（machines）：列表模型、钥匙串账号与按服务器隔离的存档路径。
final class BackendsTests: XCTestCase {
    func testLegacyKeychainAccountIsKept() {
        // Builds before multi-server support stored the key here; an upgrade must keep it.
        XCTAssertEqual(BackendStore.tokenAccount(for: BackendStore.legacyID), "hermes.server.token")
        let a = BackendStore.tokenAccount(for: "A1")
        let b = BackendStore.tokenAccount(for: "B2")
        XCTAssertNotEqual(a, b)
        XCTAssertNotEqual(a, "hermes.server.token")
        XCTAssertTrue(a.hasPrefix("hermes.server.token."))
    }

    func testDefaultNameUsesHost() {
        XCTAssertEqual(BackendStore.defaultName(for: "https://api.example.com:8443"), "api.example.com")
        XCTAssertEqual(BackendStore.defaultName(for: "http://203.0.113.9:8080/v1"), "203.0.113.9")
        XCTAssertEqual(BackendStore.defaultName(for: ""), "Hermes")
    }

    func testIndexRoundTrips() throws {
        let index = BackendStore.Index(
            backends: [
                Backend(id: "default", name: "家里的 VPS", url: "https://a.example.com"),
                Backend(id: "b2", name: "公司", url: "https://b.example.com:8443")
            ],
            activeID: "b2",
            defaultID: "default"
        )
        let data = try JSONEncoder().encode(index)
        let decoded = try JSONDecoder().decode(BackendStore.Index.self, from: data)
        XCTAssertEqual(decoded.backends, index.backends)
        XCTAssertEqual(decoded.activeID, "b2")
        XCTAssertEqual(decoded.defaultID, "default")
        XCTAssertEqual(decoded.backends[0].id, "default")
        XCTAssertEqual(decoded.backends[1].id, "b2")
    }

    func testLegacyIndexWithoutDefaultStillDecodes() throws {
        let json = """
        {"backends":[{"id":"default","name":"VPS","url":"https://a.example.com"}],"activeID":"default"}
        """
        let decoded = try JSONDecoder().decode(BackendStore.Index.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.activeID, "default")
        XCTAssertNil(decoded.defaultID)
    }

    func testStateFilesAreSeparatePerBackend() {
        let legacy = Persistence.file(for: BackendStore.legacyID)
        let other = Persistence.file(for: "b2")
        XCTAssertEqual(legacy.lastPathComponent, "state.json")
        XCTAssertEqual(other.lastPathComponent, "state-b2.json")
        XCTAssertNotEqual(legacy, other)
    }

    func testRemoveIgnoresLegacyAndMissingFile() {
        // Removing a backend that never wrote a file must not throw or touch the legacy one.
        Persistence.remove(backendID: "missing-backend-id")
        Persistence.remove(backendID: BackendStore.legacyID)
        XCTAssertEqual(Persistence.file(for: BackendStore.legacyID).lastPathComponent, "state.json")
    }
}
