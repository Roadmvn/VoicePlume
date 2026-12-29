import Foundation
import Noyau
import Simulation
import Testing

@testable import Capture

@Suite(.timeLimit(.minutes(1))) struct VisioTests {
    private let teams = Usage(application: "com.microsoft.teams2", nom: "Microsoft Teams", micro: true, sortie: true)

    @Test func uneVisioCommenceApresSixSecondesEtFinitApresSeize() {
        var d = DetecteurVisio()
        func dits(_ application: String?, _ instants: ClosedRange<Int>) -> [String] {
            instants.compactMap { t in d.observer(application, Double(t)).map { "\(t) \($0)" } }
        }
        // Une dictée de cinq secondes ne déclenche rien.
        #expect(dits("com.google.Chrome", 0...5) == [])
        #expect(dits(nil, 6...20) == [])
        #expect(dits("us.zoom.xos", 21...60) == [#"27 commencee(application: "us.zoom.xos")"#])
        // Un changement de casque lâche le micro un moment.
        #expect(dits(nil, 61...75) == [])
        #expect(dits("us.zoom.xos", 76...80) == [])
        #expect(dits(nil, 81...120) == ["97 terminee"])
    }

    /// La seconde réunion commence avant que la fin de la première soit remarquée : ses participants doivent être prévenus aussi.
    @Test func deuxVisiosQuiSEnchainentSeDisentToutesLesDeux() {
        var d = DetecteurVisio()
        func dits(_ applications: [String], _ instants: ClosedRange<Int>) -> [String] {
            instants.compactMap { t in
                let usages = applications.map { Usage(application: $0, nom: nil, micro: true, sortie: true) }
                return d.observer(Visio.enCours(usages, suivie: d.suivie)?.application, Double(t)).map { "\(t) \($0)" }
            }
        }
        #expect(dits(["com.microsoft.teams2"], 0...30) == [#"6 commencee(application: "com.microsoft.teams2")"#])
        // Les deux tiennent le micro : la première garde sa place, dans un ordre comme dans l'autre.
        #expect(dits(["us.zoom.xos", "com.microsoft.teams2"], 31...60) == [])
        #expect(dits(["us.zoom.xos"], 61...90) == [#"77 commencee(application: "us.zoom.xos")"#])
        // Un navigateur passe d'un programme à l'autre : c'est la même visio.
        #expect(dits([], 91...120) == ["107 terminee"])
        #expect(dits(["com.google.Chrome"], 121...130) == [#"127 commencee(application: "com.google.Chrome")"#])
        #expect(dits(["com.google.Chrome.app.abc"], 131...160) == [])
    }

    @Test func seuleUneVisioConnueQuiTientLeMicroCompte() {
        let musique = Usage(application: "com.apple.Music", nom: "Musique", micro: false, sortie: true)
        let dictee = Usage(application: "com.apple.CoreSpeech", nom: nil, micro: true, sortie: false)
        let sansMicro = Usage(application: "us.zoom.xos", nom: "Zoom", micro: false, sortie: true)
        #expect(Visio.enCours([musique, dictee, sansMicro]) == nil)
        #expect(Visio.enCours([musique, teams])?.application == "com.microsoft.teams2")
        #expect(Visio.autresSons([musique, teams, sansMicro], visio: nil) == ["Musique", "Zoom"])
    }

    /// La séance et l'atelier écoutent chacun : l'un ne prend pas les événements de l'autre.
    @Test func chaqueEcouteurRecoitTout() async throws {
        let mac = MaterielSimule(horloge: Horloge(son: 0, reelle: 0))
        let ecoute = EcouteVisioMac(mac, pause: .milliseconds(2))
        #expect(!ecoute.enCours)
        mac.changer { [teams] in $0.usages = [teams] }
        #expect(ecoute.enCours)
        let temps = Task { while !Task.isCancelled { mac.changer { $0.horloge?.son += 0.5 }; try? await Task.sleep(for: .milliseconds(5)) } }
        defer { temps.cancel() }
        var seance = ecoute.evenements().makeAsyncIterator(), atelier = ecoute.evenements().makeAsyncIterator()
        #expect(await seance.next() == .commencee(application: "com.microsoft.teams2"))
        #expect(await atelier.next() == .commencee(application: "com.microsoft.teams2"))
        mac.changer { $0.usages = [] }
        #expect(await seance.next() == .terminee)
        #expect(await atelier.next() == .terminee)
    }
}
