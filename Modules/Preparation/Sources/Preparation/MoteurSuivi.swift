import Dispatch
import Noyau

/// Un moteur en marche, que l'on peut arrêter à coup sûr depuis le fil principal.
/// Annuler la tâche qui lit le flux ne suffit pas : entre deux messages, elle n'attend rien, et l'abandon du flux n'a lieu
/// qu'à sa prochaine lecture. Une réunion supprimée dans cet intervalle voyait son moteur écrire encore.
final class MoteurSuivi: Sendable {
    let messages: AsyncStream<MessageMoteur>
    private let lecture: Task<Void, Never>
    private let lu = DispatchSemaphore(value: 0)

    init(_ flux: AsyncStream<MessageMoteur>) {
        let (messages, suite) = AsyncStream<MessageMoteur>.makeStream()
        self.messages = messages
        // Hors du fil principal, et sans jamais l'attendre : `arreter` le retient.
        lecture = Task.detached(priority: .high) { [lu] in
            for await m in flux { suite.yield(m) }
            suite.finish()
            lu.signal()
        }
    }

    /// Au retour, le flux est abandonné, donc le programme a disparu. La borne ne sert que si macOS n'annonce jamais sa fin.
    func arreter() {
        lecture.cancel()
        _ = lu.wait(timeout: .now() + 2)
    }
}
