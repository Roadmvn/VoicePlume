#!/bin/bash
# Contrôle les profils avant une compilation. Fixtures synthétiques isolées, aucune application ouverte.
set -euo pipefail
. "$(dirname "$0")/commun.sh"
travail=$(mktemp -d)
trap 'rm -rf "$travail"' EXIT
regles="$travail/conformite.json"
notice="$travail/Notice.txt"

attendre_refus() {
  if ("$@") >"$travail/sortie" 2>&1; then arreter "un cas invalide a été accepté"; fi
  grep -q '^ARRÊT' "$travail/sortie" || arreter "échec de l’outil de contrôle"
}

verifier_profil essai "$travail"
verifier_profil personnel "$travail"
attendre_refus verifier_profil inconnu "$travail"
attendre_refus verifier_profil organisation "$travail"
printf 'Exemple de notice\n' > "$notice"
attendre_refus verifier_profil personnel "$travail"
attendre_refus verifier_profil organisation "$travail"
cp "$racine/Ressources/conformite-a-remplir.json" "$regles"
attendre_refus verifier_profil essai "$travail"
attendre_refus verifier_profil organisation "$travail"
informations='{"version":"1","responsable":"Exemple","contact":"Contact de test","notice":"https://example.invalid/notice","joursTranscription":7,"joursReunion":30}'
printf '%s\n' "$informations" > "$regles"
verifier_profil organisation "$travail"
attendre_refus verifier_profil personnel "$travail"
jq '.joursReunion=4' <<<"$informations" > "$regles"
attendre_refus verifier_profil organisation "$travail"
jq '.notice="pas une adresse"' <<<"$informations" > "$regles"
attendre_refus verifier_profil organisation "$travail"
printf '%s\n' "$informations" > "$regles"
printf '\xff\n' > "$notice"
attendre_refus verifier_profil organisation "$travail"
printf '\0\n' > "$notice"
attendre_refus verifier_profil organisation "$travail"
printf ' \n\t' > "$notice"
attendre_refus verifier_profil organisation "$travail"
attendre_refus "$racine/Outils/construire.sh" --construction "$travail/travail" --conformite "$travail" --personnel
attendre_refus "$racine/Outils/construire.sh" --construction "$travail/travail" --personnel --conformite "$travail"
[ ! -e "$travail/travail/VoicePlume.app" ] || arreter "construction inattendue"
echo "3 profils acceptés et 14 cas invalides refusés."
