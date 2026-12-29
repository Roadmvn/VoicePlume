# Contribuer à VoicePlume

Utilisez les scénarios fictifs du projet pour reproduire une erreur. Dans un rapport, indiquez la version de macOS, la puce, la version de l’application, les étapes et le résultat observé. Gardez les enregistrements, transcriptions, notes et documents personnels hors du dépôt.

## Structure

| Dossier dans `Modules` | Rôle |
| --- | --- |
| `Application`, `EcransSeance`, `EcransReunions`, `EcransFiche` | Fenêtres macOS, enregistrement et relecture |
| `Noyau`, `Stockage` | Données, règles de conservation, apparence, fichiers et documents Word |
| `Capture`, `Paroles`, `Assemblage` | Pistes audio, transcription, séparation et attribution des voix |
| `Preparation`, `Redaction`, `MoteurSon`, `MoteurTexte` | File des traitements et exécution des moteurs locaux |
| `Essai` | Mesures et scénarios sur voix de synthèse |
| `FluidAudio` | Sous-ensemble adapté de la bibliothèque, avec ses notices |

## Contrôles rapides

Préparez les dépendances comme indiqué dans le [guide de construction](README.md). Lancez les commandes depuis la racine du projet. Les tests de téléchargement utilisent un exemple local et simulent les transferts.

```sh
python3 -B Outils/tester-preparation.py
Outils/tester-profils.sh
Outils/tester.sh Noyau EcransSeance EcransReunions EcransFiche Stockage
```

Le script de test compile chaque lot dans un dossier distinct et vérifie que des tests se sont exécutés. Un lot sans test exécuté doit échouer. Sans `MODELES_REUNIONS`, les essais nécessitant les modèles sont ignorés. Notez les lots lancés et les essais ignorés.

Parmi les contrôles de `Stockage`, les tests de l’export rouvrent les données Word, examinent leurs propriétés et comparent les textes à une copie obtenue avec un presse-papiers de test. Vérifiez la présence de la mention de relecture, le choix des tâches seules et l’absence de notes privées.

## Essais avec les modèles

Les exemples utilisent les voix de synthèse locales de macOS et `ffmpeg`. Vérifiez au préalable les voix de chaque scénario avec `say -v '?'`. La disponibilité des voix et la qualité des résultats dépendent du Mac. La génération remplace les exemples désignés dans `Essais/sons`. Réservez ce dossier aux fichiers produits par le script.

```sh
python3 Essais/generer.py courte equipe echo cinq melangee mixte table
export MODELES_REUNIONS="$PWD/Modeles"
Outils/tester.sh
```

Les étapes suivantes utilisent des exécutables de test signés séparément. Les deux moteurs inclus dans l’application s’exécutent sous le contrôle de celle-ci. N’essayez pas de les lancer seuls.

```sh
P="$PWD/.construction/programmes"
S="$(mktemp -d)"
Modules/Essai/preparer.sh "$P"
python3 Essais/reponses.py --moteur "$P/moteur-son" --modeles "$MODELES_REUNIONS"
"$P/essai" chaine Essais/sons/equipe --modeles "$MODELES_REUNIONS" \
  --manifeste Ressources/manifeste.json --programmes "$P" --sortie "$S/equipe"
```

Remplacez `equipe` par `table` ou `mixte` pour vérifier les voix à plusieurs. Utilisez un dossier de sortie neuf à chaque fois. Une attribution correcte associe une intervention à la voix qui en partage la plus longue durée. Les noms de référence viennent du scénario. Le score sur voix de synthèse ne mesure pas la qualité en salle.

## Avant de proposer un changement

- Pour une attente, essayez une réponse lente, un refus et une nouvelle tentative. Comparez les commandes disponibles avant et après le résultat.
- Pour les voix, testez la réunion sur une seule piste, la sélection de mots dans deux lignes identiques et l’annulation après réouverture lorsque l’action le permet.
- Pour une modification des données, vérifiez l’ancienne lecture sur une copie fictive. Simulez aussi un refus d’écriture et relisez le résultat après redémarrage.
- Vérifiez les fenêtres en clair et en sombre, à leur taille minimale. Pour un aperçu intégré, lancez la commande suivante après les tests du lot Application.

```sh
.construction/Application/debug/rendu-application --exemple .construction/apercu
```

Pour une livraison, augmentez les deux numéros de version dans `Ressources/Info.plist`. Reconstruisez avec le profil souhaité et relancez `Outils/controler.sh` sur l’application obtenue. Gardez les contrôles des droits et des modèles actifs. Si vous proposez un autre modèle, donnez sa provenance, sa licence et les nouvelles mesures. Un changement du manifeste impose aussi une mise à jour des références dans `Outils/preparer.py`.
