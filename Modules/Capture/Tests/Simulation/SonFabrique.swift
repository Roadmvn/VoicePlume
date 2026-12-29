import Accelerate
import Foundation
import Noyau

/// Un hasard qui se rejoue à l'identique.
package struct Hasard: RandomNumberGenerator {
    package var etat: UInt64

    package init(etat: UInt64) { self.etat = etat }

    package mutating func next() -> UInt64 {
        etat &+= 0x9E37_79B9_7F4A_7C15
        let a = (etat ^ (etat >> 30)) &* 0xBF58_476D_1CE4_E5B9
        let b = (a ^ (a >> 27)) &* 0x94D0_49BB_1331_11EB
        return b ^ (b >> 31)
    }
}

/// Une minute de chaque son, toujours la même, à répéter. Elle ne tombe pas juste sur un passage : chaque tour se découpe autrement.
package enum SonFabrique: Sendable {
    case blanc, rose, grave, ventilation, circulation, ronflement, clavier, voix, table

    package static let bruitsContinus: [Self] = [.blanc, .rose, .grave, .ventilation, .ronflement]
    package static let bruits = bruitsContinus + [.circulation, .clavier]
    private static let longueur = 60 * FormatSon.cadence + 777

    /// À ce niveau moyen, en décibels.
    package func a(_ decibels: Float) -> [Float] {
        let son = brut()
        return vDSP.multiply(pow(10, decibels / 20) / vDSP.rootMeanSquare(son), son)
    }

    private func brut() -> [Float] {
        var hasard = Hasard(etat: 7)
        let souffle = (0..<Self.longueur).map { _ in Float.random(in: -1...1, using: &hasard) }
        switch self {
        case .blanc: return souffle
        case .rose:
            let bandes: [(Float, Float)] = [(0.998, 0.1), (0.963, 0.3), (0.57, 1.05)]
            return bandes.reduce(vDSP.multiply(0.18, souffle)) { vDSP.add($0, vDSP.multiply($1.1, Self.assourdir(souffle, $1.0))) }
        case .grave: return Self.assourdir(souffle, 0.99)
        case .ventilation: return Self.assourdir(souffle, 0.9)
        case .ronflement:
            let harmoniques: [(Double, Float)] = [(50, 1), (100, 0.8), (150, 0.5), (250, 0.25), (350, 0.1), (550, 0.05)]
            return (0..<Self.longueur).map { i in
                harmoniques.reduce(0) { $0 + $1.1 * Float(sin(2 * .pi * $1.0 * Double(i) / Double(FormatSon.cadence))) }
            }
        case .circulation: return Self.circulation(souffle, &hasard)
        case .clavier: return Self.clavier(souffle, &hasard)
        case .voix: return Self.voix(&hasard)
        case .table:
            // Quatre personnes à la fois : presque jamais de silence.
            let voix = Self.voix(&hasard)
            return [13, 29, 41].map { $0 * FormatSon.cadence }.reduce(voix) { vDSP.add($0, Array(voix[$1...] + voix[..<$1])) }
        }
    }

    /// Plus `mou` est proche de 1, plus il ne reste que des graves.
    private static func assourdir(_ son: [Float], _ mou: Float) -> [Float] {
        var y: Float = 0
        return son.map { y = mou * y + $0; return y }
    }

    /// Des voitures approchent et s'éloignent en quelques secondes, derrière une fenêtre.
    private static func circulation(_ souffle: [Float], _ hasard: inout Hasard) -> [Float] {
        let rue = assourdir(assourdir(souffle, 0.96), 0.96), fond = assourdir(souffle, 0.9)
        var passages: [(heure: Double, largeur: Double, force: Double)] = [], heure = 0.0
        while heure < 60 {
            heure += .random(in: 4...20, using: &hasard)
            passages.append((heure, .random(in: 1...3, using: &hasard), .random(in: 0.3...1, using: &hasard)))
        }
        return rue.indices.map { i in
            let t = Double(i) / Double(FormatSon.cadence)
            let force = passages.reduce(0.15) { $0 + $1.force * exp(-pow((t - $1.heure) / $1.largeur, 2) / 2) }
            return rue[i] * Float(force) + fond[i]
        }
    }

    /// Six touches par seconde, chacune avec son retour, par rafales, tout près du micro d'un Mac au calme.
    private static func clavier(_ souffle: [Float], _ hasard: inout Hasard) -> [Float] {
        var son = vDSP.multiply(0.005, assourdir(souffle, 0.9)), heure = 0.0
        func frapper(_ heure: Double, _ force: Float) {
            let place = Int(heure * Double(FormatSon.cadence))
            for i in 0..<480 where place + i < son.count { son[place + i] += force * souffle[i] * exp(-Float(i) / 80) }
        }
        while heure < 60 {
            for _ in 0..<Int.random(in: 5...60, using: &hasard) {
                heure += .random(in: 0.1...0.24, using: &hasard)
                frapper(heure, 1)
                frapper(heure + .random(in: 0.06...0.11, using: &hasard), 0.5)
            }
            heure += .random(in: 0.5...4, using: &hasard)
        }
        return son
    }

    /// Une personne qui parle sans arrêt, avec les pauses d'une vraie phrase, loin dans une pièce qui résonne.
    private static func voix(_ hasard: inout Hasard) -> [Float] {
        let cadence = Double(FormatSon.cadence), hauteur = Double.random(in: 100...220, using: &hasard)
        var son: [Float] = [], phase = 0.0
        while son.count < longueur {
            for _ in 0..<Int.random(in: 4...18, using: &hasard) {
                let note = hauteur * .random(in: 0.85...1.2, using: &hasard), force = Float.random(in: 0.3...1, using: &hasard)
                let duree = Int(cadence * .random(in: 0.09...0.25, using: &hasard))
                // Une impulsion par vibration des cordes vocales, que la bouche fait résonner à deux hauteurs.
                var syllabe = (0..<duree).map { i in
                    phase += note / cadence
                    defer { phase.formTruncatingRemainder(dividingBy: 1) }
                    return phase >= 1 ? force * sin(.pi * Float(i) / Float(duree)) : 0
                }
                syllabe = assourdir(syllabe, 0.9)
                let bouche = [Double.random(in: 300...750, using: &hasard), .random(in: 900...2200, using: &hasard)]
                son += zip(resonner(syllabe, bouche[0]), resonner(syllabe, bouche[1])).map { $0 + 0.4 * $1 }
                son += [Float](repeating: 0, count: Int(cadence * .random(in: 0.02...0.08, using: &hasard)))
            }
            son += [Float](repeating: 0, count: Int(cadence * .random(in: 0.3...0.9, using: &hasard)))
        }
        // Quatre échos qui se répondent s'éteignent en 0,4 s.
        let murs = [475, 594, 658, 699].map { retard -> [Float] in
            var mur = son
            let reste = Float(pow(10, -3 * Double(retard) / cadence / 0.4))
            for i in retard..<mur.count { mur[i] += reste * mur[i - retard] }
            return mur
        }
        return Array(murs.reduce(son, vDSP.add).prefix(longueur))
    }

    private static func resonner(_ son: [Float], _ hauteur: Double) -> [Float] {
        let r = Float(0.97), c = 2 * r * Float(cos(2 * .pi * hauteur / Double(FormatSon.cadence)))
        var a: Float = 0, b: Float = 0
        return son.map { x in
            (a, b) = (x + c * a - r * r * b, a)
            return a
        }
    }
}

extension [Float] {
    /// Le son joué sans fin, à partir de cet échantillon.
    package func boucle(depuis debut: Int, _ longueur: Int) -> ArraySlice<Float> {
        let i = debut % count
        return i + longueur <= count ? self[i..<i + longueur] : self[i...] + boucle(depuis: 0, longueur - (count - i))
    }

    /// Les 4000 échantillons d'un passage.
    package func passage(_ n: Int) -> [Float] { Array(boucle(depuis: n * 4000, 4000)) }
}
