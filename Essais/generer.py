#!/usr/bin/env python3
"""Fabrique de fausses réunions en français, avec leur vérité connue.

Usage : python3 generer.py [courte equipe echo]

Lit scenarios/<id>.json et recrée sons/<id>/ de zéro : moi.wav (micro),
autres.wav (son du Mac), melange.wav, verite.json et transcription.txt.
Format des scénarios : une réplique peut porter "ref" (cité par "preuves")
et "pause", en secondes avant de parler (négative : elle coupe la précédente).
La première personne au micro est le propriétaire du Mac. Une personne loin du Mac
porte "niveau_db", négatif. "hauteur" change une voix du Mac en une autre personne : 1.12 plus aiguë.
"resonance_s" du micro : temps que met la pièce à se taire.
"""

import array
import json
import math
import random
import re
import shutil
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

ICI = Path(__file__).resolve().parent
SCENARIOS = ICI / "scenarios"
SONS = ICI / "sons"
FFMPEG = shutil.which("ffmpeg") or str(Path.home() / ".local/bin/ffmpeg")

HZ = 16000
TRAME = HZ // 100  # 10 ms
MARGE = 4 * TRAME  # son gardé autour de la voix pour ne pas couper les consonnes
NIVEAU_VOIX_DB = -20.0
MURS_DB = -3.0  # ce que les murs renvoient, comparé à la voix d'une personne près du Mac
VENTILATION = 0.9  # bruit surtout grave
CRETE_MAX = 10 ** (-1 / 20) * 32767
PAUSE_MIN, PAUSE_MAX = 0.3, 0.9
MOTS_PAR_MINUTE = 145
SILENCE_MAX = 1.5
LISTES = ("decisions", "taches", "questions_ouvertes", "idees_rejetees", "pieges")


def db(valeur):
    return 20 * math.log10(max(valeur, 1e-9) / 32768)


def lineaire(decibels):
    return 10 ** (decibels / 20)


def rms(sons):
    return math.sqrt(sum(s * s for s in sons) / len(sons)) if len(sons) else 0.0


def borner(valeur):
    return max(-32768, min(32767, round(valeur)))


def trames_actives(sons):
    """Numéros des trames de 10 ms où l'on entend la voix."""
    niveaux = [rms(sons[i:i + TRAME]) for i in range(0, len(sons) - TRAME + 1, TRAME)]
    seuil = max(niveaux, default=0) * lineaire(-40)
    return [i for i, n in enumerate(niveaux) if n > seuil > 0]


def lire_wav(chemin):
    with wave.open(str(chemin)) as f:
        if (f.getframerate(), f.getnchannels(), f.getsampwidth()) != (HZ, 1, 2):
            raise SystemExit(f"{chemin} : format inattendu")
        return array.array("h", f.readframes(f.getnframes()))


