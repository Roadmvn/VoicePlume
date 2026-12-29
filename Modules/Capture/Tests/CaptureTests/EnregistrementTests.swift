import CoreAudio
import Foundation
import Noyau
import Simulation
import Testing

@testable import Capture

/// Une prise entière sur un Mac imaginaire, avec une horloge qui avance à la demande : aucun délai réel, aucun hasard.
/// En série : chaque prise réserve plus de cent mégaoctets, et les essais à la vitesse réelle ont besoin du processeur.
@Suite(.serialized) struct EnregistrementTests {
    let essai = Essai()
    let mac = MaterielSimule(horloge: Horloge(son: 1000, reelle: 5000))

    private func ouvrir(micro: Micro? = nil, visio: String? = nil, sonDuMac: Bool = true) async throws -> Enregistrement {
        let e = try Enregistrement(essai.dossier, prise: 1, micro: micro, visio: visio, sonDuMac: sonDuMac, mac)
        await e.surveiller()
        return e
    }

    private func demarrage(_ micro: Micro) -> [EvenementCapture] {
        [.ecoute(.microSeul), .micro(micro), .ecoute(.toutLeMac), .demarre]
    }

    /// Ce qui a été dit, sans le démarrage.
    private func finir(_ e: Enregistrement) async -> [EvenementCapture] {
        _ = await e.arreter()
        return await e.evenements.tout.filter { !demarrage(interne).contains($0) }
    }

    private let interne = Micro(id: "interne", nom: "interne"), casque = Micro(id: "casque", nom: "casque")

    @Test func lesDeuxPistesSontEcritesEtAlignees() async throws {
        defer { essai.nettoyer() }
        let e = try await ouvrir()
        // Rien n'est écrit : « Enregistrement » ne doit pas encore s'afficher.
        await e.ecrivain.ecrire()
        await mac.avancer(20, e)
        let duree = await e.arreter()
        #expect(abs(duree - 20) < 0.1)
        #expect(duree == essai.dossier.duree(prise: 1))
        #expect(await e.evenements.tout == demarrage(interne))
        // Le micro d'abord : un casque Bluetooth change de mode à ce moment.
        #expect(mac.actuel.ouvertures == ["moi interne", "autres haut-parleurs"])
        let moi = try lire(essai.caf(.moi)), autres = try lire(essai.caf(.autres))
        #expect(abs(moi.count - autres.count) < 1600)
        #expect(abs(hauteur(seconde(moi, 10)) - 440) < 2)
        #expect(abs(hauteur(seconde(autres, 10)) - 880) < 2)
        await e.surveiller()
        #expect(mac.ouvertes(.moi) + mac.ouvertes(.autres) == 0)
    }

    @Test func demarreAttendLePremierSonEcrit() async throws {
        defer { essai.nettoyer() }
        mac.changer { $0.figes = [.moi, .autres] }
        let e = try await ouvrir()
        await mac.avancer(5, e)
        #expect(!(await finirEtTout(e)).contains(.demarre))
    }

    private func finirEtTout(_ e: Enregistrement) async -> [EvenementCapture] {
        _ = await e.arreter()
        return await e.evenements.tout
    }

    // MARK: Micro

    @Test func leMicroDebranchePasseSurUnAutrePuisRevient() async throws {
        defer { essai.nettoyer() }
        let e = try await ouvrir(micro: casque)
        await mac.avancer(5, e)
        mac.changer { $0.micros.removeAll { $0.uid == "casque" } }
        await mac.avancer(5, e)
        mac.changer { $0.micros.append(.simulee("casque")) }
        await mac.avancer(5, e)
        #expect(await finirEtTout(e).filter { if case .micro = $0 { true } else { false } } == [.micro(casque), .micro(interne), .micro(casque)])
        let moi = try lire(essai.caf(.moi))
        #expect(abs(Double(moi.count) / 16_000 - 15) < 0.1)
        #expect(abs(hauteur(seconde(moi, 13)) - 440) < 2)
    }

    /// macOS peut n'avoir aucun micro par défaut alors qu'un autre est branché.
    @Test func sansMicroParDefautUnAutreEstPris() async throws {
        defer { essai.nettoyer() }
        mac.changer { $0.microParDefaut = nil }
        let e = try await ouvrir()
        await mac.avancer(3, e)
        #expect(await finirEtTout(e) == demarrage(interne))
    }

