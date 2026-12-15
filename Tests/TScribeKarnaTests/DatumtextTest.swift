import Foundation
import Testing
@testable import TScribeKarna

@Suite struct DatumtextTest {
    @Test func kort() {
        let utc = TimeZone(identifier: "UTC")!
        // 2026-12-14 14:32 UTC
        #expect(Datumtext.kort(Date(timeIntervalSince1970: 1797258720), tidszon: utc) == "14 dec 14.32")
        // 2026-05-03 09:05 UTC
        #expect(Datumtext.kort(Date(timeIntervalSince1970: 1777799100), tidszon: utc) == "3 maj 09.05")
    }
}
