#!/bin/bash
# Refuse une application qui pourrait faire sortir une réunion de ce Mac.
# controler.sh <application> : sources, contenu, signature et droits, puis chaque programme compilé.
set -uo pipefail
. "$(dirname "$0")/commun.sh"
app=$(dossier "${1:-}") || exit 1

fautes=0
faute() { echo "REFUSÉ : $*" >&2; fautes=$((fautes + 1)); }

# --- Sources : tous les programmes livrés et leurs bibliothèques, FluidAudio compris. Seules les adresses citées dans ses
# commentaires sont permises : licences et articles.
# interdire <raison> <motif> <fichier permis ou rien> <dossier...>
interdire() {
  local raison=$1 motif=$2 permis=$3 trouve; shift 3
  trouve=$(grep -rnE --include='*.swift' --include='*.c' --include='*.h' --include='*.m' --include='*.cpp' "$motif" "$@")
  # 1 : rien trouvé. Au-delà, grep n'a pas pu lire : ce n'est pas un contrôle réussi.
  [ $? -le 1 ] || { faute "sources illisibles"; return; }
  if [ -n "$permis" ]; then trouve=$(grep -vF "/$permis:" <<<"$trouve"); fi
  if [ -n "$trouve" ]; then faute "$raison dans les sources :"; sed "s|$racine/||" <<<"$trouve" >&2; fi
}
sources=()
for d in "$racine"/Modules/*/Sources; do [ "$d" = "$racine/Modules/FluidAudio/Sources" ] || sources+=("$d"); done
toutes=("${sources[@]}" "$racine/Modules/FluidAudio/Sources")
mot='(^|[^A-Za-z0-9_.])'
interdire "accès au réseau" \
  "URLSession|URLRequest|URLConnection|NW(Connection|Listener|Browser|Endpoint)|CFSocket|CFStreamCreatePair|CFHTTP|WKWebView|WebView|AsyncImage|MCSession|NetService|getaddrinfo|import +([a-z]+ +)?(Network|WebKit|CFNetwork|MultipeerConnectivity)([^A-Za-z]|$)|$mot(socket|connect)\(" \
  '' "${toutes[@]}"
interdire "adresse en ligne" 'https?://|mailto:' Noyau/Sources/Doublures/Exemples.swift "${sources[@]}"
interdire "lien ou partage" "${mot}(Link|ShareLink|LSOpen[A-Za-z]*)\(|openURL|NSSharing|NSWorkspace[A-Za-z.]*\.open|NSWorkspace\.shared *([^. ]|$)|\.link([^A-Za-z]|$)" \
  Application/Sources/Reunions/GestesMac.swift "${toutes[@]}"
interdire "empreinte de voix écrite sur le disque" 'embeddingExportPath' '' "${toutes[@]}"
moteurs=()
for m in MoteurSon MoteurTexte Paroles Assemblage Redaction; do
  if [ -d "$racine/Modules/$m/Sources" ]; then moteurs+=("$racine/Modules/$m/Sources"); fi
done
interdire "lecture des notes privées par un moteur" '\.notes([^A-Za-z]|$)|notes\.txt' '' "${moteurs[@]}"

# --- Contenu
trouve=$(find "$app" \( -iname '*luxtts*' -o -iname '*NemoTextProcessing*' \))
if [ -n "$trouve" ]; then faute "composant sous une licence que nous n'acceptons pas : $trouve"; fi
for f in Licences.txt manifeste.json; do
  [ -s "$app/Contents/Resources/$f" ] || faute "$f manque"
done
for m in parakeet-v3 redaction; do
  if [ -d "$app/Contents/Resources/Modeles/$m" ] && [ ! -s "$app/Contents/Resources/Modeles/$m/LICENCE.txt" ]; then
    faute "la licence du modèle $m manque"
  fi
done

# Un profil manquant ou incohérent doit bloquer aussi bien la livraison que l’ouverture.
usage=$(plutil -extract VoicePlumeUsage raw "$app/Contents/Info.plist") || arreter "profil manquant"
verifier_profil "$usage" "$app/Contents/Resources"
if [ -d "$app/Contents/Resources/Modeles" ]; then
  verifier_modeles "$app/Contents/Resources/manifeste.json" "$app/Contents/Resources/Modeles"
fi
if jq -e '.redactions | length > 0' "$app/Contents/Resources/manifeste.json" >/dev/null; then
  [ -x "$app/Contents/MacOS/moteur-texte" ] || faute "moteur de rédaction manquant"
  [ -f "$app/Contents/Frameworks/llama.framework/llama" ] || faute "bibliothèque de rédaction manquante"
fi

# --- Signature
codesign --verify --strict --deep "$app" || faute "signature invalide"

# Écrits ici et pas lus dans Ressources/Droits : ajouter un droit là-bas ne suffit pas à le faire accepter.
droits_attendus() {
  case $1 in
    Reunions) echo app-sandbox device.audio-input files.user-selected.read-write ;;
    moteur-son) echo app-sandbox inherit ;;
    # Sans certificat, macOS refuse la bibliothèque llama au programme qui la charge.
    moteur-texte) echo app-sandbox cs.disable-library-validation inherit ;;
  esac
}

# Ce qui ouvre le réseau, sort un texte, lance un programme ou charge une bibliothèque.
fonctions='socket(pair)?|connectx?|bind|listen|accept|send(to|msg|msg_x)|getaddrinfo|gethostby[a-z0-9_]+|res_[a-z0-9_]+|nw_[a-z_]+|SSL[A-Z][A-Za-z]+|DNSService[A-Za-z]+|curl_[a-z_]+|xpc_connection_create[a-z_]*|system|popen|v?fork|exec[lv][a-zA-Z]*|posix_spawnp?|dlopen[a-z_]*|dlsym|NSAddImage|NSLinkModule|LSOpen[A-Za-z]+|OSA[A-Z][A-Za-z]+'
familles='CFNetwork(Proxies|Execute|Copy)|CFSocket|CFHTTP|CFHost|CFFTP|CFMessagePort|CFStreamCreatePair|CFURLConnection|CFBundleLoad|NSURLSession|NSURLConnection|NSURLDownload|NSNetService|NSXPCConnection|NSSharing|NSTask|NSAppleScript|NSUser[A-Za-z]*Task|WKWebView|MCSession|CKContainer|ShareLink|OpenURLAction|AsyncImage|7Network|7SwiftUI4LinkV'
releve() {
  grep -oE "^_($fonctions)(\\\$[A-Z0-9\$]+)?$|$familles" | sed -E 's/^_//; s/^7(Network)$/\1/; s/^7SwiftUI4LinkV$/Link/; s/\$.*//' | LC_ALL=C sort -u
}