    @Test func plusAucunMicro() async throws {
        defer { essai.nettoyer() }
        let e = try await ouvrir()
        await mac.avancer(5, e)
        mac.changer { $0.micros = [] }
        await mac.avancer(60, e)
        // La piste sans appareil avance avec l'autre : la place sur le disque reste prévue.
        #expect(FormatSon.duree(caf: essai.caf(.moi)) > 60)
        mac.changer { $0.micros = [.simulee("interne")] }
        await mac.avancer(15, e)
        // Un seul message, et aucune fausse alerte de piste muette.
        #expect(await finir(e) == [.microAbsent])
        let moi = try lire(essai.caf(.moi)), autres = try lire(essai.caf(.autres))
        #expect(seconde(moi, 30).allSatisfy { $0 == 0 })
        #expect(abs(hauteur(seconde(moi, 75)) - 440) < 2)
        #expect(abs(hauteur(seconde(autres, 30)) - 880) < 2)
    }

    private static let integre = Signature.simulee("interne", .integre), bluetooth = Signature.simulee("casque", .bluetooth)
    private static let usb = Signature.simulee("usb"), iphone = Signature.simulee("iphone")

    private var microsOuverts: [String] { mac.actuel.ouvertures.filter { $0.hasPrefix("moi ") }.map { String($0.dropFirst(4)) } }

    /// Des écouteurs restés connectés n'entendraient que celui qui les porte.
    @Test(arguments: [
        ([integre, bluetooth], "casque", "interne"),
        ([bluetooth, iphone], "casque", "casque"),
        ([integre, bluetooth, usb], "usb", "usb"),
        ([bluetooth, integre], nil, "interne"),
    ]) func leMicroAutomatiqueEviteUnCasqueBluetooth(_ micros: [Signature], _ parDefaut: String?, _ attendu: String) async throws {
        defer { essai.nettoyer() }
        mac.changer { ($0.micros, $0.microParDefaut) = (micros, parDefaut) }
        let e = try await ouvrir()
        await mac.avancer(3, e)
        _ = await e.arreter()
        #expect(microsOuverts == [attendu])
    }

    /// Autour d'une table, casque oublié dans un sac et resté micro par défaut : une page web ne doit pas y emmener la réunion.
    @Test(arguments: [4, 60]) func unCasqueOublieNEstJamaisPris(_ secondes: Double) async throws {
        defer { essai.nettoyer() }
        mac.changer { $0.microParDefaut = "casque" }
        let e = try await ouvrir()
        await mac.avancer(10, e)
        mac.tenir("casque", par: "com.google.Chrome")
        await mac.avancer(secondes, e)
        mac.tenir(nil)
        await mac.avancer(30, e)
        #expect(await finir(e) == [])
        #expect(microsOuverts == ["interne"])
    }

    @Test func leCasqueNEstPrisQuePendantUneVisio() async throws {
        defer { essai.nettoyer() }
        mac.changer { $0.microParDefaut = "casque" }
        mac.tenir("casque")
        let e = try await ouvrir()
        await mac.avancer(30, e)
        // En sourdine, une visio peut lâcher le micro un moment : la voix ne change pas pour si peu.
        mac.tenir(nil)
        await mac.avancer(10, e)
        mac.tenir("casque")
        await mac.avancer(10, e)
        #expect(microsOuverts == ["casque"])
        // Finie : retour au micro du Mac, casque toujours branché.
        mac.tenir(nil)
        await mac.avancer(Seuils.visioFinie - 1, e)
        #expect(microsOuverts == ["casque"])
        await mac.avancer(5, e)
        #expect(microsOuverts == ["casque", "interne"])
        await mac.avancer(60, e)
        mac.tenir("casque")
        await mac.avancer(3, e)
        #expect(microsOuverts == ["casque", "interne", "casque"])
        #expect(await finirEtTout(e).filter { if case .micro = $0 { true } else { false } } == [.micro(casque), .micro(interne), .micro(casque)])
    }

    /// Seule l'application présente au départ est suivie, sous tous ses noms.
    @Test func uneApplicationArriveeApresLeDepartNEstPasSuivie() async throws {
        defer { essai.nettoyer() }
        mac.tenir("casque", par: "com.google.Chrome")
        let e = try await ouvrir()
        await mac.avancer(10, e)
        mac.tenir("casque", par: "com.google.Chrome.helper")
        await mac.avancer(30, e)
        #expect(microsOuverts == ["casque"])
        mac.tenir("casque", par: "us.zoom.xos")
        await mac.avancer(60, e)
        #expect(microsOuverts == ["casque", "interne"])
        _ = await e.arreter()
    }

