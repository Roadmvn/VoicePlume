import EcranInvisible
import SwiftUI
import Testing
@testable import rendu_reunions

@MainActor @Suite struct MotsTests {
    /// Tout ce qui est écrit ou lu par VoiceOver.
    private func ecrits(_ ecran: EcranInvisible) -> [String] {
        ecran.textes + [.button, .menuButton, .checkBox, .textField, .image, .group].flatMap { ecran.noms($0) }
    }

    @Test func pendantLaVerificationLesReglagesNeMontrentPasUnAncienSucces() async throws {
        let creer = try #require(Rendu.panneaux.first { $0.0 == "19-autorisations-test" }?.1)
        let ecran = EcranInvisible(AnyView(creer()), taille: CGSize(width: 560, height: 700))
        for _ in 0..<50 {
            if ecran.textes.contains(where: { $0.contains("Un instant") }) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(ecran.textes.contains { $0.contains("Un instant") && $0.contains("son du Mac") })
        #expect(!ecran.textes.contains { $0.contains("dernière vérification") })
        #expect(!ecran.noms(.button).contains("Vérifier le son du Mac"))
    }

    @Test func premierEcranSelonLesAutorisations() throws {
        var attendus: Set = ["06-liste-vide", "06-liste-vide-autorisation", "06-son-du-mac-jamais-demande", "06-vide-personnel"]
        for creer in Rendu.principales {
            let cas = creer()
            guard attendus.remove(cas.nom) != nil else { continue }
            let ecran = EcranInvisible(Rendu.fenetre(cas), taille: CGSize(width: 900, height: 600))
            let boutons = ecran.noms(.button)
            let micro = cas.nom == "06-liste-vide-autorisation"
            #expect(boutons.filter { $0 == "Autoriser le micro" }.count == (micro ? 1 : 0))
            #expect(boutons.contains("Enregistrer une réunion…") != micro)
            #expect(ecrits(ecran).contains { $0.contains("Le test du son du Mac a réussi") } == (cas.nom == "06-liste-vide"))
            #expect(ecrits(ecran).contains { $0.contains("Usage personnel") } == (cas.nom == "06-vide-personnel"))
        }
        #expect(attendus.isEmpty)
    }

    /// Une réunion se tient aussi autour d'une table : le mot n'a plus sa place nulle part.
    @Test func aucunEtatDessineNeDitVisio() async throws {
        var ecrans: [(String, EcranInvisible, () -> Void)] = Rendu.principales.map { creer in
            let cas = creer()
            return (cas.nom, EcranInvisible(Rendu.fenetre(cas), taille: CGSize(width: 1100, height: 720)), { cas.ensuite(cas.contexte) })
        }
        ecrans += Rendu.panneaux.map { nom, creer in
            (nom, EcranInvisible(AnyView(creer()), taille: CGSize(width: 560, height: 700)), {})
        }
        for (_, _, ensuite) in ecrans { ensuite() }
        // La recherche attend une pause dans la frappe.
        try await Task.sleep(for: .seconds(1))
        for (nom, ecran, _) in ecrans {
            let ecrits = ecrits(ecran)
            #expect(ecrits.count > 2, "\(nom)")
            #expect(!ecrits.contains { $0.localizedCaseInsensitiveContains("visio") }, "\(nom)")
            if nom.contains("-table") { #expect(!ecrits.contains { $0.contains("distance") }, "\(nom)") }
        }
    }
}
