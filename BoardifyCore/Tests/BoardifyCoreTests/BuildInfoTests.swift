import Testing
@testable import BoardifyCore

@Suite("Build information")
struct BuildInfoTests {
    @Test("exposes the shared product name")
    func productName() {
        #expect(BuildInfo.productName == "Starboard")
    }
}