    @Test func unCasqueBrancheOuDebrancheEnRoute() async throws {
        defer { essai.nettoyer() }
        mac.changer { $0.micros = [Self.integre] }
        let e = try await ouvrir()
        await mac.avancer(5, e)
        // macOS en fait aussitôt le micro par défaut.
        mac.changer { $0.micros.append(Self.bluetooth); $0.microParDefaut = "casque" }
        await mac.avancer(10, e)
        #expect(microsOuverts == ["interne"])
        // Un micro de table, lui, entend tout le monde.
        mac.changer { $0.micros.append(Self.usb); $0.microParDefaut = "usb" }
        await mac.avancer(5, e)
        mac.changer { $0.micros.removeAll { $0.uid != "interne" }; $0.microParDefaut = "interne" }
        await mac.avancer(5, e)
        #expect(microsOuverts == ["interne", "usb", "interne"])
        _ = await e.arreter()
    }

    /// Le casque d'une visio s'éteint : le micro du Mac prend le relais tout de suite, sans attendre la fin de la visio.
    @Test func leCasqueDUneVisioDebrancheEstRemplaceAussitot() async throws {
        defer { essai.nettoyer() }
        mac.tenir("casque")
        let e = try await ouvrir()
        await mac.avancer(10, e)
        mac.tenir(nil)
        mac.changer { $0.micros.removeAll { $0.uid == "casque" } }
        await mac.avancer(3, e)
        #expect(microsOuverts == ["casque", "interne"])
        _ = await e.arreter()
    }

    /// Le choix de la personne passe avant le type de micro et avant la visio, du début à la fin.
    @Test(arguments: ["casque", "interne"]) func leMicroChoisiPasseAvantTout(_ choisi: String) async throws {
        defer { essai.nettoyer() }
        let autre = choisi == "casque" ? "interne" : "casque"
        mac.changer { $0.microParDefaut = "casque" }
        mac.tenir(autre)
        let e = try await ouvrir(micro: Micro(id: choisi, nom: choisi))
        await mac.avancer(5, e)
        mac.tenir(nil)
        await mac.avancer(30, e)
        mac.tenir(autre)
        await mac.avancer(30, e)
        #expect(microsOuverts == [choisi])
        _ = await e.arreter()
    }

    /// « Automatique » choisi en route suit la visio du départ, pas une application arrivée depuis.
    @Test(arguments: [true, false]) func revenirAAutomatiqueSuitLInstantDuDepart(_ visioAuDepart: Bool) async throws {
        defer { essai.nettoyer() }
        let usb = Micro(id: "usb", nom: "usb")
        mac.changer { $0.micros.append(Self.usb) }
        if visioAuDepart { mac.tenir("casque") }
        let e = try await ouvrir(micro: usb)
        await mac.avancer(5, e)
        mac.tenir("casque")
        await mac.avancer(5, e)
        e.partage.etat.withLock { $0.microChoisi = nil }
        await e.moi.changer()
        #expect(microsOuverts == ["usb", visioAuDepart ? "casque" : "interne"])
        _ = await e.arreter()
    }

    @Test func leBranchementDUnMicroSeLitSurLAppareil() {
        #expect(Liaison(kAudioDeviceTransportTypeBuiltIn) == .integre)
        #expect(Liaison(kAudioDeviceTransportTypeBluetooth) == .bluetooth && Liaison(kAudioDeviceTransportTypeBluetoothLE) == .bluetooth)
        #expect(Liaison(kAudioDeviceTransportTypeUSB) == .autre && Liaison(nil) == .autre)
    }

    @Test func seulsLesNombresFlottantsDe32BitsSontLus() {
        func format(_ drapeaux: AudioFormatFlags, _ bits: UInt32) -> AudioStreamBasicDescription {
            AudioStreamBasicDescription(
                mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: drapeaux, mBytesPerPacket: bits / 8,
                mFramesPerPacket: 1, mBytesPerFrame: bits / 8, mChannelsPerFrame: 1, mBitsPerChannel: bits, mReserved: 0)
        }
        #expect(Signature.lisible(format(kAudioFormatFlagsNativeFloatPacked, 32)))
        #expect(!Signature.lisible(format(kAudioFormatFlagsNativeFloatPacked, 64)))
        #expect(!Signature.lisible(format(kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, 32)))
        #expect(!Signature.lisible(format(kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, 16)))
        #expect(!Signature.lisible(format(kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsBigEndian, 32)))
    }

