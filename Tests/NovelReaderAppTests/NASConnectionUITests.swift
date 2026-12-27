import Foundation
import XCTest
@testable import NovelReaderApp

final class NASConnectionUITests: XCTestCase {
    func testAddressPreservesProtocolsAndPaths() {
        for kind: NASKind in [.readerServer, .webDAV, .goNovel] {
            XCTAssertEqual(NASAddress.resolve(kind: kind, host: "nas.local", port: "8443", path: "books/", secure: true)?.absoluteString, "https://nas.local:8443/books/")
            XCTAssertEqual(NASAddress.resolve(kind: kind, full: "http://localhost:4396/?view=1")?.query, "view=1")
        }
        XCTAssertEqual(NASAddress.resolve(kind: .smb, host: "nas", path: "books")?.absoluteString, "smb://nas/books")
        XCTAssertEqual(NASAddress.resolve(kind: .sftp, full: "sftp://nas:22/")?.port, 22)
        XCTAssertNotNil(NASAddress.resolve(kind: .webDAV, host: "::1", port: "65535"))
    }

    func testAddressRejectsInvalidHostProtocolPortAndEmbeddedPasswords() {
        for address in ["books", "https://", "http://nas:65536", "https://nas:0", "file:///books", "https://name:pass@host/"] {
            XCTAssertNil(NASAddress.resolve(kind: .webDAV, full: address), address)
        }
        for port in ["-3", "0", "65536", "abc", "+22"] {
            XCTAssertNil(NASAddress.resolve(kind: .webDAV, host: "nas", port: port), port)
        }
        for host in ["", "nas/dir", "https://nas", "nas:80", "two words"] {
            XCTAssertNil(NASAddress.resolve(kind: .webDAV, host: host), host)
        }
        XCTAssertNil(NASAddress.resolve(kind: .smb, full: "http://nas"))
    }

    @MainActor
    func testFailureClearsOldFilesAndRetryCanLoadEmptyDirectory() async throws {
        let store = AppStore(loadOnLaunch: false, storageURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let url = try XCTUnwrap(URL(string: "https://fixture.invalid/books/"))
        let connection = NASConnection(name: "示例", kind: .webDAV, baseURL: url, username: "", password: "", isEnabled: true)
        await store.browseNAS(connection) {
            [NASItem(name: "书.txt", url: url.appendingPathComponent("书.txt"), isDirectory: false)]
        }
        XCTAssertEqual(store.nasItems.count, 1)
        await store.browseNAS(connection) {
            guard case .loading = store.nasBrowseState else { XCTFail("Expected loading"); return [] }
            throw URLError(.notConnectedToInternet)
        }
        XCTAssertTrue(store.nasItems.isEmpty)
        guard case .failed = store.nasBrowseState else { return XCTFail("Expected an error") }
        await store.browseNAS(connection) { [] }
        XCTAssertTrue(store.nasItems.isEmpty)
        XCTAssertEqual(store.nasBrowseState, .loaded)
        await store.browseNAS(connection) { throw AppServiceError.unauthorized }
        guard case .failed(let message) = store.nasBrowseState else { return XCTFail("Expected failed login") }
        XCTAssertTrue(message.contains("密码"))
    }
}
