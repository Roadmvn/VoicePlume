import Doublures
import Foundation
import Testing

/// Une personne qui enchaîne les gestes au hasard, avec les vrais services. Un passage rapide à chaque fois, un long à la demande :
/// GRAINES=1,2,3 GRAINES_DISQUE=11,12 PAS=400. Pour rejouer une faute, sa graine, et GESTES=4,17,32 pour n'en garder que ces gestes.
@MainActor @Suite(.serialized, .timeLimit(.minutes(9))) struct HasardTests {
    private nonisolated static func entiers(_ nom: String) -> [Int]? {
        ProcessInfo.processInfo.environment[nom].map { $0.split(separator: ",").compactMap { Int($0) } }
    }

    // Avec celle du petit disque, ces graines font presque tous les gestes de la marche en vingt secondes.
    private static let pas = entiers("PAS")?.first ?? 90
    private static let gestes = entiers("GESTES").map(Set.init) ?? Set(1...pas)

    @Test(arguments: entiers("GRAINES") ?? [1, 18, 31]) func gestesAuHasard(graine: Int) async throws {
        try await marcher(graine, nil)
    }

    @Test(arguments: entiers("GRAINES_DISQUE") ?? [43]) func gestesAuHasardSurUnPetitDisque(graine: Int) async throws {
        let disque = try await DisqueDEssai(megaoctets: 200)
        do { try await marcher(graine, disque) } catch { Issue.record(error) }
        try await disque.demonter()
    }

    private func marcher(_ graine: Int, _ disque: DisqueDEssai?) async throws {
        let marche = try Marche(graine: graine, disque: disque)
        await marche.marcher(pas: Self.pas, gardes: Self.gestes)
        #expect(marche.fautes.isEmpty, "graine \(graine), \(marche.journal.count) gestes :\n\(marche.fautes.joined(separator: "\n"))")
    }
}

/// La même graine donne la même suite de tirages.
struct Hasard {
    private var etat: UInt64

    init(_ graine: Int) { etat = UInt64(graine) &* 0x2545_F491_4F6C_DD1D &+ 1 }

    mutating func parmi(_ n: Int) -> Int {
        etat &+= 0x9E37_79B9_7F4A_7C15
        var z = etat
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((z ^ (z >> 31)) % UInt64(n))
    }
}