    /// Lecture seule des appareils de ce Mac : rien n'est ouvert.
    @Test func laLectureDesAppareilsDuMac() {
        for micro in MaterielMac().micros() {
            #expect(!micro.uid.isEmpty && micro.voies > 0 && micro.cadence >= 8000)
            #expect(MaterielMac().micro(uid: micro.uid) == micro)
        }
        #expect(MaterielMac().micro(uid: "inconnu") == nil)
    }

    // MARK: Écriture

    @Test func leSonDuDernierInstantEstEcrit() async throws {
        defer { essai.nettoyer() }
        let e = try await ouvrir()
        await mac.avancer(3, e)
        mac.livrer(0.9)
        #expect(abs(await e.arreter() - 3.9) < 0.05)
        // Un appareil pas encore rendu continue de livrer : rien ne doit s'ajouter.
        mac.livrer(1)
        await e.ecrivain.ecrire()
        #expect(abs(essai.dossier.duree(prise: 1) - 3.9) < 0.05)
    }

    /// Le disque ne répond pas pendant quinze secondes : dix sont gardées, un silence remplace le reste, la suite est à sa place.
    @Test func uneEcritureTropEnRetardNeDecaleRien() async throws {
        defer { essai.nettoyer() }
        mac.changer { $0.micros = [.simulee("interne", cadence: 48_000)] }
        let e = try await ouvrir()
        await mac.avancer(5, e)
        for _ in 0..<60 { mac.livrer(0.25) }
        await mac.avancer(5, e)
        #expect(abs(await e.arreter() - 25) < 0.1)
        let moi = try lire(essai.caf(.moi))
        #expect(abs(hauteur(seconde(moi, 13)) - 440) < 2)
        #expect(seconde(moi, 17).allSatisfy { $0 == 0 })
        #expect(abs(hauteur(seconde(moi, 22)) - 440) < 2)
    }

    @Test func leSonEstLisibleParLaPersonneSeule() async throws {
        defer { essai.nettoyer() }
        let e = try await ouvrir()
        for (url, droits) in [(essai.caf(.moi), 0o600), (essai.caf(.autres), 0o600), (essai.dossier.url(.son), 0o700)] {
            #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == droits)
        }
        _ = await e.arreter()
    }

    // MARK: Réouverture

    /// Quarante pannes de suite, tirées d'une graine : les pistes repartent seules, restent calées, et aucune alerte ne reste affichée.
    @Test(arguments: 1...12) func desPannesAuHasardNeDecalentRien(_ graine: UInt64) async throws {
        defer { essai.nettoyer() }
        var hasard = Hasard(etat: graine)
        if graine.isMultiple(of: 2) { mac.tenir("casque") }
        let e = try await ouvrir()
        for _ in 0..<40 {
            let cadence: UInt32 = [16_000, 24_000, 44_100, 48_000].randomElement(using: &hasard)!
            let pannes: [(inout MaterielSimule.Etat) -> Void] = [
                { $0.micros = [] }, { $0.micros = [.simulee("interne", cadence: cadence), .simulee("casque")] },
                { $0.sortie = nil }, { $0.sortie = .simulee("casque", cadence: cadence) },
                { $0.figes = [.moi] }, { $0.figes = [.autres] }, { $0.figes = [] },
                { $0.refus = [.moi] }, { $0.refus = [.autres] }, { $0.refus = [] },
                { $0.microDeLaVisio = "casque" }, { $0.microDeLaVisio = nil }, { $0.usages = [] },
                { $0.cretes[.autres] = 0 }, { $0.horloge?.reelle += 100 },
                { $0.usages = [Usage(application: "us.zoom.xos", nom: "Zoom", micro: true, sortie: true)] },
            ]
            mac.changer(pannes.randomElement(using: &hasard)!)
            await mac.avancer(Double(Int.random(in: 1...8, using: &hasard)), e)
            #expect(mac.ouvertes(.moi) <= 1 && mac.ouvertes(.autres) <= 1)
        }
        mac.changer {
            ($0.micros, $0.sortie) = ([.simulee("interne"), .simulee("casque")], .simulee("haut-parleurs"))
            ($0.figes, $0.refus, $0.cretes) = ([], [], [.moi: 0.5, .autres: 0.5])
        }
        await mac.avancer(20, e)
        let attendue = mac.horloge().son - 1000
        let dits = await finirEtTout(e)
        for (piste, note) in [(Piste.moi, 440.0), (.autres, 880)] {
            let son = try lire(essai.caf(piste))
            #expect(abs(Double(son.count) / 16_000 - attendue) < 0.12)
            #expect(abs(hauteur(son.suffix(5 * 16_000)) - note) < 2)
            #expect(alertes(dits, piste).last != "muette")
        }
        #expect(dits.last { if case .micro = $0 { true } else { $0 == .microAbsent } } != .microAbsent)
    }

