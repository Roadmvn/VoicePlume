# À charger par les autres scripts.
racine=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
construction=$racine/.construction

arreter() { echo "ARRÊT : $*" >&2; exit 1; }

# Vrai dossier, chemin complet : swift et codesign ne sont pas toujours lancés depuis le même endroit.
dossier() { [ -d "$1" ] || arreter "dossier introuvable : $1"; (cd "$1" && pwd); }

# poser_modeles <manifeste> <source> <cible> : les seuls fichiers du manifeste, empreintes contrôlées, avec leurs licences.
poser_modeles() {
  local chemin licence
  verifier_modeles "$1" "$2"
  while IFS= read -r chemin; do
    mkdir -p "$3/$(dirname "$chemin")"
    # -c : même place sur le disque tant que rien ne change, au lieu de 3 Go recopiés.
    cp -c "$2/$chemin" "$3/$chemin"
  done < <(jq -r '.fichiers[].chemin' "$1")
  for licence in "$racine"/Ressources/LicencesModeles/*/LICENCE.txt; do
    chemin=$3/$(basename "$(dirname "$licence")")
    if [ -d "$chemin" ]; then cp "$licence" "$chemin/"; fi
  done
}

# Même lecture Swift à la construction et dans l’application. Les versions locales n’embarquent aucune notice d’entreprise.
verifier_profil() {
  local usage=$1 dossier=$2 f
  case $usage in
    essai|personnel)
      for f in "$dossier"/{conformite.json,Notice.txt}; do
        [ ! -e "$f" ] && [ ! -L "$f" ] || arreter "ressource d’organisation dans le profil $usage"
      done
      ;;
    organisation)
      for f in "$dossier"/{conformite.json,Notice.txt}; do
        [ -f "$f" ] && [ -s "$f" ] && [ ! -L "$f" ] || arreter "notice ou règles absentes, vides ou liées"
        iconv -f UTF-8 -t UTF-8 "$f" >/dev/null 2>&1 || arreter "notice et règles à enregistrer en UTF-8"
      done
      jq -se 'length == 1' "$dossier/conformite.json" >/dev/null || arreter "un seul objet JSON est attendu"
      {
        cat "$racine/Modules/Noyau/Sources/Noyau/ProfilLivraison.swift"
        cat <<'SWIFT'
let racine = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
guard let regles = try? Data(contentsOf: racine.appending(path: "conformite.json")),
    let notice = try? Data(contentsOf: racine.appending(path: "Notice.txt")),
    ProfilLivraison.lire("organisation", regles: regles, notice: notice) != nil
else { exit(1) }
SWIFT
      } | swift - "$dossier" || arreter "notice, adresse HTTPS ou règles de conservation invalides"
      ;;
    *) arreter "profil de livraison absent ou inconnu" ;;
  esac
}

verifier_modeles() {
  local manifeste=$1 dossier=$2
  jq -er '.fichiers[] | "\(.sha256)  \(.chemin)"' "$manifeste" | (cd "$dossier" && shasum -a 256 -c --quiet) >&2 \
    || arreter "les modèles de $dossier ne sont pas ceux du manifeste"
}
