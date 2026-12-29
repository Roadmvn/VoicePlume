import Doublures
import Foundation
import Noyau
import Testing

/// Un modèle qui n'écrit qu'une réponse à la fois reçoit gratuitement la version à plusieurs demandes.
@Test func lesDemandesPassentLUneApresLAutre() throws {
    let modele = FauxModeleDeLangue(["un", "deux"])
    let demandes = ["a", "b", "c"].map { DemandeAuModele(consigne: "", socle: "texte ", entree: $0, grammaire: "", maximum: 8) }
    var finies: [Int] = []
    let ecrits = try modele.ecrire(demandes, { _ in }) { rang, _ in finies.append(rang) }
    #expect(ecrits.map(\.texte) == ["un", "deux", ""])
    // Une réponse refusée est rendue comme coupée, sans arrêter les autres.
    #expect(ecrits.map(\.complet) == [true, true, false] && finies == [0, 1, 2])
    #expect(modele.entrees == ["texte a", "texte b", "texte c"])
}