    @Test func unAppareilQuiChangeOuSeFigeEstRouvert() async throws {
        defer { essai.nettoyer() }
        let e = try await ouvrir()
        await mac.avancer(5, e)
        // Le casque passe en mode appel : même appareil, autre fréquence.
        mac.changer { $0.sortie = .simulee("haut-parleurs", cadence: 48_000) }
        await mac.avancer(1, e)
        #expect(mac.actuel.ouvertures.count == 2)
        await mac.avancer(5, e)
        #expect(mac.actuel.ouvertures.suffix(1) == ["autres haut-parleurs"])
        mac.changer { $0.figes = [.moi] }
        await mac.avancer(3, e)
        mac.changer { $0.figes = [] }
        await mac.avancer(5, e)
        #expect(mac.actuel.ouvertures.suffix(1) == ["moi interne"])
        #expect(await finir(e) == [])
        #expect(abs(hauteur(seconde(try lire(essai.caf(.autres)), 9)) - 880) < 2)
        #expect(abs(hauteur(seconde(try lire(essai.caf(.moi)), 17)) - 440) < 2)
    }

    /// Des zéros exacts pendant un appel : appareil mort, ou accès refusé. Trois reconstructions, la première avant l'alerte.
    @Test func leSonDuMacMortEstReconstruitTroisFois() async throws {
        defer { essai.nettoyer() }
        mac.changer { $0.usages = [appel]; $0.cretes[.autres] = 0 }
        let e = try await ouvrir()
        var instants: [Int] = []
        for seconde in 1...250 {
            let avant = mac.actuel.ouvertures.count
            await mac.avancer(1, e)
            if mac.actuel.ouvertures.count > avant { instants.append(seconde) }
        }
        #expect(mac.actuel.ouvertures.count { $0 == "moi interne" } == 1)
        #expect(instants.count == 3 && zip(instants, [30, 90, 150]).allSatisfy { abs($0 - $1) <= 4 })
        #expect(alertes(await finir(e), .autres) == ["muette"])
    }

    // MARK: Son du Mac facultatif

    @Test func sansSonDuMacSeulLeMicroEstOuvert() async throws {
        defer { essai.nettoyer() }
        mac.changer { $0.usages = [appel, musique] }
        let e = try await ouvrir(sonDuMac: false)
        await mac.avancer(90, e)
        let duree = await e.arreter()
        // Ni alerte, ni application nommée : rien n'est écouté.
        #expect(await e.evenements.tout == [.ecoute(.microSeul), .micro(interne), .demarre])
        #expect(mac.actuel.ouvertures == ["moi interne"])
        let autres = try lire(essai.caf(.autres))
        #expect(abs(Double(autres.count) / 16_000 - duree) <= 2 && autres.allSatisfy { $0 == 0 })
        #expect(abs(duree - 90) < 0.1)
    }

    @Test func leSonDuMacSOuvreEnCoursDeRoute() async throws {
        defer { essai.nettoyer() }
        let e = try await ouvrir(sonDuMac: false)
        await mac.avancer(20, e)
        // Un double clic n'ouvre qu'une fois.
        async let premier: Void = e.relancer(.autres)
        async let second: Void = e.relancer(.autres)
        _ = await (premier, second)
        await mac.avancer(20, e)
        #expect(mac.actuel.ouvertures == ["moi interne", "autres haut-parleurs"])
        // Ouvert, il se relance comme avant.
        await e.relancer(.autres)
        #expect(mac.actuel.ouvertures.count == 3)
        await mac.avancer(5, e)
        #expect(await finirEtTout(e) == [.ecoute(.microSeul), .micro(interne), .demarre, .ecoute(.toutLeMac)])
        let moi = try lire(essai.caf(.moi)), autres = try lire(essai.caf(.autres))
        #expect(abs(moi.count - autres.count) < 1600)
        #expect(seconde(autres, 18.5).allSatisfy { $0 == 0 })
        #expect(abs(hauteur(seconde(autres, 20.5)) - 880) < 2)
        #expect(abs(hauteur(seconde(moi, 20)) - 440) < 2)
    }

