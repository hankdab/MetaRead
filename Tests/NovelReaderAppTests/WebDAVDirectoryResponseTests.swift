import Foundation
import XCTest
@testable import NovelReaderApp

final class WebDAVDirectoryResponseTests: XCTestCase {
    private let baseURL = URL(string: "https://fixture.invalid/books/")!

    private func directory(_ body: String, status: Int) throws -> [NASItem] {
        let response = try XCTUnwrap(HTTPURLResponse(url: baseURL, statusCode: status, httpVersion: nil, headerFields: nil))
        return try WebDAVClient.directoryItems(data: Data(body.utf8), response: response, path: baseURL)
    }

    func testDAVEmptyCollectionIsNotAnError() throws {
        let empty = #"<multistatus xmlns="DAV:"/>"#
        let selfOnly = """
        <D:multistatus xmlns:D="DAV:">
          <D:response><D:href>/books/</D:href><D:status>HTTP/1.1 200 OK</D:status></D:response>
        </D:multistatus>
        """
        for status in [200, 207] {
            XCTAssertTrue(try directory(empty, status: status).isEmpty)
            XCTAssertTrue(try directory(selfOnly, status: status).isEmpty)
        }
    }

    func testDAVSuccessfulPropertiesSurviveMissingOptionalProperties() throws {
        let body = """
        <multistatus xmlns="DAV:">
          <response><href>/books/</href></response>
          <response>
            <href>/books/book%20one.txt</href>
            <propstat><prop><getcontentlength>42</getcontentlength></prop><status>HTTP/1.1 200 OK</status></propstat>
            <propstat><prop><getetag/></prop><status>HTTP/1.1 404 Not Found</status></propstat>
          </response>
        </multistatus>
        """
        for status in [200, 207] {
            let items = try directory(body, status: status)
            XCTAssertEqual(items.map(\.name), ["book one.txt"])
            XCTAssertEqual(items.first?.size, 42)
        }
    }

    func testLoginPageInvalidNamespaceAndMalformedXMLAreRejected() {
        let invalid = [
            "", "login", "<html><body>Sign in</body></html>",
            #"<D:error xmlns:D="DAV:"><D:need-privileges/></D:error>"#,
            #"<multistatus xmlns="urn:unrelated"/>"#,
            #"<multistatus xmlns="DAV:"><response/></multistatus>"#,
            #"<multistatus xmlns="DAV:"><response><href>/books/file.txt</href></response>"#,
            #"<multistatus xmlns="DAV:">Sign in</multistatus>"#
        ]
        for status in [200, 207] {
            for body in invalid {
                XCTAssertThrowsError(try directory(body, status: status), body) { error in
                    XCTAssertEqual(error.localizedDescription, AppServiceError.invalidResponse.localizedDescription)
                }
            }
        }
        XCTAssertThrowsError(try directory(#"<multistatus xmlns="DAV:"/>"#, status: 204))
    }

    func testHTTPAndDAVAuthenticationFailuresArePreserved() {
        for (code, error) in [(401, AppServiceError.unauthorized), (403, AppServiceError.forbidden)] {
            let body = """
            <multistatus xmlns="DAV:">
              <response><href>/books/</href><status>HTTP/1.1 \(code) Error</status></response>
            </multistatus>
            """
            for status in [code, 200, 207] {
                XCTAssertThrowsError(try directory(body, status: status)) {
                    XCTAssertEqual($0.localizedDescription, error.localizedDescription)
                }
            }
        }
    }
}
