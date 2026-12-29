#!/bin/bash
# Construit, assemble, signe et contrôle VoicePlume.app, sans Xcode.
# construire.sh [--modeles <dossier>] [--personnel | --conformite <dossier>] [--sans-redaction] [--construction <dossier>]
#   --modeles         met les modèles dans l'application. Sans cette option, elle les cherche là où modeles.pkg les pose.
#   --conformite      dossier validé par la conformité : conformite.json et Notice.txt.
#   --personnel       réunions personnelles sur ce Mac, avec accord à chaque prise.
#                     Sans choix de profil, seuls les essais fictifs sont prévus.
#   --sans-redaction  application qui s'arrête à la transcription.
#   --construction    dossier de travail et de sortie, .construction par défaut.
set -euo pipefail
. "$(dirname "$0")/commun.sh"

modeles='' conformite='' redaction=oui usage=essai
while [ $# -gt 0 ]; do
  case $1 in
    --modeles) modeles=$(dossier "${2:-}"); shift 2 ;;
    --conformite|--personnel)
      [ "$usage" = essai ] || arreter "choisir un seul profil de livraison"
      if [ "$1" = --personnel ]; then
        usage=personnel; shift
      else
        usage=organisation; conformite=$(dossier "${2:-}"); shift 2
      fi ;;
    --sans-redaction) redaction=non; shift ;;
    --construction) mkdir -p "${2:?}"; construction=$(dossier "$2"); shift 2 ;;
    *) arreter "option inconnue : $1" ;;
  esac
done

R=$racine/Ressources
if [ "$usage" = organisation ]; then verifier_profil "$usage" "$conformite"; fi

# Conserver la version précédente tant que la nouvelle n’a pas passé ses contrôles.
mkdir -p "$construction"
finale=$construction/VoicePlume.app
[ ! -L "$finale" ] || arreter "destination liée, choisir un dossier de construction distinct"
if [ -e "$finale" ]; then
  [ "$(plutil -extract CFBundleIdentifier raw "$finale/Contents/Info.plist")" = local.reunions ] ||
    arreter "la destination ne contient pas une ancienne construction de VoicePlume"
fi
if [ "$redaction" = oui ]; then
  python3 -B "$racine/Outils/preparer.py" --llama --verifier ||
    arreter "préparer la bibliothèque avec python3 Outils/preparer.py --llama"
fi
encours=$(mktemp -d "$construction/assemblage.XXXXXX")
app=$encours/VoicePlume.app
# Si le déplacement final échoue, remettre l’ancienne version avant de nettoyer.
nettoyer_assemblage() {
  if [ -e "$encours/precedente" ] && [ ! -e "$finale" ]; then
    mv "$encours/precedente" "$finale" || { echo "Copie précédente conservée dans $encours" >&2; return 1; }
  fi
  rm -rf "$encours"
}
trap nettoyer_assemblage EXIT
mkdir -p "$app/Contents/"{MacOS,Resources}

programmes=()
# ajouter <module> <programme>
ajouter() {
  local options=(-c release --package-path "$racine/Modules/$1" --scratch-path "$construction/$1") chemin
  swift build -j 1 --disable-index-store -Xswiftc -gnone -Xswiftc -module-cache-path -Xswiftc "$construction/cache-modules" \
    "${options[@]}" --product "$2"
  sorties=$(swift build "${options[@]}" --show-bin-path)
  cp "$sorties/$2" "$app/Contents/MacOS/"
  programmes+=("$app/Contents/MacOS/$2")
  # Une bibliothèque ne doit venir que de macOS ou de l'application, jamais d'un dossier du Mac qui a construit.
  otool -l "$app/Contents/MacOS/$2" | sed -nE 's/^ +path (.*) \(offset [0-9]+\)$/\1/p' | while IFS= read -r chemin; do
    case $chemin in
      /usr/lib/swift | @executable_path/../Frameworks) ;;
      *) install_name_tool -delete_rpath "$chemin" "$app/Contents/MacOS/$2" ;;
    esac
  done
  # Retire aussi les chemins du Mac qui a construit, donc le nom de son propriétaire.
  strip -S -x "$app/Contents/MacOS/$2"
}
ajouter MoteurSon moteur-son
if [ $redaction = oui ]; then
  ajouter MoteurTexte moteur-texte
  mkdir "$app/Contents/Frameworks"
  cp -R "$sorties/llama.framework" "$app/Contents/Frameworks/"
fi
ajouter Application Reunions

cp "$R/Info.plist" "$app/Contents/"
plutil -replace VoicePlumeUsage -string "$usage" "$app/Contents/Info.plist"
cp "$R/AppIcon.icns" "$R/Licences.txt" "$app/Contents/Resources/"
manifeste=$app/Contents/Resources/manifeste.json
if [ $redaction = oui ]; then
  cp "$R/manifeste.json" "$manifeste"
else
  jq '.redactions = [] | .fichiers |= map(select(.chemin | startswith("redaction/") | not))' "$R/manifeste.json" > "$manifeste"
fi
if [ -n "$conformite" ]; then
  cp "$conformite"/{conformite.json,Notice.txt} "$app/Contents/Resources/"
fi
if [ -n "$modeles" ]; then poser_modeles "$manifeste" "$modeles" "$app/Contents/Resources/Modeles"; fi

# De l'intérieur vers l'extérieur : chaque signature couvre celles d'avant.
signer() { codesign --force --sign - --options runtime "$@"; }
# La signature refuse les attributs que le Finder et la synchronisation du Bureau ajoutent.
xattr -cr "$app"
if [ $redaction = oui ]; then signer "$app/Contents/Frameworks/llama.framework"; fi
for programme in "${programmes[@]}"; do
  signer --entitlements "$R/Droits/$(basename "$programme").plist" "$programme"
done
signer --entitlements "$R/Droits/Reunions.plist" "$app"

"$racine/Outils/controler.sh" "$app"
if [ -e "$finale" ]; then mv "$finale" "$encours/precedente"; fi
mv "$app" "$finale"
case $usage in
  essai) echo "Version d’essai pour des réunions fictives uniquement." ;;
  personnel) echo "Usage personnel sur ce Mac, avec accord à chaque prise." ;;
  organisation) echo "Profil de l’organisation avec notice et durées de conservation." ;;
esac
echo "Application prête : $finale"
