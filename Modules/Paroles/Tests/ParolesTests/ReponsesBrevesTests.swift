@testable import FluidAudio
import Testing

@Suite struct ReponsesBrevesTests {
    /// La même voix de part et d'autre. Les indices locaux changent dans chaque fenêtre.
    private func fenetres(_ avis: [UInt8], duree: Double = 1.1, retour: Bool = true) -> [WindowActivity] {
        avis.enumerated().map { n, autre in
            let a: UInt8 = n.isMultiple(of: 2) ? 1 : 2
            let b: UInt8 = autre == 4 ? (a == 1 ? 2 : 1) : autre
            let f = (0..<589).map { rang -> UInt8 in
                let t = Double(n * 2) + Double(rang) * 10 / 589
                if t < 7.6 || (retour && t >= 8.6 + duree) { return a }
                if t >= 8.2 && t < 8.2 + duree { return b }
                return 0
            }
            return WindowActivity(windowIndex: n, frames: f)
        }
    }

    @Test func locuteursLocauxRenumerotes() throws {
        let resultat = PreparedDiarization(windows: fenetres([4, 4, 4, 4, 4]), embeddings: []).shortResponses
        #expect(resultat.count == 1)
        let r = try #require(resultat.first)
        #expect(abs(r.lowerBound - 8.2) < 0.03 && abs(r.upperBound - 9.3) < 0.03)
    }

    @Test func premiereFenetreAberrantePuisTroisAccords() throws {
        var fenetres = fenetres([4, 4, 4, 4])
        let premiere = (0..<589).map { rang -> UInt8 in
            let instant = Double(rang) * 10 / 589
            if instant < 7.7 || instant >= 8.85 { return 1 }
            return instant < 8 ? 0 : 2
        }
        // La première fenêtre commence plus tôt et propose une autre borne de fin.
        fenetres[0] = WindowActivity(windowIndex: 0, frames: premiere)
        let resultat = PreparedDiarization(windows: fenetres, embeddings: []).shortResponses
        #expect(resultat.count == 1)
        let r = try #require(resultat.first)
        #expect(abs(r.lowerBound - 8.2) < 0.03 && abs(r.upperBound - 9.3) < 0.03)
    }

    @Test func pauseChevauchementBruitEtAvisIsoleNeSuffisentPas() {
        for exemple in [fenetres([0, 0, 0, 0, 0]), fenetres([1, 2, 1, 2, 1]), fenetres([3, 3, 3, 3, 3]),
            fenetres([0, 0, 4, 0, 0]), fenetres([4, 4, 4, 4], duree: 0.1), fenetres([4, 4, 4, 4], retour: false)]
        {
            #expect(PreparedDiarization(windows: exemple, embeddings: []).shortResponses.isEmpty)
        }
    }
}
