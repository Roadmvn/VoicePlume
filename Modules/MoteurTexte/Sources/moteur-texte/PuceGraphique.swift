import llama
import Noyau

/// La première ouverture de la puce graphique fait traduire par macOS tous les calculs de llama.cpp, puis il garde le résultat.
/// Mesuré sur M4 : 12 à 27 s la première fois, 0,15 s ensuite. Fait ici, le premier compte rendu ne les attend pas.
func preparerLaPuceGraphique() throws {
    // Le journal de llama.cpp part sur la sortie d'erreur, que d'autres programmes peuvent lire.
    llama_log_set({ _, _, _ in }, nil)
    llama_backend_init()
    defer { llama_backend_free() }
    guard let puce = ggml_backend_init_by_type(GGML_BACKEND_DEVICE_TYPE_GPU, nil) else { throw ErreurReunions.moteur(.interne) }
    ggml_backend_free(puce)
}
