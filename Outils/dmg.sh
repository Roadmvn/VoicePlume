#!/bin/bash
# Prépare le téléchargement public à partir de la construction autonome personnelle.
set -euo pipefail
. "$(dirname "$0")/commun.sh"
cd "$racine"
app=$construction/VoicePlume.app
info=$app/Contents/Info.plist
[ "$(plutil -extract VoicePlumeUsage raw "$info")" = personnel ] || arreter "profil personnel requis"
[ -d "$app/Contents/Resources/Modeles" ] || arreter "reconstruire avec --modeles"
cmp "$racine/Ressources/manifeste.json" "$app/Contents/Resources/manifeste.json"
"$racine/Outils/controler.sh" "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$info")
travail=$(mktemp -d "$construction/dmg.XXXXXX")
montage=$travail/disque
monte=non
nettoyer() {
  if [ "$monte" = oui ]; then hdiutil detach "$montage" || return 1; fi
  rm -rf "$travail"
}
trap nettoyer EXIT

nom="Installer VoicePlume.app"
contenu=$travail/volume/$nom/Contents
ressources=$contenu/Resources
mkdir -p "$ressources" "$contenu/MacOS" "$montage" "$travail/essai"
cp Ressources/AppIcon.icns "$ressources/"
cp LICENSE "$travail/volume/Licence.txt"

# Conserver la signature de l’app complète. Seul le fichier de 2,74 Go sera remis
# en place à l’installation, après vérification de son empreinte.
python3 -B - "$info" "$contenu" <<'PY'
import json, plistlib, sys
from pathlib import Path
sys.path.insert(0, "Outils")
from preparer import adresse
app = plistlib.loads(Path(sys.argv[1]).read_bytes())
cible = Path(sys.argv[2])
info = {k: app[k] for k in ("CFBundleVersion", "CFBundleShortVersionString", "CFBundleIconFile",
                             "LSMinimumSystemVersion", "CFBundleDevelopmentRegion", "CFBundlePackageType")}
info.update(CFBundleIdentifier="local.reunions.installation", CFBundleName="Installer VoicePlume",
            CFBundleExecutable="Installer", LSUIElement=False)
(cible / "Info.plist").write_bytes(plistlib.dumps(info))
manifeste = json.loads(Path("Ressources/manifeste.json").read_bytes())
[modele] = manifeste["redactions"]
[fichier] = [f for f in manifeste["fichiers"] if f["chemin"] == modele["chemin"]]
chemin = Path(fichier["chemin"])
if chemin.parent != Path("redaction") or chemin.suffix != ".gguf":
    raise SystemExit("Modèle de rédaction inattendu")
config = dict(source=adresse(str(chemin)), fichier=chemin.name, octets=fichier["octets"], sha256=fichier["sha256"])
(cible / "Resources/modele.json").write_text(json.dumps(config))
PY
modele=$(jq -er .fichier "$ressources/modele.json")
exclu=VoicePlume.app/Contents/Resources/Modeles/redaction/$modele
[ -s "$construction/$exclu" ] || arreter "modèle de rédaction absent"
(cd "$construction" && /usr/bin/zip -0 -q -r -y "$ressources/VoicePlume.zip" VoicePlume.app -x "$exclu")
compiler() {
  xcrun swiftc -O -swift-version 6 -parse-as-library -target arm64-apple-macosx15.0 \
    Outils/Installation/Installation.swift "Outils/Installation/$1.swift" -o "$2"
}
compiler Fenetre "$contenu/MacOS/Installer"
compiler Essai "$travail/tester"
codesign --force --sign - --options runtime "$travail/volume/$nom"
image=$travail/VoicePlume.dmg
hdiutil create -volname VoicePlume -srcfolder "$travail/volume" -fs HFS+ -format UDZO "$image"
[ "$(stat -f %z "$image")" -lt 2147483648 ] || arreter "DMG trop gros pour GitHub Releases"
hdiutil verify "$image"
hdiutil attach -nobrowse -readonly -mountpoint "$montage" "$image"
monte=oui
codesign --verify --strict --deep "$montage/$nom"
"$travail/tester" "$montage/$nom/Contents/Resources" "$travail/essai"
copie=$travail/essai/VoicePlume.app
[ -d "$copie/Contents/Resources/Modeles" ] || arreter "modèles absents de l’installation"
cmp "$info" "$copie/Contents/Info.plist"
"$racine/Outils/controler.sh" "$copie"
hdiutil detach "$montage"
monte=non

sortie=$construction/livraison
mkdir -p "$sortie"
mv "$image" "$sortie/VoicePlume.dmg"
cd "$sortie"
shasum -a 256 VoicePlume.dmg > VoicePlume.dmg.sha256
cat > Installation.md <<EOF
**[Télécharger VoicePlume $version pour Mac](https://github.com/Roadmvn/VoicePlume/releases/download/v$version/VoicePlume.dmg)**

Mac à puce Apple, macOS 15 ou ultérieur. Prévoyez 5 Go libres.

1. Ouvrez le DMG puis **Installer VoicePlume**.
2. Choisissez un dossier. L’installation télécharge le modèle Qwen (2,74 Go) depuis Hugging Face et vérifie son empreinte. Une copie existante est conservée.
3. Ouvrez VoicePlume depuis le Finder. Vous pouvez éjecter le disque. Les réunions sont traitées hors ligne.

Version personnelle avec signature locale, sans notarisation Apple. macOS peut bloquer son ouverture.
L’empreinte SHA-256 du DMG est fournie avec le téléchargement.
EOF
