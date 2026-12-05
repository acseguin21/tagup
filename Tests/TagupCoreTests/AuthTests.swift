import Foundation
import Testing
@testable import TagupCore

@Suite struct AuthTests {
    @Test func failureReasonsDropTheClosingPeriod() {
        let canceled = NSError(domain: "com.apple.LocalAuthentication", code: -2,
                               userInfo: [NSLocalizedDescriptionKey: "Authentication canceled."])
        #expect(TouchID.describe(canceled, or: "x") == "Authentication canceled")
        let plain = NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "No biometrics"])
        #expect(TouchID.describe(plain, or: "x") == "No biometrics")
        #expect(TouchID.describe(nil, or: "authentication failed") == "authentication failed")
    }
}
