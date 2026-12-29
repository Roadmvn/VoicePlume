#!/bin/bash
# Écrit Ressources/manifeste.json : les fichiers de modèles attendus, leur taille et leur empreinte.
# À relancer quand un modèle change, puis à relire : l'application n'acceptera que ces fichiers.
# manifeste.sh <dossier des modèles>
set -euo pipefail
. "$(dirname "$0")/commun.sh"

source=$(dossier "${1:-}")
transcription=parakeet-v3
voix=voix
redaction=redaction/Qwen3.5-4B-Q4_K_M.gguf

cd "$source"
for f in "$transcription" "$voix" "$redaction"; do
  [ -n "$(find -L "$f" -type f 2>/dev/null)" ] || arreter "$source/$f manque ou est vide"
done
# LICENCE.txt est ajouté à l'assemblage : aucun moteur ne le lit.
fichiers=$(find -L "$transcription" "$voix" "$redaction" -type f ! -name .DS_Store ! -name LICENCE.txt | LC_ALL=C sort |
  while IFS= read -r f; do
    printf '%s\t%s\t%s\n' "$f" "$(stat -L -f %z "$f")" "$(shasum -a 256 < "$f" | cut -d' ' -f1)"
  done)
# La version suit le contenu : un modèle changé fait refaire la préparation, une simple relance non.
version=$(shasum -a 256 <<<"$fichiers" | cut -c1-12)
json=$(jq -Rn --arg version "$version" --arg transcription "$transcription" --arg voix "$voix" --arg redaction "$redaction" '{
  $version, $transcription, $voix,
  redactions: [{chemin: $redaction, macMinimumGo: 8, contexte: 16384, memoireMo: 4200, questions: false}],
  fichiers: [inputs | split("\t") | {chemin: .[0], octets: (.[1] | tonumber), sha256: .[2]}]
}' <<<"$fichiers")
printf '%s\n' "$json" > "$racine/Ressources/manifeste.json"
jq -r '"\(.fichiers | length) fichiers, \(.fichiers | map(.octets) | add / 1e6 | floor) Mo, version \(.version)"' <<<"$json"