controler_programme() {
  local f=$1 nom attendus signature symboles bibliotheques nouveaux droits rpath
  nom=$(basename "$f")
  attendus=$racine/Ressources/Symboles/$nom.txt
  [ -f "$attendus" ] || { faute "programme inattendu : ${f#"$app/"}"; return; }

  # Lu en entier d'abord : grep -q couperait codesign en pleine écriture, ce qui compterait comme un échec.
  signature=$(codesign -dv "$f" 2>&1)
  grep -qE 'flags=0x[0-9a-f]+\([a-z,]*runtime' <<<"$signature" || faute "$nom : signature sans protection renforcée"
  droits=$(codesign -d --entitlements - --xml "$f" 2>/dev/null)
  if [ -n "$droits" ]; then droits=$(plutil -convert json -o - - <<<"$droits" | jq -r 'to_entries | sort_by(.key)[] | if .value == true then .key else "\(.key)=\(.value)" end | ltrimstr("com.apple.security.")'); fi
  [ "$(echo $droits)" = "$(droits_attendus "$nom")" ] || faute "$nom : droits inattendus : $(echo $droits)"

  # -arch all : une bibliothèque peut contenir une version Intel que ce Mac ne montre pas.
  symboles=$(nm -arch all -u -j "$f" 2>/dev/null)
  [ -n "$symboles" ] || faute "$nom : symboles illisibles"
  nouveaux=$(LC_ALL=C comm -13 <(grep -v '^#' "$attendus" | LC_ALL=C sort) <(releve <<<"$symboles"))
  if [ -n "$nouveaux" ]; then faute "$nom : symboles absents de Ressources/Symboles/$nom.txt : $(echo $nouveaux)"; fi

  bibliotheques=$(otool -arch all -L "$f" | sed -nE 's/^\t(.*) \(compat.*/\1/p' | grep -vE '^(/usr/lib|/System/Library)/|^@rpath/llama\.framework/')
  if [ -n "$bibliotheques" ]; then faute "$nom : bibliothèque étrangère : $bibliotheques"; fi
  rpath=$(otool -arch all -l "$f" | sed -nE 's/^ +path (.*) \(offset [0-9]+\)$/\1/p' | grep -vxE '/usr/lib/swift|@executable_path/\.\./Frameworks')
  if [ -n "$rpath" ]; then faute "$nom : bibliothèques cherchées hors de l'application : $rpath"; fi
}

for nom in Reunions moteur-son; do
  [ -f "$app/Contents/MacOS/$nom" ] || faute "$nom manque"
done
while IFS= read -r f; do
  case $(file -b "$f") in *Mach-O* | *'script text executable'*) controler_programme "$f" ;; esac
done < <(find "$app" -type f)

[ $fautes -eq 0 ] || { echo "$fautes contrôle(s) en échec." >&2; exit 1; }
echo "Contrôles passés."