    /// Le démarrage n'attend que ce qui a été demandé et peut encore répondre.
    @Test func leDemarrageNAttendRienDInutile() async throws {
        defer { essai.nettoyer() }
        func joue(prise: Int, sonDuMac: Bool, _ passages: (Enregistrement) async -> Void) async throws -> Bool {
            let e = try Enregistrement(essai.dossier, prise: prise, micro: nil, visio: nil, sonDuMac: sonDuMac, mac)
            await passages(e)
            let joue = e.partage.etat.withLock { $0.demarrageJoue }
            _ = await e.arreter()
            return joue
        }
        #expect(try await joue(prise: 1, sonDuMac: false) { await $0.moi.surveiller() })
        #expect(try await !joue(prise: 2, sonDuMac: true) { await $0.moi.surveiller() })
        #expect(try await joue(prise: 3, sonDuMac: true) { await $0.surveiller() })
        mac.changer { $0.sortie = nil }
        #expect(try await joue(prise: 4, sonDuMac: true) { await $0.surveiller() })
        // Rien d'ouvert : un second essai peut encore réussir.
        mac.changer { $0.refus = [.moi] }
        #expect(try await !joue(prise: 5, sonDuMac: false) { await $0.moi.surveiller() })
    }

    /// Un casque met plus d'une seconde à s'ouvrir : tout ce qu'il livre ensuite est gardé, à sa place.
    @Test(arguments: [false, true]) func rienNeManqueDepuisLOuvertureDuMicro(_ sonDuMac: Bool) async throws {
        defer { essai.nettoyer() }
        let e = try Enregistrement(essai.dossier, prise: 1, micro: nil, visio: nil, sonDuMac: sonDuMac, mac)
        mac.changer { $0.horloge?.son += 1.3; $0.horloge?.reelle += 1.3 }
        await e.surveiller()
        mac.livrer(0.2)
        await e.ecrivain.ecrire()
        mac.livrer(1)
        #expect(abs(await e.arreter() - 2.5) < 0.05)
        let moi = try lire(essai.caf(.moi))
        #expect(abs(Double(moi.firstIndex { $0 != 0 } ?? 0) / 16_000 - 1.3) < 0.01)
        #expect(abs(hauteur(seconde(moi, 1.4)) - 440) < 2)
    }

    /// Un Mac sans haut-parleur enregistre quand même, et le son du Mac suit dès qu'une sortie existe.
    @Test func sansSortieLeMicroSuffit() async throws {
        defer { essai.nettoyer() }
        mac.changer { $0.sortie = nil }
        let e = try await ouvrir()
        await mac.avancer(5, e)
        #expect(mac.actuel.ouvertures == ["moi interne"])
        mac.changer { $0.sortie = .simulee("haut-parleurs") }
        await mac.avancer(5, e)
        #expect(await finirEtTout(e) == [.ecoute(.microSeul), .micro(interne), .demarre, .ecoute(.toutLeMac)])
        #expect(abs(hauteur(seconde(try lire(essai.caf(.autres)), 8)) - 880) < 2)
    }

    // MARK: Pistes muettes

    private let appel = Usage(application: "us.zoom.xos", nom: "Zoom", micro: true, sortie: true)
    private let musique = Usage(application: "com.apple.Music", nom: "Musique", micro: false, sortie: true)

    private func alertes(_ dits: [EvenementCapture], _ piste: Piste) -> [String] {
        dits.compactMap {
            switch $0 {
            case .pisteMuette(piste, _): "muette"
            case .pisteRetablie(piste): "retablie"
            default: nil
            }
        }
    }

    private func silences(_ dits: [EvenementCapture], _ piste: Piste) -> [Double] {
        dits.compactMap { dit -> Double? in
            guard case .pisteMuette(piste, let silence) = dit else { return nil }
            return silence
        }
    }

    /// Un navigateur ou un lecteur en pause garde la sortie ouverte. Seul un appel tient aussi le micro.
    @Test func unLecteurSilencieuxNeDitRien() async throws {
        defer { essai.nettoyer() }
        mac.changer { [musique] in
            $0.cretes[.autres] = 0
            $0.usages = [
                musique, Usage(application: "systemsoundserverd", nom: nil, micro: false, sortie: true),
                Usage(application: "com.apple.CoreSpeech", nom: nil, micro: true, sortie: false),
            ]
        }
        let e = try await ouvrir()
        await mac.avancer(150, e)
        #expect(mac.actuel.ouvertures.count == 2)
        #expect(await finir(e) == [.autreSon(application: "Musique")])
    }

