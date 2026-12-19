import Foundation
import Testing
@testable import TScribeKarna

@Suite struct DiskutrymmeTest {
    @Test func gransernaVidStart() {
        #expect(!Diskutrymme.rackerForStart(ledigt: 0))
        #expect(!Diskutrymme.rackerForStart(ledigt: 999_999_999))
        #expect(Diskutrymme.rackerForStart(ledigt: 1_000_000_000))
        #expect(Diskutrymme.rackerForStart(ledigt: 50_000_000_000))
    }

    @Test func gransenUnderInspelning() {
        #expect(Diskutrymme.masteStoppa(ledigt: 0))
        #expect(Diskutrymme.masteStoppa(ledigt: 199_999_999))
        #expect(!Diskutrymme.masteStoppa(ledigt: 200_000_000))
        #expect(!Diskutrymme.masteStoppa(ledigt: 900_000_000))
    }

    @Test func ledigtGarAttLasa() {
        let saknas = FileManager.default.temporaryDirectory.appendingPathComponent("finns-inte/alls")
        #expect((Diskutrymme.ledigt(vid: saknas) ?? 0) > 0)
    }
}
