# VoicePlume

VoicePlume enregistre une réunion sur Mac, sépare les voix et prépare une transcription, un résumé et une liste de tâches en français. Cliquez sur l’heure d’une décision pour retrouver le passage qui la justifie.

[![Télécharger VoicePlume pour Mac (.dmg)](docs/telecharger-mac.svg)](https://github.com/Roadmvn/VoicePlume/releases/latest/download/VoicePlume.dmg)

**Mac à puce Apple · macOS 15 ou ultérieur · 5 Go libres**

Téléchargement de 512 Mo · [Notes de version et empreinte SHA-256](https://github.com/Roadmvn/VoicePlume/releases/latest)

Ouvrez le fichier `VoicePlume.dmg`, puis **Installer VoicePlume**. Choisissez **Applications** ou un dossier personnel où vous pouvez écrire. Si VoicePlume s’y trouve déjà, l’installateur vous demandera de choisir un autre dossier.

L’installateur télécharge le modèle de rédaction Qwen (2,74 Go) depuis Hugging Face et vérifie son empreinte. Ouvrez ensuite **VoicePlume** depuis le Finder. Vos réunions sont traitées hors ligne.

Cette version personnelle porte une signature locale. Elle n’est pas notariée par Apple. Si macOS bloque l’ouverture, consultez [l’aide Apple](https://support.apple.com/fr-fr/guide/mac-help/-mchlp1519/mac).

![Compte rendu d’une réunion fictive dans VoicePlume](docs/voiceplume.png)

## Première réunion

1. Dans **Réglages > Autorisations**, vérifiez le micro. Pour un appel, choisissez aussi **Vérifier le son du Mac**. Attendez la fin du test. Après une mise à jour, refaites cette vérification.
2. Cliquez sur **Enregistrer une réunion**. Le nombre de participants est facultatif. Comptez-vous aussi. Vous ajouterez les noms après la réunion.
3. En salle, posez le Mac près des participants et laissez-le ouvert. Pour un appel, cochez **Inclure le son du Mac** et coupez les notifications. Tous les sons lus par le Mac peuvent être enregistrés.
4. Informez les participants, recueillez leur accord et cochez la case du rappel avant de démarrer. En cas de refus, annulez. Si quelqu’un refuse en cours de réunion, utilisez la commande d’arrêt pour refus dans la fenêtre d’enregistrement.
5. Demandez à une personne en ligne de parler. Vérifiez la barre **Son du Mac** pendant sa réponse. Le test préalable ne garantit pas que son appel est audible.
6. Cliquez sur **Arrêter**, puis sur **Arrêter et rédiger le compte rendu**. La transcription, la séparation des voix et la rédaction se font ensuite sur le Mac. La première préparation des modèles peut prendre plusieurs minutes.

**Pour un premier essai à deux**, parlez à tour de rôle pendant deux à trois minutes. Le compte rendu nécessite au moins une minute de parole détectée. Si l’enregistrement est trop court, choisissez **Garder la transcription seule** lorsque cette option apparaît.

L’enregistrement s’arrête après dix minutes de veille, trente minutes sans parole ou huit heures au total. Après un appel, il s’arrête au bout de dix minutes si la salle reste silencieuse.

## Corriger et partager

- **Qui parle ?** Dans **Transcription**, ouvrez **Vérifier la voix** ou **Nommer les voix**. Choisissez **C’est moi** pour votre voix. Un champ vide conserve une voix anonyme. Un même nom regroupe les voix d’une seule personne. **Plus tard** conserve les noms saisis. Tant que les extraits sont disponibles, **Noms à vérifier** signale une saisie à confirmer.
- **Une personne manque**. Si **Il manque quelqu’un ?** est proposé, comparez les extraits avant d’appliquer un découpage. Il remplacera les corrections de la piste concernée. Vous pouvez encore annuler la voix ajoutée tant que la fenêtre reste ouverte et que les noms ne sont pas enregistrés.
- **Une seule phrase est mal attribuée**. Cliquez sur **Corriger**, puis sur le nom et sur **Seulement ce passage**. Si deux personnes partagent une ligne, sélectionnez les mots à réattribuer. Utilisez **Attribuer la sélection** ou **Attribuer à une nouvelle personne**. Cmd+Z annule l’attribution. Sans repères par mot, les nouvelles heures sont approximatives.
- **Avant de valider**. Vérifiez les noms, décisions, questions, montants et échéances. Vérifiez en particulier les réponses courtes. VoicePlume peut les manquer ou les attribuer à la personne qui parlait juste avant. Après une correction, comparez le compte rendu au texte ou relancez la rédaction. Valider la relecture entraîne la suppression du son complet.
- **Partage**. Depuis **Tâches**, la copie et l’export Word proposent les tâches sans le résumé. Depuis **Résumé**, le compte rendu inclut les tâches. Chaque copie et chaque document Word reprend le titre, la date, la durée et les participants connus. Les notes privées peuvent être copiées séparément. Elles sont exclues des documents Word.

## Construire sur Mac

Il faut un Mac à puce Apple sous macOS 15 ou ultérieur, les outils en ligne de commande d’Apple avec Swift 6.2 ou ultérieur, Python 3.9 ou ultérieur et `jq`. Prévoyez plusieurs Go libres en plus des modèles, notamment pour la compilation, les fichiers temporaires et la préparation du moteur audio.

Depuis la racine des sources, préparez les dépendances une fois avec Internet.

```sh
python3 Outils/preparer.py --llama --modeles "$PWD/Modeles"
```

Le script récupère la version macOS de llama.cpp et environ 3 Go de modèles. Il vérifie leurs empreintes. Une relance reprend les fichiers manquants et conserve les fichiers existants. Si un fichier diffère, examinez-le ou choisissez un dossier vide. Pour vérifier hors ligne, ajoutez `--verifier`.

Pour construire une installation personnelle autonome et la vérifier, exécutez les commandes suivantes.

```sh
Outils/construire.sh --personnel --modeles "$PWD/Modeles"
Outils/controler.sh .construction/VoicePlume.app
open .construction/VoicePlume.app
```

Cette construction autonome est signée localement et inclut tous les modèles. La signature Developer ID et la notarisation Apple restent des opérations distinctes. Pour reconstruire, quittez d’abord l’application. Une construction incomplète laisse la précédente en place.

### Profil et conservation

| Choix à la construction | Usage | Conservation des textes |
| --- | --- | --- |
| Aucune option de profil | Essais sur des réunions fictives | Suppression manuelle |
| `--personnel` | Réunions personnelles avec accord à chaque prise | Suppression manuelle |
| `--conformite DOSSIER` | Organisation avec notice et durées validées | Durées définies dans les règles |

Le son complet est supprimé après validation de la relecture. De courts extraits peuvent rester le temps de nommer les voix. L’enregistrement des noms supprime ces extraits et les données de séparation. La limite prévue pour le son et les extraits est de sept jours après la réunion. Si VoicePlume est fermé à cette date, le nettoyage reprend à l’ouverture. Une suppression en échec est signalée. Les copies, documents exportés et sauvegardes se gèrent séparément.

Pour une organisation, remplissez une copie de [conformite-a-remplir.json](Ressources/conformite-a-remplir.json) et faites valider les durées, le responsable, le contact et la notice. Placez `conformite.json` et `Notice.txt` en UTF-8 dans un dossier distinct. Le contrôle de format ne remplace pas cette validation. Les durées s’appliquent aussi aux réunions déjà présentes.

### Options de construction

- `--sans-redaction` produit une application limitée à la transcription et à la séparation des voix.
- `--construction DOSSIER` sépare les fichiers de travail et le résultat des autres constructions.
- Sans `--modeles`, l’application attend les modèles dans `/Library/Application Support/Reunions/Modeles`. Le script `Outils/paquets.sh` prépare des paquets locaux séparés à partir d’une construction sans modèles intégrés.

Pour mettre à jour une ancienne installation, conservez l’identifiant `local.reunions` et le dossier `Reunions.noindex`. Attendez la fin des traitements et conservez une copie de l’application et de ses données avant le remplacement. Une ancienne version peut ignorer les nouveaux champs et les perdre si elle réécrit un fichier. Ne lancez pas deux versions sur le même dossier.

## Tester et contribuer

Le [guide de contribution](CONTRIBUTING.md) explique comment lancer les tests, générer des voix fictives et vérifier un document Word. Les modèles, les enregistrements et les réglages personnels sont exclus de cette archive.

## Licence

Le code original de VoicePlume est publié sous [licence MIT](LICENSE), © 2026 Roadmvn. Les bibliothèques et modèles conservent leurs licences respectives. Consultez les [crédits des composants](Ressources/Licences.txt), la [licence de FluidAudio](Modules/FluidAudio/LICENSE) et le [détail des modifications](Modules/FluidAudio/MODIFICATIONS).