    @Test func unAppelMuetEstDitApresUneMinute() async throws {
        defer { essai.nettoyer() }
        mac.changer { $0.cretes[.autres] = 0 }
        let e = try await ouvrir()
        // Personne n'est en appel jusqu'ici : la minute part de maintenant.
        await mac.avancer(100, e)
        mac.changer { [appel] in $0.usages = [appel] }
        await mac.avancer(55, e)
        mac.changer { $0.cretes[.autres] = 0.2 }
        await mac.avancer(5, e)
        mac.changer { $0.cretes[.autres] = 0 }
        await mac.avancer(65, e)
        mac.changer { $0.cretes[.autres] = 0.2 }
        await mac.avancer(2, e)
        let dits = await finir(e), silences = silences(dits, .autres)
        #expect(alertes(dits, .autres) == ["muette", "retablie"])
        #expect(silences.count == 1 && (60...61).contains(silences[0]))
    }

    @Test func lAlerteSeRetireQuandLAppelFinit() async throws {
        defer { essai.nettoyer() }
        mac.changer { [appel] in $0.usages = [appel]; $0.cretes[.autres] = 0 }
        let e = try await ouvrir()
        await mac.avancer(70, e)
        mac.changer { $0.usages = [] }
        await mac.avancer(2, e)
        #expect(e.partage.etat.withLock { $0.autresMuets } == 0)
        await mac.avancer(100, e)
        // Un nouvel appel muet a de nouveau sa minute, puis son alerte.
        mac.changer { [appel] in $0.usages = [appel] }
        await mac.avancer(50, e)
        #expect(e.partage.etat.withLock { $0.autresMuets } > 45)
        await mac.avancer(15, e)
        #expect(alertes(await finir(e), .autres) == ["muette", "retablie", "muette"])
    }

    @Test func unMicroToujoursMuetApresUneRelanceEstRedit() async throws {
        defer { essai.nettoyer() }
        let mac = MaterielSimule()
        mac.changer { $0.cretes[.moi] = 0; $0.horloge = Horloge(son: 1000, reelle: 1000) }
        let e = try Enregistrement(essai.dossier, prise: 1, micro: nil, visio: nil, sonDuMac: true, mac)
        await e.surveiller()
        await mac.avancer(12, e)
        await e.relancer(.moi)
        #expect(mac.actuel.ouvertures.count { $0 == "moi interne" } == 2)
        await mac.avancer(8, e)
        await mac.avancer(4, e)
        let silences = silences(await finir(e), .moi)
        // La seconde alerte dit le silence entier, pas seulement celui qui suit la relance.
        #expect(silences.count == 2 && zip(silences, [10, 22]).allSatisfy { abs($0 - $1) < 0.6 })
    }

    // MARK: Autres sons, veille

    @Test func uneAutreApplicationEstNommeeUneFois() async throws {
        defer { essai.nettoyer() }
        mac.changer {
            $0.usages = [
                Usage(application: "com.google.Chrome", nom: "Google Chrome", micro: true, sortie: true),
                Usage(application: "com.google.Chrome.helper", nom: "Google Chrome Helper", micro: false, sortie: true),
                Usage(application: "com.spotify.client", nom: "Spotify", micro: false, sortie: true),
                Usage(application: "com.apple.Music", nom: "Musique", micro: false, sortie: false),
                Usage(application: "systemsoundserverd", nom: nil, micro: false, sortie: true),
            ]
        }
        let e = try await ouvrir(visio: "com.google.Chrome")
        await mac.avancer(5, e)
        #expect(await finir(e) == [.autreSon(application: "Spotify")])
    }

    private func veilles(_ dits: [EvenementCapture]) -> [(debut: Date, fin: Date)] {
        dits.compactMap { if case .veille(let debut, let fin) = $0 { (debut, fin) } else { nil } }
    }

    /// Le Mac s'endort, puis son horloge reprend. Rend l'instant où il s'est endormi, à quelques millisecondes près.
    private func dormir(_ secondes: Double) -> Date {
        mac.changer { $0.horloge?.reelle += secondes }
        return Date(timeIntervalSinceNow: -secondes)
    }

    private func memeInstant(_ a: Date, _ b: Date) -> Bool { abs(a.timeIntervalSince(b)) < 1 }

