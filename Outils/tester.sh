#!/bin/bash
# Lance les tests des lots, sans Xcode. Sans nom de lot : tous ceux qui ont des tests.
# tester.sh [--construction <dossier>] [Lot...]
set -uo pipefail
. "$(dirname "$0")/commun.sh"

if [ "${1:-}" = --construction ]; then
  mkdir -p "${2:?}"
  construction=$(dossier "$2") || exit 1
  shift 2
fi
lots=("$@")
if [ $# -eq 0 ]; then
  for d in "$racine"/Modules/*/Tests; do lots+=("$(basename "$(dirname "$d")")"); done
fi

O=/Library/Developer/CommandLineTools/Library/Developer
journal=$(mktemp)
trap 'rm -f "$journal"' EXIT
bilan='' echecs=0
for lot in "${lots[@]}"; do
  echo "--- $lot"
  swift test -j 1 --disable-index-store -Xswiftc -gnone -Xswiftc -module-cache-path -Xswiftc "$construction/cache-modules" --package-path "$racine/Modules/$lot" --scratch-path "$construction/$lot" \
    -Xswiftc -F$O/Frameworks -Xlinker -F$O/Frameworks \
    -Xlinker -rpath -Xlinker $O/Frameworks -Xlinker -rpath -Xlinker $O/usr/lib 2>&1 | tee "$journal"
  codes=("${PIPESTATUS[@]}")
  # swift test peut réussir sans rien exécuter : seule cette ligne prouve que des tests ont tourné.
  nombre=$(sed -nE 's/.*Test run with ([1-9][0-9]*) tests? .*passed.*/\1/p' "$journal")
  if [ "${codes[0]}" -eq 0 ] && [ "${codes[1]}" -eq 0 ] && [ -n "$nombre" ] && [ -d "$construction/$lot/debug/${lot}PackageTests.xctest" ]; then
    bilan+="$lot : réussi, $nombre test(s)"$'\n'
  else
    echecs=$((echecs + 1))
    if grep -qE 'Test run with [1-9]|error:' "$journal"; then bilan+="$lot : ÉCHEC"$'\n'; else bilan+="$lot : ÉCHEC, aucun test n'a tourné"$'\n'; fi
  fi
done
printf -- '--- Bilan\n%s' "$bilan"
[ $echecs -eq 0 ]
