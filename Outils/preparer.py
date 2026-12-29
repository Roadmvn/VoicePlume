#!/usr/bin/env python3
"""Récupération explicite des dépendances publiques. Ce programme ne fait pas partie de l’application."""
import argparse
import hashlib
import json
import os
import plistlib
import subprocess
import tempfile
from pathlib import Path

RACINE = Path(__file__).resolve().parents[1]
LLAMA = RACINE / "Modules/MoteurTexte/Briques/llama.xcframework"
MAC = "macos-arm64_x86_64"
LLAMA_URL = "https://github.com/ggml-org/llama.cpp/releases/download/b13721/llama-b13721-xcframework.zip"
LLAMA_ZIP = "3028175c92adbabddf5838077d7ae15b2b970dbab0a6e6fc2aead3c74c92a4cf"
LLAMA_MAC = "62b5f84532c525af8a2fa07765d308520597513a6fe257c8469eba3a5b7e6423"
# Les révisions ci-dessous correspondent aux fichiers inscrits dans Ressources/manifeste.json.
SOURCES = {
    "parakeet-v3": ("FluidInference/parakeet-tdt-0.6b-v3-coreml", "7dd20fe6b1797d35f5e3307e8b1732d9a178edfe"),
    "voix": ("FluidInference/speaker-diarization-coreml", "7eab74f3463c736418d0eb10296261ae581146c9"),
    "silero": ("FluidInference/silero-vad-coreml", "b419383c55c110e2c9271fa6ee0ea83d03c70d96"),
    "redaction": ("unsloth/Qwen3.5-4B-GGUF", "e87f176479d0855a907a41277aca2f8ee7a09523"),
}


def verifier(fichier, empreinte):
    if not fichier.is_file() or fichier.is_symlink():
        raise SystemExit(f"Fichier absent ou lié - {fichier}")
    h = hashlib.sha256()
    with fichier.open("rb") as flux:
        for bloc in iter(lambda: flux.read(1024 * 1024), b""):
            h.update(bloc)
    if h.hexdigest() != empreinte:
        raise SystemExit(f"Empreinte inattendue - {fichier}. Aucun fichier existant remplacé.")


def telecharger(url, destination):
    subprocess.run(["curl", "--disable", "--fail", "--location", "--silent", "--show-error",
                    "--proto", "=https", "--proto-redir", "=https", "--connect-timeout", "20",
                    "--retry", "2", "--output", str(destination), url], check=True)


def verifier_llama(cible):
    dossier = cible / MAC / "llama.framework"
    verifier(dossier / "Versions/A/llama", LLAMA_MAC)
    for nom in ("Headers/llama.h", "Modules/module.modulemap", "Resources/Info.plist", "llama"):
        chemin = dossier / nom
        if not chemin.is_file() or not chemin.resolve().is_relative_to(dossier.resolve()):
            raise SystemExit(f"Bibliothèque incomplète - {chemin}")
    with (cible / "Info.plist").open("rb") as f:
        if not any(x["LibraryIdentifier"] == MAC for x in plistlib.load(f)["AvailableLibraries"]):
            raise SystemExit("Bibliothèque sans version macOS.")


def llama(archive=None, lecture=False):
    if LLAMA.exists() or lecture:
        verifier_llama(LLAMA)
        print("llama.cpp b13721 pour macOS vérifié.")
        return
    LLAMA.parent.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(dir=LLAMA.parent) as tmp:
        travail = Path(tmp)
        if archive is None:
            print("Téléchargement de llama.cpp b13721 pour macOS…", flush=True)
            archive = travail / "llama.zip"
            telecharger(LLAMA_URL, archive)
        verifier(archive, LLAMA_ZIP)
        base = "build-apple/llama.xcframework"
        subprocess.run(["unzip", "-q", str(archive.resolve()), f"{base}/Info.plist",
                        f"{base}/{MAC}/llama.framework/*", "-d", str(travail)], check=True)
        fichier = travail / base / "Info.plist"
        info = plistlib.loads(fichier.read_bytes())
        mac = next(x for x in info["AvailableLibraries"] if x["LibraryIdentifier"] == MAC)
        mac.pop("DebugSymbolsPath", None)
        info["AvailableLibraries"] = [mac]
        fichier.write_bytes(plistlib.dumps(info))
        verifier_llama(travail / base)
        (travail / base).rename(LLAMA)
        print("llama.cpp vérifié et prêt pour macOS.")


def adresse(chemin):
    famille, nom = chemin.split("/", 1)
    if nom.startswith("silero-"):
        famille = "silero"
    depot, revision = SOURCES[famille]
    return f"https://huggingface.co/{depot}/resolve/{revision}/{nom}"


def modeles(dossier, lecture=False):
    manifeste = json.loads((RACINE / "Ressources/manifeste.json").read_bytes())
    fichiers = manifeste["fichiers"]
    for numero, entree in enumerate(fichiers, 1):
        chemin = entree["chemin"]
        cible = dossier / chemin
        if not cible.resolve().is_relative_to(dossier.resolve()) or cible.is_symlink():
            raise SystemExit(f"Chemin de modèle inattendu - {chemin}")
        if lecture or cible.exists():
            verifier(cible, entree["sha256"])
            continue
        cible.parent.mkdir(parents=True, exist_ok=True)
        print(f"{numero}/{len(fichiers)} - {chemin}", flush=True)
        with tempfile.TemporaryDirectory(dir=cible.parent) as tmp:
            sortie = Path(tmp) / "modele"
            telecharger(adresse(chemin), sortie)
            verifier(sortie, entree["sha256"])
            # Une seconde exécution ne peut pas écraser le travail de la première.
            os.link(sortie, cible)
    print(f"{len(fichiers)} fichiers de modèles vérifiés.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--llama", action="store_true", help="Préparer la bibliothèque de rédaction.")
    parser.add_argument("--archive", type=Path, help="Archive llama-b13721-xcframework.zip déjà téléchargée.")
    parser.add_argument("--modeles", type=Path, help="Dossier contenant ou devant recevoir les modèles.")
    parser.add_argument("--verifier", action="store_true", help="Contrôler les fichiers présents sans écrire ni télécharger.")
    options = parser.parse_args()
    if not (options.llama or options.modeles) or (options.archive and (not options.llama or options.verifier)):
        parser.error("Indiquez --llama ou --modeles DOSSIER. --archive s’utilise avec --llama seul.")
    if options.llama:
        llama(options.archive, options.verifier)
    if options.modeles:
        modeles(options.modeles, options.verifier)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as erreur:
        raise SystemExit(f"Préparation interrompue - {erreur}") from None
