import XCTest
@testable import PsiMobileKit

final class PsiCodeCloudTests: XCTestCase {
    func testSummaryDecodesLegacySessionsWithoutPresence() throws {
        let json = Data("""
        {"id":"legacy","title":"Legacy","repo":"psi","repoName":"psi","updatedAt":"now","status":"read","syncedAt":1,"messageCount":2}
        """.utf8)
        let session = try JSONDecoder().decode(PsiCodeSessionSummary.self, from: json)
        XCTAssertFalse(session.running)
        XCTAssertEqual(session.activeSubagents, 0)
        XCTAssertEqual(session.messageCount, 2)
    }

    func testSummaryDecodesRunningPresence() throws {
        let json = Data("""
        {"id":"live","title":"Live","repo":"psi","repoName":"psi","updatedAt":"now","status":"read","syncedAt":1,"messageCount":2,"running":true,"activeSubagents":3}
        """.utf8)
        let session = try JSONDecoder().decode(PsiCodeSessionSummary.self, from: json)
        XCTAssertTrue(session.running)
        XCTAssertEqual(session.activeSubagents, 3)
    }

    func testCloudConfigRequiresAccessCredentials() {
        XCTAssertFalse(PsiCodeCloudConfig().isConfigured)
        XCTAssertTrue(PsiCodeCloudConfig(baseURL: "https://code.example.com", accessClientID: "id", accessClientSecret: "secret").isConfigured)
    }
}
