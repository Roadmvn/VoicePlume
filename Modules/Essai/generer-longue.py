#!/usr/bin/env python3
"""Fabrique le son d'une longue réunion d'essai, par parties de dix minutes.

Usage : python3 Modules/Essai/generer-longue.py longue <dossier hors du projet>

Essais/generer.py garde toute la réunion en mémoire : deux heures demanderaient plusieurs Go.
Écrit <dossier>/<scénario>/ : moi.wav, autres.wav et verite.json, soit 500 Mo pour deux heures.
"""

import json
import shutil
import sys
import tempfile
import wave
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Essais"))
import generer  # noqa: E402

PAR_PARTIE = 80  # prises de parole
PISTES = ("moi", "autres")


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    nom = generer.nom_scenario(sys.argv[1])
    scenario = json.loads((generer.SCENARIOS / f"{nom}.json").read_text(encoding="utf-8"))
    if scenario["id"] != nom:
        raise SystemExit("Le nom du scénario et son fichier doivent correspondre.")
    generer.valider(scenario)
    dossier = Path(sys.argv[2]).resolve() / scenario["id"]
    dossier.mkdir(parents=True)
    sorties = {p: wave.open(str(dossier / f"{p}.wav"), "wb") for p in PISTES}
    for f in sorties.values():
        f.setparams((1, 2, generer.HZ, 0, "NONE", ""))

    toutes, repliques, decalage = scenario["repliques"], [], 0.0
    with tempfile.TemporaryDirectory() as tmp:
        generer.SONS = Path(tmp)
        for debut in range(0, len(toutes), PAR_PARTIE):
            morceau = [{k: v for k, v in r.items() if k != "ref"} for r in toutes[debut:debut + PAR_PARTIE]]
            nom = f"{scenario['id']}-{debut // PAR_PARTIE + 1}"
            generer.generer({**scenario, "id": nom, "repliques": morceau, **{liste: [] for liste in generer.LISTES}})
            partie = json.loads((Path(tmp) / nom / "verite.json").read_text(encoding="utf-8"))
            for r in partie["repliques"]:
                repliques.append({**r, "n": r["n"] + debut, "debut": round(r["debut"] + decalage, 3),
                                  "fin": round(r["fin"] + decalage, 3)})
            for p, sortie in sorties.items():
                sortie.writeframes(generer.lire_wav(Path(tmp) / nom / f"{p}.wav").tobytes())
            decalage = sorties["moi"].getnframes() / generer.HZ
            shutil.rmtree(Path(tmp) / nom)
    for f in sorties.values():
        f.close()

    rangs = {r["ref"]: n for n, r in enumerate(toutes, 1) if "ref" in r}
    verite = {**{c: scenario[c] for c in ("id", "titre", "entreprise", "date", "micro")}, "duree": round(decalage, 3),
              "participants": [{c: p[c] for c in ("nom", "piste", "voix")} for p in scenario["participants"]],
              "repliques": repliques,
              **{liste: [{**e, "preuves": sorted(rangs[p] for p in e["preuves"])} for e in scenario[liste]]
                 for liste in generer.LISTES}}
    (dossier / "verite.json").write_text(json.dumps(verite, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"{scenario['id']} : {int(decalage) // 60} min, {len(repliques)} prises de parole, dans {dossier}")


if __name__ == "__main__":
    main()
