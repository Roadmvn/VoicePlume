#!/usr/bin/env python3
"""Teste la transcription et les changements de voix sur cinq dialogues fictifs, sans micro."""

import argparse
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile
import wave

RACINE = Path(__file__).resolve().parents[1]
DEBUT = ("Je propose que nous préparions la prochaine réunion ensemble. "
         "Est ce que tu peux réserver la grande salle pour vendredi matin ?")
FIN = ("Très bien. Je vais prévenir les collègues cet après-midi "
       "et ajouter la nouvelle adresse sur le calendrier de notre équipe.")
CINQ = "Oui, je réserve la salle."
CAS = [
    ("témoin", "Thomas", CINQ),
    ("deux", "Amélie", "Oui, merci."),
    ("cinq", "Amélie", CINQ),
    ("dix", "Amélie", "Oui, je réserve la salle et je confirme cet après-midi."),
    ("vingt-huit", "Amélie", CINQ + " Je vais également demander à mes collègues si nous pouvons "
     "avoir un tableau blanc, des chaises et quelques bouteilles pour tout le groupe."),
]
# CAF mono en virgule flottante, comme les prises de son de l'application.
ENTETE = struct.pack(">4sHH4sqd4sIIIII4sqI", b"caff", 1, 0, b"desc", 32, 16000, b"lpcm", 3, 4, 1, 1, 32, b"data", -1, 0)
PAUSE = bytes(4 * 8000)


def synthetiser(dossier, voix, texte):
    source = dossier / "voix.aiff"
    source.unlink(missing_ok=True)
    subprocess.run(["say", "-v", voix, "-r", "143", "-o", source, texte], check=True, timeout=30)
    return subprocess.check_output(["ffmpeg", "-v", "error", "-i", source, "-ac", "1", "-ar", "16000",
                                    "-f", "f32le", "pipe:1"], timeout=30)


def lire(fichier):
    return json.loads(fichier.read_bytes())


def traitement(moteur, modeles, dossier, operation):
    parametres = {"_0": {"url": dossier.as_uri() + "/"}}
    if operation == "separer":
        parametres["vocabulaire"] = []
    appel = {"modeles": modeles.as_uri() + "/", "manifeste": lire(RACINE / "Ressources/manifeste.json"),
             "demande": {operation: parametres}}
    env = {k: os.environ[k] for k in ("HOME", "CFFIXED_USER_HOME", "TMPDIR") if k in os.environ}
    # Le moteur surveille la fermeture de l'entrée standard pour détecter si l'application quitte.
    with (dossier / "journal").open("wb") as sortie, subprocess.Popen(
            [moteur], env=env, stdin=subprocess.PIPE, stdout=sortie, stderr=subprocess.STDOUT) as p:
        try:
            p.stdin.write(json.dumps(appel).encode() + b"\n")
            p.stdin.flush()
            code = p.wait(timeout=180)
        finally:
            if p.poll() is None:
                p.kill()
                p.wait()
    bilan = (dossier / "journal").read_text(errors="replace").strip().splitlines()
    if code or not bilan or '"fini"' not in bilan[-1]:
        raise RuntimeError(f"{operation} a échoué ({code}). {bilan[-1:]}")


def mots(texte):
    # Le modèle peut écrire « Est-ce » avec ou sans tiret.
    return re.findall(r"\w+", texte.casefold())


def extrait_lisible(dossier, intervalle):
    if not intervalle:
        return False
    debut, fin = intervalle["debut"], intervalle["fin"]
    fichier = dossier / "voix/extraits" / f"moi-{int(debut * 1000)}-{int(fin * 1000)}.wav"
    try:
        with wave.open(str(fichier), "rb") as wav:
            if (wav.getnchannels(), wav.getsampwidth(), wav.getframerate()) != (1, 2, 16000):
                return False
            n = wav.getnframes()
            if n == 0 or abs(n - (fin - debut) * 16000) > 2:
                return False
            son = wav.readframes(n)
            return len(son) == n * 2 and any(son)
    except (OSError, EOFError, wave.Error):
        return False


def verifier(dossier, meme_personne, reponse):
    phrases = [r for r in lire(dossier / "transcription.json")["repliques"] if not r.get("echo")]
    voix = [r["voix"] for r in phrases]
    tours = []
    for r in phrases:
        if not tours or tours[-1][0] != r["voix"]:
            tours.append((r["voix"], []))
        tours[-1][1].extend(mots(r["texte"]))
    attendus = [mots(DEBUT), mots(reponse), mots(FIN)]
    if meme_personne:
        attendus = [sum(attendus, [])]
    extraits = lire(dossier / "voix/separation.json")["micro"][0]["extraits"]
    paroles = [t[1] for t in tours]
    auteurs = len(tours) == len(attendus) and len(set(voix)) == (1 if meme_personne else 2)
    auteurs = auteurs and min(voix) > 0 and voix[0] == voix[-1]
    audio = bool(voix) and all(extrait_lisible(dossier, extraits.get(str(i))) for i in set(voix))
    texte = sum(paroles, []) == sum(attendus, [])
    print(f"voix {voix}, texte {'identique' if texte else 'différent'}, "
          f"répartition {'conforme' if auteurs and paroles == attendus else 'à vérifier'}, "
          f"extraits {'lisibles' if audio else 'manquants ou illisibles'}", flush=True)
    if not texte:
        print("Texte reconnu", " ".join(r["texte"] for r in phrases))
    return auteurs and paroles == attendus and audio


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--moteur", type=Path, required=True, help="moteur-son de Modules/Essai/preparer.sh")
    parser.add_argument("--modeles", type=Path, required=True, help="dossier des modèles locaux")
    args = parser.parse_args()
    moteur, modeles = args.moteur.resolve(), args.modeles.resolve()
    if not moteur.is_file() or moteur.name != "moteur-son" or any(p.endswith(".app") for p in moteur.parts):
        parser.error("Indiquez le moteur autonome compilé par Modules/Essai/preparer.sh.")
    droits = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", moteur], capture_output=True)
    if droits.returncode or b"com.apple.security.inherit" in droits.stdout:
        parser.error("La signature doit permettre un lancement hors de l’application.")
    if not modeles.is_dir() or not all(shutil.which(x) for x in ("say", "ffmpeg")):
        parser.error("Vérifiez les modèles locaux et la présence de say et ffmpeg.")
    with tempfile.TemporaryDirectory(prefix="reponses-") as temporaire:
        racine = Path(temporaire).resolve()
        avant = PAUSE + synthetiser(racine, "Thomas", DEBUT) + PAUSE
        apres = PAUSE + synthetiser(racine, "Thomas", FIN) + bytes(4 * 9600)
        conformes = 0
        for nom, voix, texte in CAS:
            dossier = racine / nom
            (dossier / "son").mkdir(parents=True)
            print(nom, end=" - ", flush=True)
            son = avant + synthetiser(racine, voix, texte) + apres
            (dossier / "son/1-moi.caf").write_bytes(ENTETE + son)
            for etape in ("transcrire", "separer"):
                traitement(moteur, modeles, dossier, etape)
            conformes += verifier(dossier, voix == "Thomas", texte)
    print(f"{conformes}/{len(CAS)} cas conformes.")
    return int(conformes != len(CAS))


if __name__ == "__main__":
    raise SystemExit(main())
