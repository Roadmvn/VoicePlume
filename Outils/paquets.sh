#!/bin/bash
# Fabrique modeles.pkg, à installer une fois, et application.pkg, à installer à chaque version. N'installe rien.
# paquets.sh [--modeles <dossier>] [--construction <dossier>]
set -euo pipefail
. "$(dirname "$0")/commun.sh"

modeles="$HOME/Library/Application Support/Reunions/Modeles"
while [ $# -gt 0 ]; do
  case $1 in
    --modeles) modeles=${2:?}; shift 2 ;;
    --construction) construction=${2:?}; shift 2 ;;
    *) arreter "option inconnue : $1" ;;
  esac
done
modeles=$(dossier "$modeles")
app=$(dossier "$construction")/VoicePlume.app
[ -d "$app" ] || arreter "lancer d'abord construire.sh"
[ ! -e "$app/Contents/Resources/Modeles" ] || arreter "application construite avec --modeles : la refaire sans cette option"
"$racine/Outils/controler.sh" "$app"

lire() { plutil -extract "$1" raw "$app/Contents/Info.plist"; }
identifiant=$(lire CFBundleIdentifier)
travail=$construction/paquets
# Un paquet d'une version d'avant ne doit pas passer pour le nouveau si la suite échoue.
rm -rf "$travail" "$construction"/{application,modeles}.pkg
mkdir -p "$travail/application" "$travail/modeles"
trap 'rm -rf "$travail"' EXIT

cp -cR "$app" "$travail/application/"
# Les modèles attendus sont ceux de cette application, pas ceux du dossier.
poser_modeles "$app/Contents/Resources/manifeste.json" "$modeles" "$travail/modeles"
# Installés au nom du système : sans ces droits, la personne ne pourrait pas les ouvrir.
chmod -R u=rwX,go=rX "$travail"
# Sans ce réglage, l'installateur remplace une copie trouvée ailleurs sur le Mac au lieu de poser l'application dans Applications.
pkgbuild --analyze --root "$travail/application" "$travail/application.plist" >/dev/null
plutil -replace 0.BundleIsRelocatable -bool NO "$travail/application.plist"
pkgbuild --root "$travail/application" --component-plist "$travail/application.plist" \
  --identifier "$identifiant" --version "$(lire CFBundleVersion)" --min-os-version "$(lire LSMinimumSystemVersion)" \
  --install-location /Applications "$construction/application.pkg"

pkgbuild --root "$travail/modeles" --identifier "$identifiant.modeles" --version "$(date +%Y.%m.%d)" \
  --min-os-version "$(lire LSMinimumSystemVersion)" --ownership recommended \
  --install-location "/Library/Application Support/Reunions/Modeles" "$construction/modeles.pkg"