def ecrire_wav(chemin, sons):
    with wave.open(str(chemin), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(HZ)
        f.writeframes(sons.tobytes())


def nom_scenario(nom):
    if not isinstance(nom, str) or not re.fullmatch(r"[a-z0-9][a-z0-9_-]*", nom):
        raise SystemExit("Identifiant de scénario incorrect.")
    return nom


def destination(nom):
    dossier = SONS / nom_scenario(nom)
    attendus = {"moi.wav", "autres.wav", "melange.wav", "verite.json", "transcription.txt"}
    if SONS.is_symlink() or dossier.is_symlink() or (dossier.exists() and (
            not dossier.is_dir() or any(
                p.is_symlink() or not p.is_file() or p.name not in attendus for p in dossier.iterdir()
            ))):
        raise SystemExit(f"Dossier de sortie inattendu, conservé sans modification - {dossier}")
    return dossier


def valider(scenario):
    nom_scenario(scenario["id"])
    qui = {p["id"]: p for p in scenario["participants"]}
    if "moi" not in [p["piste"] for p in qui.values()]:
        raise SystemExit(f"{scenario['id']} : il faut quelqu'un sur la piste moi")
    inconnus = {r["qui"] for r in scenario["repliques"]} - set(qui)
    refs = [r["ref"] for r in scenario["repliques"] if "ref" in r]
    cites = {p for nom in LISTES for e in scenario[nom] for p in e["preuves"]}
    noms = {p["nom"] for p in qui.values()} | {None}
    responsables = {t["responsable"] for t in scenario["taches"]}
    if inconnus or len(refs) != len(set(refs)) or cites != set(refs) or responsables - noms:
        raise SystemExit(
            f"{scenario['id']} : scénario incohérent (participants {inconnus}, "
            f"repères {cites ^ set(refs)}, responsables {responsables - noms})"
        )


def dire(texte, voix, dossier, hauteur=1):
    """Une réplique : voix seule, au niveau voulu, avec MARGE de part et d'autre."""
    brut, converti = dossier / "brut.aiff", dossier / "converti.wav"
    subprocess.run(
        ["say", "-v", voix, "-r", str(MOTS_PAR_MINUTE), "-o", str(brut), texte],
        check=True,
    )
    changer = f"aresample={HZ},asetrate={round(HZ * hauteur)},atempo={1 / hauteur}"
    subprocess.run(
        [FFMPEG, "-v", "error", "-y", "-i", str(brut), *(["-af", changer] if hauteur != 1 else []),
         "-ar", str(HZ), "-ac", "1", "-c:a", "pcm_s16le", str(converti)],
        check=True,
    )
    sons = lire_wav(converti)
    actives = trames_actives(sons)
    if not actives:
        raise SystemExit(f"say n'a rien produit avec la voix {voix} pour : {texte}")
    voix_seule = array.array("h")
    for i in actives:
        voix_seule.extend(sons[i * TRAME:(i + 1) * TRAME])
    gain = lineaire(NIVEAU_VOIX_DB) * 32768 / rms(voix_seule)
    gain = min(gain, CRETE_MAX / max(abs(s) for s in sons))
    debut, fin = actives[0] * TRAME, (actives[-1] + 1) * TRAME
    vide = array.array("h", bytes(2 * MARGE))
    entoure = vide + sons + vide
    return array.array("h", (borner(s * gain) for s in entoure[debut:fin + 2 * MARGE]))


def ajouter(piste, sons, position, gain=1.0):
    for i, s in enumerate(sons, position):
        if 0 <= i < len(piste):
            piste[i] = borner(piste[i] + s * gain)


def resonner(sons, duree, niveau_db, hasard, dossier):
    """La même voix dans une pièce, sans changer son volume. Les murs renvoient autant de son partout :
    plus la personne est loin, plus ils couvrent sa voix."""
    murs = [hasard.gauss(0, 1) * 10 ** (-3 * i / (duree * HZ)) for i in range(round(duree * HZ))]
    part = lineaire(MURS_DB - niveau_db) / math.sqrt(sum(m * m for m in murs))
    piece = [1.0] + [part * m for m in murs]
    volume = math.sqrt(sum(p * p for p in piece))
    reponse, sec, sorti = dossier / "piece.raw", dossier / "sec.wav", dossier / "piece.wav"
    reponse.write_bytes(array.array("f", (p / volume for p in piece)).tobytes())
    ecrire_wav(sec, sons)
    subprocess.run(
        [FFMPEG, "-v", "error", "-y", "-i", str(sec), "-f", "f32le", "-ar", str(HZ), "-ac", "1", "-i", str(reponse),
         "-filter_complex", "afir=gtype=none:irnorm=-1", "-c:a", "pcm_s16le", str(sorti)],
        check=True,
    )
    return lire_wav(sorti)


def ajouter_bruit(piste, niveau_db, hasard, grave=0.0):
    ecart, bruit = lineaire(niveau_db) * 32768 * math.sqrt(1 - grave ** 2), 0.0
    for i, s in enumerate(piste):
        bruit = grave * bruit + hasard.gauss(0, ecart)
        piste[i] = borner(s + bruit)


def controler(nom, repliques, pistes, niveaux):
    """Refuse une réunion dont le son ne correspond pas à la vérité annoncée."""
    erreurs = []
    for r in repliques:
        a, b = round(r["debut"] * HZ), round(r["fin"] * HZ)
        extrait = pistes[r["piste"]][a:b]
        if not -27 < db(rms(extrait)) - niveaux[r["qui"]] < -15:
            erreurs.append(f"réplique {r['n']} : volume {db(rms(extrait)):.1f} dB")
        debit = len(r["texte"]) / (r["fin"] - r["debut"])
        if not 6 < debit < 25:
            erreurs.append(f"réplique {r['n']} : {debit:.1f} caractères par seconde")
    fin = 0.0
    silence = 0.0
    for r in repliques:
        silence = max(silence, r["debut"] - fin)
        fin = max(fin, r["fin"])
    silence = max(silence, len(pistes["moi"]) / HZ - fin)
    if silence > SILENCE_MAX:
        erreurs.append(f"silence de {silence:.2f} s")
    for piste, sons in pistes.items():
        crete = max(abs(s) for s in sons)
        if crete >= 32767:
            erreurs.append(f"{piste} : son saturé")
    if erreurs:
        raise SystemExit(f"{nom} : " + " ; ".join(erreurs))
    return silence


def horodatage(secondes):
    return f"{int(secondes) // 60:02d}:{int(secondes) % 60:02d}"


def generer(scenario):
    nom = nom_scenario(scenario["id"])
    dossier = destination(nom)
    qui = {p["id"]: p for p in scenario["participants"]}
    hasard = random.Random(nom)  # même scénario, mêmes sons
    clips, repliques, numeros = [], [], {}
    fin_precedente = 0.0
    micro = scenario["micro"]
    resonance = micro.get("resonance_s")

    with tempfile.TemporaryDirectory() as tmp:
        for n, r in enumerate(scenario["repliques"], 1):
            personne = qui[r["qui"]]
            sons = dire(r["texte"], personne["voix"], Path(tmp), personne.get("hauteur", 1))
            pause = r.get("pause", round(hasard.uniform(PAUSE_MIN, PAUSE_MAX), 2))
            position = max(0, round((fin_precedente + pause) * HZ) - MARGE)
            debut = (position + MARGE) / HZ
            fin = (position + len(sons) - MARGE) / HZ
            fin_precedente = max(fin_precedente, fin)
            clips.append((r["qui"], position, sons))
            if "ref" in r:
                numeros[r["ref"]] = n
            repliques.append({"n": n, "qui": personne["nom"], "piste": personne["piste"],
                              "debut": round(debut, 3), "fin": round(fin, 3),
                              "texte": r["texte"]})

        longueur = round((fin_precedente + 0.5) * HZ)
        pistes = {p: array.array("h", bytes(2 * longueur)) for p in ("moi", "autres")}
        for p in qui.values():
            seule, niveau = array.array("h", bytes(2 * longueur)), p.get("niveau_db", 0)
            for parle, position, sons in clips:
                if parle == p["id"]:
                    ajouter(seule, sons, position)
            if resonance and p["piste"] == "moi":
                seule = resonner(seule, resonance, niveau, hasard, Path(tmp))
            ajouter(pistes[p["piste"]], seule, 0, lineaire(niveau))
        if micro["echo_db"] is not None:
            echo = resonner(pistes["autres"], resonance, 0, hasard, Path(tmp)) if resonance else pistes["autres"]
            ajouter(pistes["moi"], echo, round(micro["echo_retard_ms"] * HZ / 1000), lineaire(micro["echo_db"]))
    ajouter_bruit(pistes["moi"], micro["bruit_db"], hasard, VENTILATION if resonance else 0.0)
    somme = [a + b for a, b in zip(pistes["moi"], pistes["autres"])]
    gain = min(1.0, CRETE_MAX / max(abs(s) for s in somme))
    pistes["melange"] = array.array("h", (borner(s * gain) for s in somme))

    silence = controler(nom, repliques, pistes, {p["nom"]: p.get("niveau_db", 0) for p in qui.values()})

    def resoudre(elements):
        return [{**e, "preuves": sorted(numeros[p] for p in e["preuves"])} for e in elements]

    verite = {
        "id": nom,
        "titre": scenario["titre"],
        "entreprise": scenario["entreprise"],
        "date": scenario["date"],
        "duree": round(longueur / HZ, 3),
        "micro": micro,
        "participants": [{c: p[c] for c in ("nom", "piste", "voix", "hauteur", "niveau_db") if c in p}
                         for p in scenario["participants"]],
        "repliques": repliques,
        **{liste: resoudre(scenario[liste]) for liste in LISTES},
    }
    lignes = [f"{scenario['titre']} ({scenario['entreprise']}, {scenario['date']})",
              "Participants : " + ", ".join(p["nom"] for p in scenario["participants"]), ""]
    lignes += [f"[{horodatage(r['debut'])}] {r['qui']} : {r['texte']}" for r in repliques]

    # Générer les cinq fichiers en entier avant de toucher à l'exemple existant.
    SONS.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=SONS) as tmp:
        travail = Path(tmp)
        for piste, sons in pistes.items():
            ecrire_wav(travail / f"{piste}.wav", sons)
        (travail / "verite.json").write_text(
            json.dumps(verite, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        (travail / "transcription.txt").write_text("\n".join(lignes) + "\n", encoding="utf-8")
        dossier = destination(nom)
        dossier.mkdir(exist_ok=True)
        for f in travail.iterdir():
            f.replace(dossier / f.name)
    print(f"{nom} : {horodatage(longueur / HZ)}, {len(repliques)} répliques, "
          f"silence le plus long {silence:.2f} s")


def main():
    disponibles = {p.stem: p for p in sorted(SCENARIOS.glob("*.json"))}
    demandes = sys.argv[1:] or list(disponibles)
    if set(demandes) - set(disponibles):
        raise SystemExit("Scénarios disponibles : " + ", ".join(disponibles))
    scenarios = [json.loads(disponibles[d].read_text(encoding="utf-8")) for d in demandes]
    for demande, scenario in zip(demandes, scenarios):
        if nom_scenario(scenario["id"]) != demande:
            raise SystemExit("Le nom du scénario et son fichier doivent correspondre.")
        valider(scenario)
        destination(demande)
    for scenario in scenarios:
        generer(scenario)


if __name__ == "__main__":
    main()
