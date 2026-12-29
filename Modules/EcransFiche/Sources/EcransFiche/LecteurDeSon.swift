import AVFAudio
import Foundation
import Noyau

/// Fait entendre un extrait à la fois.
@MainActor @Observable
package final class LecteurDeSon {
    package struct Extrait: Equatable {
        let url: URL
        /// `nil` : le fichier entier.
        var passage: Intervalle?

        package init(url: URL, passage: Intervalle? = nil) {
            self.url = url
            self.passage = passage
        }
    }

    /// Ce que le lecteur demande à un fichier ouvert. Permet d'essayer sans faire de bruit.
    package protocol Son: AnyObject {
        var duration: TimeInterval { get }
        var currentTime: TimeInterval { get set }
        func play() -> Bool
        func stop()
    }

    package private(set) var enCours: Extrait?
    /// Dernier extrait que le Mac n'a pas pu lire.
    package private(set) var illisible: Extrait?
    @ObservationIgnored private let ouvrir: (URL) throws -> any Son
    @ObservationIgnored private var son: (any Son)?
    @ObservationIgnored private var fin: Task<Void, Never>?

    package init(ouvrir: @escaping (URL) throws -> any Son = { try AVAudioPlayer(contentsOf: $0) }) { self.ouvrir = ouvrir }

    package func basculer(_ extrait: Extrait) {
        let memeExtrait = enCours == extrait
        arreter()
        if !memeExtrait { jouer(extrait) }
    }

    package func arreter() {
        fin?.cancel()
        son?.stop()
        (son, fin, enCours) = (nil, nil, nil)
    }

    private func jouer(_ extrait: Extrait) {
        illisible = nil
        guard let ouvert = try? ouvrir(extrait.url) else { return illisible = extrait }
        let passage = extrait.passage ?? Intervalle(0, ouvert.duration)
        ouvert.currentTime = passage.debut
        guard passage.debut < ouvert.duration, ouvert.play() else { return illisible = extrait }
        (son, enCours) = (ouvert, extrait)
        fin = Task { [weak self] in
            try? await Task.sleep(for: .seconds(min(passage.fin, ouvert.duration) - passage.debut))
            if !Task.isCancelled { self?.arreter() }
        }
    }
}

extension AVAudioPlayer: LecteurDeSon.Son {}
