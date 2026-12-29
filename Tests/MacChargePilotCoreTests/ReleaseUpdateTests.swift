import XCTest
@testable import MacChargePilotCore

final class ReleaseUpdateTests: XCTestCase {
    func testGitHubReleaseURLParser() throws {
        let releaseURL = try XCTUnwrap(URL(string: "https://github.com/ygercan/MacChargePilot/releases/tag/v1.2.3"))
        XCTAssertEqual(GitHubReleaseURLParser.extractTag(from: releaseURL), "v1.2.3")
        XCTAssertFalse(GitHubReleaseURLParser.isReleasesIndexURL(releaseURL))

        let indexURL = try XCTUnwrap(URL(string: "https://github.com/ygercan/MacChargePilot/releases"))
        XCTAssertNil(GitHubReleaseURLParser.extractTag(from: indexURL))
        XCTAssertTrue(GitHubReleaseURLParser.isReleasesIndexURL(indexURL))
    }

    func testSemanticVersionComparison() {
        let v100 = SemanticVersion(string: "v1.0.0")!
        let v101 = SemanticVersion(string: "1.0.1")!
        let v12 = SemanticVersion(string: "1.2")!
        XCTAssertLessThan(v100, v101)
        XCTAssertLessThan(v101, v12)
        XCTAssertEqual(v12.description, "1.2.0")
        XCTAssertNil(SemanticVersion(string: "invalid"))
    }

    func testWeeklyUpdateScheduler() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(UpdateCheckScheduler.shouldRunAutomaticCheck(isEnabled: false, lastCheckedAt: nil, now: now))
        XCTAssertTrue(UpdateCheckScheduler.shouldRunAutomaticCheck(isEnabled: true, lastCheckedAt: nil, now: now))
        XCTAssertFalse(UpdateCheckScheduler.shouldRunAutomaticCheck(
            isEnabled: true,
            lastCheckedAt: now.addingTimeInterval(-3 * 86_400),
            now: now
        ))
        XCTAssertTrue(UpdateCheckScheduler.shouldRunAutomaticCheck(
            isEnabled: true,
            lastCheckedAt: now.addingTimeInterval(-8 * 86_400),
            now: now
        ))
    }
}
