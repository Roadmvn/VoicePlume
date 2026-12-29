import AVFoundation
import Foundation
import Noyau
import Simulation
import Testing

@testable import Capture

/// Une réunion dans un dossier temporaire.
struct Essai {
    let dossier: DossierReunion

    init(dans racine: URL = .temporaryDirectory) {
        dossier = DossierReunion(racine: racine.appending(path: "capture-tests-\(UUID().uuidString)"), id: UUID())
    }

    func nettoyer() { try? FileManager.default.removeItem(at: dossier.url.deletingLastPathComponent()) }
    func caf(_ piste: Piste, prise: Int = 1) -> URL { dossier.url(.son(piste, prise: prise)) }
    var fichiers: [String] { (try? FileManager.default.contentsOfDirectory(atPath: dossier.url(.son).path)) ?? [] }
}

/// Relit un fichier avec les outils du Mac, comme le fera la préparation.
func lire(_ url: URL) throws -> [Float] {
    let f = try AVAudioFile(forReading: url)
    let tampon = try #require(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 65_536))
    var tout: [Float] = []
    while f.framePosition < f.length {
        try f.read(into: tampon)
        tout += UnsafeBufferPointer(start: tampon.floatChannelData![0], count: Int(tampon.frameLength))
    }
    return tout
}

/// Hauteur du son d'après ses passages par zéro.
func hauteur(_ son: ArraySlice<Float>) -> Double {
    var montees = 0
    for (a, b) in zip(son, son.dropFirst()) where a < 0 && b >= 0 { montees += 1 }
    return Double(montees) * Double(FormatSon.cadence) / Double(son.count)
}

func placePrise(_ url: URL) -> Int {
    var s = stat()
    return stat(url.path, &s) == 0 ? Int(s.st_blocks) * 512 : 0
}

/// Une seconde de son à partir d'un instant.
func seconde(_ son: [Float], _ debut: Double) -> ArraySlice<Float> {
    son[Int(debut * Double(FormatSon.cadence))...].prefix(FormatSon.cadence)
}

extension AsyncStream where Element: Sendable {
    /// Tout ce qui a été dit, une fois le flux terminé.
    var tout: [Element] {
        get async {
            var tous: [Element] = []
            for await e in self { tous.append(e) }
            return tous
        }
    }
}

extension Enregistrement {
    /// Un passage de chaque voie, dans l'ordre du démarrage.
    func surveiller() async {
        await moi.surveiller()
        await autres.surveiller()
    }
}

extension MaterielSimule {
    /// Fait passer le temps sans attendre : chaque quart de seconde, le son arrive puis l'écriture passe.
    func avancer(_ secondes: Double, _ e: Enregistrement) async {
        for quart in 1...Int(secondes * 4) {
            livrer(0.25)
            await e.ecrivain.ecrire()
            if quart % 4 == 0 { await e.surveiller() }
        }
    }
}

/// Attend qu'une condition devienne vraie. Le délai ne sert qu'à ne pas bloquer la suite en cas d'échec.
func attendre(_ secondes: Double = 20, _ condition: () -> Bool) async throws {
    let fin = Date(timeIntervalSinceNow: secondes)
    while !condition() {
        try #require(Date() < fin, "condition jamais remplie")
        try await Task.sleep(for: .milliseconds(20))
    }
}

/// Lance un programme et attend sa fin.
@discardableResult func lancer(_ programme: String, _ arguments: [String]) async throws -> Int32 {
    let p = Process()
    p.executableURL = URL(filePath: programme)
    p.arguments = arguments
    (p.standardOutput, p.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
    let (fin, suite) = AsyncStream<Void>.makeStream()
    p.terminationHandler = { _ in suite.finish() }
    try p.run()
    for await _ in fin {}
    return p.terminationStatus
}
