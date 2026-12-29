"""Contrôles du téléchargement avec un seul fichier fictif et sans réseau."""
import hashlib
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import preparer


class Preparation(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.racine = Path(tmp.name)
        self.modeles = self.racine / "Modeles"
        self.chemin = "voix/NOTICE.md"
        self.donnees = b"Exemple"
        self.cible = self.modeles / self.chemin
        (self.racine / "Ressources").mkdir()
        self.manifeste(self.chemin)
        racine = patch.object(preparer, "RACINE", self.racine)
        racine.start()
        self.addCleanup(racine.stop)
        appel = patch.object(preparer, "telecharger")
        self.telecharger = appel.start()
        self.addCleanup(appel.stop)

    def manifeste(self, chemin):
        fichiers = [{"chemin": chemin, "sha256": hashlib.sha256(self.donnees).hexdigest()}]
        (self.racine / "Ressources/manifeste.json").write_text(json.dumps({"fichiers": fichiers}))

    def test_verifier_ne_telecharge_ni_ne_cree(self):
        with self.assertRaises(SystemExit):
            preparer.modeles(self.modeles, lecture=True)
        self.assertFalse(self.modeles.exists())
        self.telecharger.assert_not_called()

    def test_nouveau_puis_deja_present(self):
        self.telecharger.side_effect = lambda _, fichier: fichier.write_bytes(self.donnees)
        preparer.modeles(self.modeles)
        preparer.modeles(self.modeles)
        self.assertEqual(self.cible.read_bytes(), self.donnees)
        self.telecharger.assert_called_once()
        self.assertEqual(self.telecharger.call_args.args[0], preparer.adresse(self.chemin))

    def test_fichier_divergent_preserve(self):
        self.cible.parent.mkdir(parents=True)
        self.cible.write_bytes(b"Autre")
        with self.assertRaises(SystemExit):
            preparer.modeles(self.modeles)
        self.assertEqual(self.cible.read_bytes(), b"Autre")
        self.telecharger.assert_not_called()

    def test_telechargement_incomplet(self):
        self.telecharger.side_effect = lambda _, fichier: fichier.write_bytes(b"Ex")
        with self.assertRaises(SystemExit):
            preparer.modeles(self.modeles)
        self.assertFalse(self.cible.exists())
        self.telecharger.assert_called_once()

    def test_chemin_hors_dossier(self):
        self.manifeste("voix/../../autre")
        with self.assertRaises(SystemExit):
            preparer.modeles(self.modeles)
        self.telecharger.assert_not_called()


if __name__ == "__main__":
    unittest.main()
