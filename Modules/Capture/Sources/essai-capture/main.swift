import Capture
import Foundation
import Noyau

// ATTENTION : ouvre le micro et le son du Mac, et affiche les demandes de macOS. À lancer seulement devant l'écran, depuis une
// application dont l'Info.plist contient NSMicrophoneUsageDescription et NSAudioCaptureUsageDescription.
guard CommandLine.arguments.count == 3, let secondes = Int(CommandLine.arguments[2]), secondes > 0 else {
    print("Usage : essai-capture <dossier> <secondes>")
    exit(2)
}
setvbuf(stdout, nil, _IOLBF, 0)
let dossier = DossierReunion(URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory))

func decibels(_ crete: Float) -> String { crete > 0 ? String(format: "%.0f dB", 20 * log10(crete)) : "silence total" }

func processeur() -> Double {
    var u = rusage()
    getrusage(RUSAGE_SELF, &u)
    return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
}

func memoire() -> Double {
    var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let code = withUnsafeMutablePointer(to: &i) { p in
        p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) }
    }
    return code == KERN_SUCCESS ? Double(i.phys_footprint) / 1_048_576 : 0
}

let enregistreur = EnregistreurMac()
do {
    let evenements = try await enregistreur.demarrer(dans: dossier, prise: 1, micro: nil, visio: nil, sonDuMac: true)
    let journal = Task { for await e in evenements { print("\(Date().formatted(date: .omitted, time: .standard)) \(e)") } }
    let depart = processeur()
    for _ in 0..<secondes {
        try await Task.sleep(for: .seconds(1))
        let n = enregistreur.niveaux
        print(String(format: "%.1f s, micro %.2f, son du Mac %.2f, sans parole depuis %.0f s", n.duree, n.moi, n.autres, n.silence))
    }
    print(String(format: "Processeur %.1f %%, mémoire %.0f Mo", 100 * (processeur() - depart) / Double(secondes), memoire()))
    print(String(format: "Durée %.2f s", await enregistreur.arreter()))
    await journal.value
    for piste in Piste.allCases {
        let caf = dossier.url(.son(piste, prise: 1))
        let sons = try Data(contentsOf: caf, options: .alwaysMapped).dropFirst(FormatSon.enTete.count).withUnsafeBytes { octets in
            (0..<octets.count / 4).map { octets.loadUnaligned(fromByteOffset: 4 * $0, as: Float.self) }
        }
        let zeros = sons.isEmpty ? 0 : 100 * sons.count { $0 == 0 } / sons.count
        print(String(format: "%@ : %.2f s", piste.rawValue, FormatSon.duree(caf: caf)) + ", crête \(decibels(sons.map(abs).max() ?? 0)), \(zeros) % de zéros")
    }
} catch {
    print("Échec : \(error)")
    exit(1)
}
