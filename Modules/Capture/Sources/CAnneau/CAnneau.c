#include "CAnneau.h"
#include <mach/mach_time.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <unistd.h>

#define BLOCS 8192u

struct Anneau {
    float *son;
    uint32_t capacite;
    Bloc blocs[BLOCS];
    _Atomic uint64_t sonEcrit, sonLu, blocEcrit, blocLu, perdues, recues;
};
struct Prise {
    Anneau *anneau;
    uint32_t cadence;
    bool dernierTampon;
    _Atomic bool ouverte;
    _Atomic int dedans;
};

Anneau *anneau_creer(uint32_t trames) {
    Anneau *a = calloc(1, sizeof(Anneau));
    if (!a) return NULL;
    a->son = calloc(trames, sizeof(float));
    a->capacite = trames;
    if (!a->son) { free(a); return NULL; }
    return a;
}

void anneau_liberer(Anneau *a) {
    free(a->son);
    free(a);
}

bool anneau_voir(Anneau *a, Bloc *bloc) {
    uint64_t lu = atomic_load_explicit(&a->blocLu, memory_order_relaxed);
    if (lu == atomic_load_explicit(&a->blocEcrit, memory_order_acquire)) return false;
    *bloc = a->blocs[lu % BLOCS];
    return true;
}

void anneau_prendre(Anneau *a, float *destination) {
    uint64_t lu = atomic_load_explicit(&a->blocLu, memory_order_relaxed);
    uint64_t debut = atomic_load_explicit(&a->sonLu, memory_order_relaxed);
    uint32_t n = a->blocs[lu % BLOCS].trames;
    for (uint32_t i = 0; i < n; i++) destination[i] = a->son[(debut + i) % a->capacite];
    atomic_store_explicit(&a->sonLu, debut + n, memory_order_release);
    atomic_store_explicit(&a->blocLu, lu + 1, memory_order_release);
}

uint64_t anneau_perdues(Anneau *a) { return atomic_load(&a->perdues); }
uint64_t anneau_recues(Anneau *a) { return atomic_load(&a->recues); }

Prise *prise_creer(Anneau *a, uint32_t cadence, bool dernierTampon) {
    Prise *p = calloc(1, sizeof(Prise));
    if (!p) return NULL;
    p->anneau = a;
    p->cadence = cadence;
    p->dernierTampon = dernierTampon;
    atomic_store(&p->ouverte, true);
    return p;
}

bool prise_fermer(Prise *p) {
    atomic_store(&p->ouverte, false);
    for (int i = 0; i < 200 && atomic_load(&p->dedans) > 0; i++) usleep(1000);
    return atomic_load(&p->dedans) == 0;
}

// Lit un compteur du processeur, sans verrou ni appel au noyau : l'en-tête d'Apple ne le dit pas au compilateur.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wfunction-effects"
static uint64_t maintenant_en_tops(void) __attribute__((nonblocking)) { return mach_absolute_time(); }
#pragma clang diagnostic pop

static void deposer(Prise *p, const AudioBuffer *tampon, const AudioTimeStamp *heure) __attribute__((nonblocking)) {
    Anneau *a = p->anneau;
    uint32_t voies = tampon->mNumberChannels;
    if (!tampon->mData || voies == 0) return;
    uint32_t trames = tampon->mDataByteSize / (uint32_t)(sizeof(float) * voies);
    if (trames == 0) return;
    uint64_t ecrit = atomic_load_explicit(&a->sonEcrit, memory_order_relaxed);
    uint64_t bloc = atomic_load_explicit(&a->blocEcrit, memory_order_relaxed);
    atomic_fetch_add_explicit(&a->recues, trames, memory_order_relaxed);
    if (ecrit + trames - atomic_load_explicit(&a->sonLu, memory_order_acquire) > a->capacite ||
        bloc - atomic_load_explicit(&a->blocLu, memory_order_acquire) >= BLOCS) {
        atomic_fetch_add_explicit(&a->perdues, trames, memory_order_relaxed);
        return;
    }
    const float *source = tampon->mData;
    // Stéréo : moyenne. Au-delà (micros d'un Mac en appel) : première voie seule,
    // une moyenne des capsules déformerait la voix.
    for (uint32_t i = 0; i < trames; i++) {
        float v = voies == 2 ? 0.5f * (source[2 * i] + source[2 * i + 1]) : source[(uint64_t)i * voies];
        a->son[(ecrit + i) % a->capacite] = v;
    }
    a->blocs[bloc % BLOCS] = (Bloc){
        .heure = heure && (heure->mFlags & kAudioTimeStampHostTimeValid) ? heure->mHostTime : maintenant_en_tops(),
        .trames = trames, .cadence = p->cadence };
    atomic_store_explicit(&a->sonEcrit, ecrit + trames, memory_order_release);
    atomic_store_explicit(&a->blocEcrit, bloc + 1, memory_order_release);
}

OSStatus prise_rappel(AudioObjectID appareil, const AudioTimeStamp *maintenant,
                      const AudioBufferList *entree, const AudioTimeStamp *heureEntree,
                      AudioBufferList *sortie, const AudioTimeStamp *heureSortie,
                      void *prise) __attribute__((nonblocking)) {
    Prise *p = prise;
    if (!p) return noErr;
    // L'ordre compte : s'annoncer avant de regarder si la prise est ouverte, sinon prise_fermer peut rendre la main trop tôt.
    atomic_fetch_add(&p->dedans, 1);
    if (atomic_load(&p->ouverte) && entree && entree->mNumberBuffers > 0)
        deposer(p, &entree->mBuffers[p->dernierTampon ? entree->mNumberBuffers - 1 : 0], heureEntree);
    atomic_fetch_sub(&p->dedans, 1);
    return noErr;
}
