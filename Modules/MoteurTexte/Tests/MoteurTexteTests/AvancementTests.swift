@testable import moteur_texte
import Synchronization
import Testing

struct AvancementTests {
    func dits(_ parts: [Double]) -> [Double] {
        let recus = Mutex<[Double]>([])
        let avancer = parPourCent { p in recus.withLock { $0.append(p) } }
        for p in parts { avancer(p) }
        return recus.withLock { $0 }
    }

    @Test func unMessageParPourCentAuPlus() {
        #expect(dits((0...100_000).map { Double($0) / 100_000 }).count == 100)
        #expect(dits([0, 0.004, 0.012, 0.019, 0.5, 0.501, 1, 1]) == [0.012, 0.5, 1])
    }

    @Test func jamaisEnArriere() { #expect(dits([0.4, 0.1, 0.39, 0.41]) == [0.4, 0.41]) }
}