    /// L'horloge du son s'arrête pendant la veille : le fichier n'a pas de trou, l'événement dit l'heure.
    @Test func laVeilleEstDiteAuPremierSonQuiSuit() async throws {
        defer { essai.nettoyer() }
        let e = try await ouvrir()
        await mac.avancer(5, e)
        let endormi = dormir(300)
        mac.changer { $0.figes = [.moi, .autres] }
        // Le Mac se réveille un instant puis se rendort : une seule veille, du premier endormissement au retour du son.
        await mac.avancer(1, e)
        // Un vrai délai : l'événement donne l'heure du Mac, que l'horloge simulée ne fait pas avancer.
        try await Task.sleep(for: .seconds(2))
        _ = dormir(180)
        await mac.avancer(1, e)
        mac.changer { $0.figes = [] }
        let retour = Date()
        await mac.avancer(4, e)
        #expect(abs(await e.arreter() - 11) < 0.1)
        let dites = veilles(await e.evenements.tout)
        #expect(dites.count == 1 && dites.allSatisfy { memeInstant($0.debut, endormi) && memeInstant($0.fin, retour) })
    }

    /// Une veille courte puis une longue, avec du son entre les deux : chacune a son début et sa fin.
    @Test func deuxVeillesSepareesParDuSonSontDitesToutesLesDeux() async throws {
        defer { essai.nettoyer() }
        let e = try await ouvrir()
        var attendues: [(debut: Date, fin: Date)] = []
        for secondes in [120, Seuils.veilleFinale + 60] {
            await mac.avancer(5, e)
            attendues.append((dormir(secondes), Date()))
            await mac.avancer(1, e)
        }
        _ = await e.arreter()
        let dites = veilles(await e.evenements.tout)
        #expect(dites.count == 2)
        #expect(zip(dites, attendues).allSatisfy { memeInstant($0.debut, $1.debut) && memeInstant($0.fin, $1.fin) })
    }

    /// La personne arrête avant que le son ne revienne : la veille est dite quand même.
    @Test func arreterAuReveilDitAussiLaVeille() async throws {
        defer { essai.nettoyer() }
        let e = try await ouvrir()
        await mac.avancer(5, e)
        let endormi = dormir(900)
        mac.changer { $0.figes = [.moi, .autres] }
        await mac.avancer(1, e)
        _ = await e.arreter()
        let dites = veilles(await e.evenements.tout)
        #expect(dites.count == 1 && dites.allSatisfy { memeInstant($0.debut, endormi) })
    }

    // MARK: Niveaux

    /// Un appareil en retard ne retient pas l'autre : la durée annoncée peut dépasser de loin ce que contient sa piste.
    @Test func laDureeAnnonceeEstCelleDeLaPisteLaPlusLongue() async throws {
        defer { essai.nettoyer() }
        let e = try await ouvrir()
        await mac.avancer(3, e)
        mac.changer { $0.figes = [.autres] }
        await mac.avancer(1, e)
        let annoncee = e.partage.etat.withLock { $0.niveaux.duree }
        #expect(annoncee == FormatSon.duree(caf: essai.caf(.moi)) && annoncee - FormatSon.duree(caf: essai.caf(.autres)) > 0.9)
        _ = await e.arreter()
    }

    @Test func leNiveauDeChaquePiste() async throws {
        defer { essai.nettoyer() }
        mac.changer { $0.cretes = [.moi: 0.1, .autres: 0] }
        let e = try await ouvrir()
        await mac.avancer(5, e)
        let n = e.partage.etat.withLock { $0.niveaux }
        #expect(abs(n.moi - 2 / 3) < 0.02 && n.autres == 0)
        #expect(abs(n.duree - 5) < 0.1)
        #expect(niveau(1) == 1 && niveau(0.001) == 0 && niveau(0) == 0)
        _ = await e.arreter()
    }

    /// Une seule mesure pour les deux pistes : parler sur l'une suffit, un bruit bref ou un fond constant ne suffit pas.
    @Test(arguments: Piste.allCases) func leSilenceCompteDepuisLaDerniereParole(_ piste: Piste) async throws {
        defer { essai.nettoyer() }
        mac.changer { $0.cretes = [.moi: 0.002, .autres: 0] }
        let fond = mac.actuel.cretes[piste]
        let e = try await ouvrir()
        func silence() -> Double { e.partage.etat.withLock { $0.niveaux.silence } }
        func parler(_ fois: Int) async {
            for _ in 0..<fois {
                mac.changer { $0.cretes[piste] = 0.02 }
                await mac.avancer(0.75, e)
                mac.changer { $0.cretes[piste] = fond }
                await mac.avancer(0.25, e)
            }
        }
        await mac.avancer(70, e)
        await parler(1)
        #expect(silence() > 70)
        await parler(10)
        #expect(silence() < 2)
        await mac.avancer(30, e)
        #expect((30...32).contains(silence()))
        _ = await e.arreter()
    }
}
