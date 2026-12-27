import Foundation
import XCTest
@testable import NovelReaderApp

final class CatalogSearchStateTests: XCTestCase {
    @MainActor
    func testCatalogStatesDistinguishFailureCancellationAndEmptySearch() throws {
        let store = AppStore(loadOnLaunch: false, storageURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        func state(refreshing: Bool = false, stopped: Bool = false) -> CatalogSearchState {
            CatalogSearchState(store: store, refreshing: refreshing, stopped: stopped)
        }
        XCTAssertEqual(state(), .disconnected)
        let url = try XCTUnwrap(URL(string: "https://fixture.invalid/novel"))
        store.nasConnections = [NASConnection(name: "示例", kind: .goNovel, baseURL: url, username: "", password: "", isEnabled: true)]
        XCTAssertEqual(state(refreshing: true), .connecting)
        XCTAssertEqual(state(), .ready)
        store.hasNovelSearched = true
        store.isNovelSearching = true
        XCTAssertEqual(state(), .searching)
        store.isNovelSearching = false
        XCTAssertEqual(state(stopped: true), .stopped)
        store.novelSearchError = "无法读取来源"
        XCTAssertEqual(state(), .failed("无法读取来源"))
        XCTAssertEqual(state(refreshing: true), .connecting)
        store.novelSearchError = nil
        XCTAssertEqual(state(), .empty)
        store.nasConnections = []
        XCTAssertEqual(state(), .disconnected)
    }
}
