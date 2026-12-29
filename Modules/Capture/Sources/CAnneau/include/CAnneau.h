#ifndef CANNEAU_H
#define CANNEAU_H
#include <CoreAudio/CoreAudio.h>
#include <stdbool.h>
#include <stdint.h>
#pragma clang assume_nonnull begin

/// File d'attente mono : un seul producteur (le rappel audio), un seul lecteur (l'écriture).
typedef struct Anneau Anneau;
/// Ce que CoreAudio garde en mémoire pour un appareil ouvert. Jamais libéré :
/// un rappel en retard peut encore arriver après la fermeture.
typedef struct Prise Prise;

typedef struct {
    uint64_t heure;    // heure matérielle de la première trame (mach_absolute_time)
    uint32_t trames;
    uint32_t cadence;  // fréquence annoncée à l'ouverture
} Bloc;

Anneau *_Nullable anneau_creer(uint32_t trames);
/// Seulement quand toutes les prises de cet anneau sont fermées.
void anneau_liberer(Anneau *a);
/// Taille du prochain bloc, faux si rien n'attend.
bool anneau_voir(Anneau *a, Bloc *bloc);
void anneau_prendre(Anneau *a, float *destination);
/// Trames arrivées depuis la création, et trames refusées parce que l'écriture avait trop de retard.
uint64_t anneau_recues(Anneau *a);
uint64_t anneau_perdues(Anneau *a);

/// dernierTampon : vrai pour le son du Mac (toujours en dernier), faux pour le micro.
Prise *_Nullable prise_creer(Anneau *a, uint32_t cadence, bool dernierTampon);
/// Après un retour vrai, plus aucun rappel de cette prise ne touche à l'anneau. N'appelle pas CoreAudio.
/// Faux si un rappel n'est pas sorti en 0,2 s.
bool prise_fermer(Prise *p);
OSStatus prise_rappel(AudioObjectID appareil, const AudioTimeStamp *maintenant,
                      const AudioBufferList *entree, const AudioTimeStamp *heureEntree,
                      AudioBufferList *sortie, const AudioTimeStamp *heureSortie,
                      void *_Nullable prise) __attribute__((nonblocking));
#pragma clang assume_nonnull end
#endif
