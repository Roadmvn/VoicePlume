#!/bin/bash
# Pose essai et les deux moteurs dans un dossier, signés pour tourner hors de l'application.
# Avec le droit inherit de l'application, un moteur lancé en dehors d'elle s'arrête aussitôt.
# preparer.sh [--construction <dossier>] [--deja-construits] [--sans-redaction] <dossier des programmes>
#   --construction    comme dans Outils/construire.sh, .construction par défaut
#   --deja-construits reprend les programmes de ce dossier sans les reconstruire
#   --sans-redaction  sans moteur-texte : la chaîne s'arrête à la transcription
set -euo pipefail
. "$(dirname "$0")/../../Outils/commun.sh"

construire=oui redaction=oui cible=''
while [ $# -gt 0 ]; do
  case $1 in
    --construction) mkdir -p "${2:?}"; construction=$(dossier "$2"); shift 2 ;;
    --deja-construits) construire=non; shift ;;
    --sans-redaction) redaction=non; shift ;;
    -*) arreter "option inconnue : $1" ;;
    *) cible=$1; shift ;;
  esac
done
[ -n "$cible" ] || arreter "dossier des programmes manquant"
mkdir -p "$cible"

# poser <module> <programme> [droits]
poser() {
  local sorties=$construction/$1/release
  if [ $construire = oui ]; then
    swift build -j 1 --disable-index-store -Xswiftc -gnone -Xswiftc -module-cache-path -Xswiftc "$construction/cache-modules" \
      -c release --package-path "$racine/Modules/$1" --scratch-path "$construction/$1" --product "$2"
  fi
  if [ "$2" = moteur-texte ]; then
    rm -rf "$cible/llama.framework"
    cp -R "$sorties/llama.framework" "$cible/"
    codesign --force --sign - --options runtime "$cible/llama.framework"
  fi
  cp "$sorties/$2" "$cible/"
  codesign --force --sign - --options runtime ${3:+--entitlements "$3"} "$cible/$2"
}
poser Essai essai
poser MoteurSon moteur-son
if [ $redaction = oui ]; then
  # Les droits de l'application, moins ceux du bac à sable.
  droits=$(mktemp)
  trap 'rm -f "$droits"' EXIT
  jq 'del(.["com.apple.security.app-sandbox"], .["com.apple.security.inherit"])' \
    <(plutil -convert json -o - "$racine/Ressources/Droits/moteur-texte.plist") | plutil -convert xml1 -o "$droits" -
  poser MoteurTexte moteur-texte "$droits"
else
  rm -f "$cible/moteur-texte"
fi
echo "Programmes prêts : $cible"
