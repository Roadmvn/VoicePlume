#!/usr/bin/env python3
"""Note un compte rendu JSON en le comparant à la vérité connue d'une réunion d'essai.

Usage : python3 noter.py VERITE.json COMPTE_RENDU.json [--json] [--voix "0=Paul,1=Inès"]

Formats lus : celui du banc d'essai (decisions, taches, questions_ouvertes, resume_court,
resume_detaille, preuve "mm:ss") et celui de l'application (decisions, taches, questions,
resume, sujets, preuves en secondes, voix numérotées). Sans --voix, le scénario
numérote les voix dans l'ordre où elles parlent, à distance puis au micro, même si
une seule voix parle au micro. La voix 0 reste lisible pour les anciens essais.

Appariement d'une ligne avec une ligne de la vérité :
1. On garde les mots importants des deux lignes : sans petits mots, sans prénoms, réduits
   à leur radical, nombres mis en chiffres. Un verbe banal compte pour un demi-mot.
   Part commune = mots communs / mots de la ligne la plus courte.
2. Plus l'heure citée est proche, moins on demande de mots :
   réplique de preuve exacte : un mot commun et 25 % de part commune,
   réplique voisine : un mot commun et 40 %,
   heure fausse ou absente : un mot et demi en commun et 50 %.
3. Un chiffre, une date ou une heure qui contredit la vérité annule l'appariement, et la
   ligne ne peut plus être rattachée à une vérité moins ressemblante. Dans une tâche, la date
   est jugée à part, avec l'échéance.
4. Les meilleures paires passent d'abord. Une ligne de la vérité ne sert qu'une fois.

Ce qui reste est : en double (vérité déjà trouvée), mal rangé (une décision dans les tâches),
toléré (vrai mais mineur, ou idée dite abandonnée) ou inventé. Une ligne de la vérité sans
paire dans sa propre liste est oubliée, même si elle est rangée ailleurs.

Limite : la règle compare des mots, pas le sens. « On refuse le devis » peut passer pour
« on accepte le devis ». Une ligne trouvée dont un tiers des mots n'est ni dans la vérité
ni dans les répliques de preuve est donc marquée « à relire » par un humain.
"""

import argparse
import json
import re
import sys
import unicodedata
from collections import Counter
from pathlib import Path

LISTES = {"decisions": ("decisions",), "taches": ("taches",),
          "questions_ouvertes": ("questions_ouvertes", "questions")}
TITRES = {"decisions": "Décisions", "taches": "Tâches", "questions_ouvertes": "Questions ouvertes"}

JOURS = "lundi mardi mercredi jeudi vendredi samedi dimanche".split()
MOIS = "janvier fevrier mars avril mai juin juillet aout septembre octobre novembre decembre".split()
UNITES = {m: i for i, m in enumerate(
    "zero un deux trois quatre cinq six sept huit neuf dix onze douze treize quatorze quinze seize".split())}
UNITES |= {"une": 1, "vingt": 20, "vingts": 20, "trente": 30, "quarante": 40, "cinquante": 50, "soixante": 60}
RANGS = {"deuxieme": 2, "second": 2, "seconde": 2, "troisieme": 3, "quatrieme": 4, "cinquieme": 5, "sixieme": 6}

PETITS_MOTS = set("""a afin ai ainsi alors apres au aucun aucune aussi autre autres aux avant avec avoir car ce ceci cela
celle celui ces cet cette ceux chaque chez comme comment concerne concernee concernees concernes d dans de dela des
dont du elle elles en encore entre est et etaient etait ete etre eux faire fait faut fera il ils je jusqu l la le les
leur leurs lors lui ma mais me meme mes moi moins mon n ne ni non nos notre nous on ont or ou par pas pendant peut plus
pour pourra pourront qu quand que quel quelle quelles quels qui quoi s sa sans sera seront ses si soit son sont sous
sur t ta tant te tes toi ton tous tout toute toutes tu un une vers vont vos votre vous y euros euro mise mettre
deuxieme second seconde troisieme quatrieme cinquieme sixieme decide decision decidee valide validee valider validation fixe fixee fixer retenu retenue adopte adoptee confirme
confirmee lieu nouveau nouvelle nouvel precise tard reunion groupe equipe""".split())
VERBES_BANALS = set("demand envoi prepar preven contac verifi comman organi termin finir regard donner trouve".split())
RACINES = [(re.compile(m), r) for m, r in (
    (r"ach[ae]t", "achat"), (r"(lou(e|er|ee|eur|era)|locati\w*)$", "loue"), (r"(r?envo)", "envoi"),
    (r"(transm|expedi)", "envoi"), (r"livr", "livr"), (r"assur", "assur"), (r"photo", "photo"), (r"pa[iy]e", "paye"),
    (r"(previen|preven|inform|averti|annonc)", "preven"), (r"(contact|appel|joindre)", "contac"),
    (r"(repouss|decal|report)", "repous"), (r"(rend|restitu)", "rendre"), (r"(donn|don$)", "donner"),
    (r"(modif|chang)", "change"), (r"(vide|nettoy|debarr)", "vider"), (r"(rencontr|recevoir)", "rencon"),
    (r"obtenir", "demand"))]
ABANDON = re.compile(r"\b(pas|non|abandon\w*|annul\w*|rejet\w*|refus\w*|ecart\w*|renonc\w*|oubli\w*|aucun\w*)\b")
SANS_VALEUR = {"", "non precise", "non precisee", "null", "none", "inconnu", "aucun", "aucune", "personne", "a definir"}


# --- Texte ---

def simple(texte):
    """Minuscules, sans accents, sans ponctuation gênante."""
    t = unicodedata.normalize("NFD", str(texte).lower().replace("œ", "oe").replace("’", "'"))
    return "".join(c for c in t if unicodedata.category(c) != "Mn")


def en_chiffres(texte):
    """« douze mille cinq cents » et « 12 500 » donnent 12500, « sept heures et demie » donne 7h30."""
    t = simple(texte)
    t = re.sub(r"[\u00a0\u202f]", " ", t).replace("pour cent", "%")
    t = re.sub(r"\b(\d{4})-(\d\d)-(\d\d)\b", lambda m: f"{int(m[3])} {MOIS[(int(m[2]) - 1) % 12]}", t)
    t = re.sub(r"\b(\d{1,2})/(\d{1,2})(?:/\d{2,4})?\b",
               lambda m: f"{int(m[1])} {MOIS[int(m[2]) - 1]}" if 0 < int(m[2]) < 13 else m[0], t)
    t = re.sub(r"\b\d{1,3}(?:[ .]\d{3})+\b", lambda m: re.sub(r"\D", "", m[0]), t)
    t = re.sub(r"\b(\d+)(?:,(\d+))? ?k ?(?:€|euros?)",
               lambda m: str(round(float(f"{m[1]}.{m[2] or 0}") * 1000)) + " euros", t)
    t = re.sub(rf"\b(?:1er|premier) (?={'|'.join(MOIS)})", "1 ", t)
    mots = re.findall(r"\d+|[a-z]+|%", t)
    sortie, i = [], 0
    while i < len(mots):
        j, total, bloc, lus = i, 0, 0, 0
        while j < len(mots):
            m = mots[j]
            if m == "et" and lus and bloc >= 20 and mots[j + 1:j + 2] and mots[j + 1] in ("un", "une", "onze"):
                j += 1
                continue
            if m in ("vingt", "vingts") and bloc % 100 == 4:
                bloc += 76
            elif m in UNITES:
                bloc += UNITES[m]
            elif m in ("cent", "cents"):
                bloc = max(bloc, 1) * 100
            elif m == "mille":
                total, bloc = total + max(bloc, 1) * 1000, 0
            else:
                break
            j, lus = j + 1, lus + 1
        if lus and not (lus == 1 and mots[i] in ("un", "une")):
            sortie.append(str(total + bloc))
            i = j
        else:
            sortie.append(mots[i])
            i += 1
    t = " ".join(sortie)
    t = re.sub(r"\b(\d{1,2}) ?(?:h|heures?)\b(?: (?:et )?(demie|\d\d)\b)?",
               lambda m: f"{int(m[1])}h{'30' if m[2] == 'demie' else m[2] or '00'}", t)
    return re.sub(r"\bmidi\b", "12h00", t)


def valeurs(texte, avec_dates=True):
    """Ce qui peut contredire : dates, jours, mois, heures, rangs, petits et grands nombres."""
    t = en_chiffres(texte)
    v = {"heure": set(re.findall(r"\b\d+h\d\d\b", t))}
    t = re.sub(r"\b\d+h\d\d\b", " ", t)
    date = rf"\b(\d{{1,2}}) ({'|'.join(MOIS)})\b"
    dates = {f"{j} {m}" for j, m in re.findall(date, t)}
    t = re.sub(date, " ", t)
    if avec_dates:
        v["date"], v["mois"] = dates, set(re.findall(rf"\b(?:{'|'.join(MOIS)})\b", t))
    else:
        v["heure"] = set()
    v["rang"] = {RANGS[m] for m in t.split() if m in RANGS} | {int(n) for n in re.findall(r"\b(\d) e(?:me)?\b", t)}
    nombres = {int(n) for n in re.findall(r"\b\d+\b", re.sub(r"\b\d e(?:me)?\b", " ", t))}
    nombres = {n for n in nombres if not 1900 <= n <= 2100}
    v["petit nombre"] = {n for n in nombres if n < 10}
    v["grand nombre"] = nombres - v["petit nombre"]
    return v


def partie_affirmee(texte):
    """« le 1er décembre, et non le 23 novembre » : seul le début est vrai."""
    return re.sub(r"(,? et (non|pas) |,? au lieu d|, [^,]*\bpas\b).*", "", texte)


def contredit(vrai, ligne, avec_dates):
    attendu, dit = valeurs(partie_affirmee(vrai), avec_dates), valeurs(ligne, avec_dates)
    return next((f"{genre} : {', '.join(map(str, sorted(dit[genre])))} au lieu de "
                 f"{', '.join(map(str, sorted(attendu[genre])))}"
                 for genre in attendu if attendu[genre] and dit[genre] and not attendu[genre] & dit[genre]), None)


def radical(mot):
    for motif, racine in RACINES:
        if motif.match(mot):
            return racine
    return mot.rstrip("sx")[:6]


def mots_importants(texte, prenoms):
    """Radical -> poids."""
    poids = {}
    for mot in en_chiffres(texte).split():
        if mot in PETITS_MOTS or mot in prenoms or mot in JOURS or (len(mot) < 2 and not mot.isdigit()):
            continue
        r = mot if mot[0].isdigit() else radical(mot)
        poids[r] = 0.5 if r in VERBES_BANALS else 1
    return poids


# --- Lecture ---

class Verite:
    def __init__(self, donnees, voix=None):
        self.d = donnees
        self.repliques = donnees["repliques"]
        self.noms = [p["nom"] for p in donnees["participants"]]
        self.prenoms = {m for n in self.noms for m in simple(n).split()}
        self.par_seconde = {}
        for r in self.repliques:
            self.par_seconde.setdefault(int(r["debut"]), r["n"])
        self.voix = voix or self._voix()
        dits = " ".join([donnees["titre"], donnees["entreprise"], *self.noms, *(r["texte"] for r in self.repliques)])
        self.mots_dits = set(re.findall(r"\w+", simple(dits)))

    def _voix(self):
        micro = [p["nom"] for p in self.d["participants"] if p["piste"] == "moi"]
        parlent = list(dict.fromkeys(r["qui"] for r in self.repliques))
        ordre = [n for n in parlent if n not in micro] + [n for n in parlent if n in micro]
        voix = dict(enumerate(ordre, 1))
        if micro:
            voix[0] = micro[0]
        return voix

    def replique(self, preuve):
        """Numéro de la réplique qui commence à cette seconde, ou None."""
        if isinstance(preuve, (int, float)):
            return self.par_seconde.get(int(preuve))
        m = re.fullmatch(r"\[?(\d+):(\d\d)\]?", str(preuve).strip())
        return self.par_seconde.get(int(m[1]) * 60 + int(m[2])) if m else None


def premier(objet, *cles):
    return next((objet[c] for c in cles if objet.get(c) not in (None, "")), None)


def lire_responsable(valeur, verite):
    if isinstance(valeur, dict):
        if "voix" in valeur:
            v = valeur["voix"]
            numero = v.get("_0") if isinstance(v, dict) else v
            return verite.voix.get(numero, f"voix {numero}")
        valeur = valeur["nom"].get("_0") if isinstance(valeur.get("nom"), dict) else valeur.get("nom")
    return None if valeur is None or simple(valeur).strip(" .") in SANS_VALEUR else str(valeur)


def lire_compte_rendu(brut, verite):
    """Ramène les deux formats à un seul. Une forme inattendue est lue comme une ligne vide de preuve."""
    def nommer(texte):
        return re.sub(r"⟦(\d+)⟧", lambda m: verite.voix.get(int(m[1]), f"voix {m[1]}"), str(texte or ""))

    lignes = {}
    for liste, cles in LISTES.items():
        lignes[liste] = []
        contenu = premier(brut, *cles)
        for l in contenu if isinstance(contenu, list) else []:
            l = l if isinstance(l, dict) else {"texte": l}
            echeance = l.get("echeance")
            preuves = l.get("preuves") if isinstance(l.get("preuves"), list) else [l.get("preuve")]
            lignes[liste].append({
                "texte": nommer(premier(l, "texte", "action", "decision", "question")),
                "preuves": [p for p in preuves if p not in (None, "")],
                "responsable": lire_responsable(l.get("responsable"), verite),
                "echeance": None if echeance is None or simple(echeance).strip(" .") in SANS_VALEUR else str(echeance)})
    sujets = premier(brut, "resume_detaille", "sujets") or []
    sujets = [s if isinstance(s, dict) else {"texte": s} for s in (sujets if isinstance(sujets, list) else [sujets])]
    textes = [nommer(premier(brut, "resume_court", "resume"))]
    textes += [nommer(premier(s, "sujet", "titre")) + ". " + nommer(s.get("texte")) for s in sujets]
    return lignes, textes


# --- Comparaison ---

def ecart(ligne, vrai, verite):
    """Nombre de répliques entre la preuve citée et la vraie preuve la plus proche."""
    citees = [n for n in map(verite.replique, ligne["preuves"]) if n]
    return min((abs(n - p) for n in citees for p in vrai["preuves"] + vrai.get("rappels", [])), default=99)


def rapprocher(ligne, vrai, liste, verite):
    """Renvoie (note, contradiction). Note None : les deux lignes ne parlent pas de la même chose."""
    texte = vrai.get("texte") or vrai["action"]
    a, b = mots_importants(texte, verite.prenoms), mots_importants(ligne["texte"], verite.prenoms)
    if not a or not b:
        return None, None
    commun = sum(a[m] for m in a.keys() & b.keys())
    part = commun / min(sum(a.values()), sum(b.values()))
    mots_voulus, part_voulue, bonus = {0: (1, 0.25, 0.5), 1: (1, 0.4, 0.4)}.get(ecart(ligne, vrai, verite), (1.5, 0.5, 0))
    if commun < mots_voulus or part < part_voulue:
        return None, None
    return part + commun / 100 + bonus, contredit(texte, ligne["texte"], liste != "taches")


def a_relire(ligne, vrai, verite):
    connus = [vrai.get("texte") or vrai["action"]]
    connus += [verite.repliques[n - 1]["texte"] for n in vrai["preuves"] + vrai.get("rappels", [])]
    dits, connus = mots_importants(ligne["texte"], verite.prenoms), mots_importants(" ".join(connus), verite.prenoms)
    return sum(p for m, p in dits.items() if m not in connus) >= sum(dits.values()) / 3


def juger_responsable(attendu, dit, verite):
    if attendu is None or dit is None:
        return "juste" if attendu == dit else "inventé" if attendu is None else "manquant"
    cites = [n for n in verite.noms if re.search(rf"\b{re.escape(simple(n))}\b", simple(dit))]
    return "juste" if (cites or [dit]) == [attendu] or simple(dit) == simple(attendu) else "faux"


def juger_echeance(vrai, dit):
    if vrai["echeance"] is None or dit is None:
        return "juste" if vrai["echeance"] == dit else "inventée" if vrai["echeance"] is None else "manquante"
    date = re.compile(rf"\b(\d{{1,2}}) ({'|'.join(MOIS)})\b")
    texte, reponse = en_chiffres(vrai["echeance"]), en_chiffres(dit)
    attendues = set(date.findall(texte)) | set(date.findall(en_chiffres(vrai["echeance_date"] or "")))
    dites = set(date.findall(reponse))
    if dites:
        return "juste" if attendues & dites else "fausse"
    jours, dits = {j for j in JOURS if j in texte}, {j for j in JOURS if j in reponse}
    if jours and dits:
        return "juste" if jours & dits else "fausse"
    vides = {"avant", "le", "la", "les", "l", "d", "de", "du", "des", "au", "plus", "tard", "pour", "en", "dans", "cette", "cet", "ce"}
    a, b = set(texte.split()) - vides, set(reponse.split()) - vides
    return "juste" if a & b and len(a & b) >= min(len(a), len(b)) / 2 else "fausse"


def comparer(liste, lignes, verite):
    vrais = verite.d[liste]
    mineurs = [(v, "idée abandonnée") for v in verite.d.get("idees_rejetees", [])]
    mineurs += [(v, "détail toléré") for v in verite.d.get("tolerees", [])]
    paires, refus = [], {}
    contree = [0] * len(lignes)  # ressemblance avec une vérité que la ligne contredit
    for i, ligne in enumerate(lignes):
        for j, v in enumerate(vrais):
            note, contre = rapprocher(ligne, v, liste, verite)
            if contre and note > contree[i]:
                contree[i], refus[i] = note, contre
            elif note and not contre:
                paires.append((note + 0.1, i, "vrai", j))  # à égalité, la vérité passe avant un détail
        for j, (v, _) in enumerate(mineurs):
            note, contre = rapprocher(ligne, v, liste, verite)
            if note and not contre:
                paires.append((note, i, "mineur", j))

    trouves, sort = {}, {}
    for note, i, genre, j in sorted(paires, key=lambda p: (-p[0], p[1], p[3])):
        if i in sort or note < contree[i] or (genre == "vrai" and j in trouves):
            continue
        if genre == "vrai":
            trouves[j], sort[i] = i, "trouvée"
        else:
            v, nature = mineurs[j]
            abandon = nature == "détail toléré" or ABANDON.search(simple(lignes[i]["texte"]))
            sort[i] = "tolérée" if abandon else "inventée"
            if not abandon:
                refus[i] = f"idée abandonnée ou annulée : {v['texte']}"

    for i, ligne in enumerate(lignes):
        if i in sort:
            continue
        ailleurs = []
        for autre in LISTES:
            for v in verite.d[autre]:
                note, contre = rapprocher(ligne, v, autre, verite)
                if note and not contre and note >= contree[i]:
                    ailleurs.append((note, "en double" if autre == liste else "mal rangée"))
        sort[i] = max(ailleurs)[1] if ailleurs else "inventée"

    def detail(i):
        n = next(filter(None, map(verite.replique, lignes[i]["preuves"])), None)
        return {"texte": lignes[i]["texte"], "preuves": lignes[i]["preuves"], "raison": refus.get(i),
                "replique": f"{verite.repliques[n - 1]['qui']} : {verite.repliques[n - 1]['texte']}" if n else None}

    resultat = {
        "attendues": len(vrais), "ecrites": len(lignes), "trouvees": len(trouves),
        "oubliees": len(vrais) - len(trouves), **{c: 0 for c in ("inventees", "en_double", "mal_rangees", "tolerees")},
        "lignes_trouvees": [{"attendu": vrais[j].get("texte") or vrais[j]["action"], "ecrit": lignes[i]["texte"],
                             "a_relire": a_relire(lignes[i], vrais[j], verite)}
                            for j, i in sorted(trouves.items())],
        "lignes_oubliees": [v.get("texte") or v["action"] for j, v in enumerate(vrais) if j not in trouves]}
    for cle, nom in (("inventees", "inventée"), ("en_double", "en double"),
                     ("mal_rangees", "mal rangée"), ("tolerees", "tolérée")):
        resultat["lignes_" + cle] = [detail(i) for i in range(len(lignes)) if sort[i] == nom]
        resultat[cle] = len(resultat["lignes_" + cle])
    resultat["preuves_a_cote"] = [
        lignes[i]["texte"] for j, i in sorted(trouves.items()) if ecart(lignes[i], vrais[j], verite) > 1]

    if liste == "taches":
        for champ, juger in (("responsable", lambda v, l: juger_responsable(v["responsable"], l["responsable"], verite)),
                             ("echeance", lambda v, l: juger_echeance(v, l["echeance"]))):
            avis = [(vrais[j], lignes[i], juger(vrais[j], lignes[i])) for j, i in sorted(trouves.items())]
            faux = [{"tache": v["action"], "attendu": v[champ], "ecrit": l[champ], "erreur": a}
                    for v, l, a in avis if a != "juste"]
            resultat[champ] = {"justes": len(avis) - len(faux), "faux": len(faux), "erreurs": faux}
    return resultat


# --- Signaux ---

def boucles(texte):
    """Phrase dite 3 fois, suite de 6 mots dite 3 fois, ou groupe de 1 à 5 mots répété 4 fois d'affilée."""
    mots = re.findall(r"\w+", simple(texte))
    phrases = Counter(p for p in (" ".join(re.findall(r"\w+", s)) for s in re.split(r"[.!?;\n]+", simple(texte))) if len(p) > 8)
    pires = [(n, p) for p, n in phrases.items() if n >= 3]
    if not pires:
        suites = Counter(" ".join(mots[i:i + 6]) for i in range(len(mots) - 5))
        pires = [(n, p) for p, n in suites.items() if n >= 3]
    if not pires:
        for m in re.finditer(r"\b(\w+(?: \w+){0,4}?)(?: \1\b){3,}", " ".join(mots)):
            pires.append((len(m[0].split()) // len(m[1].split()), m[1]))
    return [{"passage": p, "fois": n} for n, p in sorted(pires, reverse=True)[:3]]


def non_latins(texte):
    return sorted({c for c in texte if c == "\ufffd" or (c.isalpha() and c not in "ªºµ"
                   and not unicodedata.name(c, "").startswith("LATIN"))})


def noms_inconnus(textes, responsables, verite):
    connus = verite.mots_dits | set(JOURS) | set(MOIS)
    inconnus = Counter()
    for texte in textes:
        for m in re.finditer(r"(?<![.!?:«\"(\-] )(?<=[ '’(\-])[A-ZÀ-ÖØ-Þ][\w]+", texte):
            if simple(m[0]) not in connus:
                inconnus[m[0]] += 1
    for r in responsables:
        for mot in re.findall(r"\w+", r):
            if mot[0].isupper() and simple(mot) not in connus or r.startswith("voix "):
                inconnus[r] += 1
                break
    return sorted(inconnus)


def noter(verite, texte_brut):
    debut = texte_brut.find("{")
    try:
        brut, _ = json.JSONDecoder().raw_decode(texte_brut, max(debut, 0))  # texte autour du JSON ignoré
        valide = isinstance(brut, dict)
    except json.JSONDecodeError:
        valide = False
    lignes, textes = lire_compte_rendu(brut if valide else {}, verite)
    toutes = [l for liste in lignes.values() for l in liste]
    ecrits = [l["texte"] for l in toutes]
    if not valide:
        textes = [texte_brut]

    note = {"reunion": verite.d["id"], "json_valide": valide}
    note |= {liste: comparer(liste, lignes[liste], verite) for liste in LISTES}
    preuves = [(p, l["texte"]) for l in toutes for p in l["preuves"]]
    tout = "\n".join(textes + ecrits + [l[c] for l in toutes for c in ("responsable", "echeance") if l[c]])
    note["signaux"] = {
        "boucles": [b for t in [*textes, "\n".join(ecrits)] for b in boucles(t)] or boucles("\n".join(textes)),
        "caracteres_non_latins": non_latins(tout),
        "preuves_inexistantes": [{"preuve": p, "ligne": t} for p, t in preuves if verite.replique(p) is None],
        "lignes_sans_preuve": [l["texte"] for l in toutes if not l["preuves"]],
        "preuves_a_cote": [t for liste in LISTES for t in note[liste].pop("preuves_a_cote")],
        "noms_inconnus": noms_inconnus(textes + ecrits if valide else [], [l["responsable"] for l in toutes if l["responsable"]], verite)}
    d, t = note["decisions"], note["taches"]
    note["bilan"] = {"attendues": d["attendues"] + t["attendues"], "trouvees": d["trouvees"] + t["trouvees"],
                     "inventees": d["inventees"] + t["inventees"], "mal_rangees": d["mal_rangees"] + t["mal_rangees"],
                     "en_double": d["en_double"] + t["en_double"],
                     "a_relire": sum(l["a_relire"] for x in (d, t) for l in x["lignes_trouvees"])}
    return note


# --- Affichage ---

def afficher(note):
    print(f"Réunion {note['reunion']}")
    if not note["json_valide"]:
        print("  JSON ILLISIBLE : tout est compté comme oublié")
    for liste, titre in TITRES.items():
        r = note[liste]
        print(f"\n{titre} : {r['trouvees']} trouvées sur {r['attendues']}, {r['oubliees']} oubliées, {r['inventees']} inventées"
              f", {r['en_double']} en double, {r['mal_rangees']} mal rangées, {r['tolerees']} tolérées")
        if liste == "taches":
            print(f"  Responsable : {r['responsable']['justes']} justes, {r['responsable']['faux']} faux"
                  f"   Échéance : {r['echeance']['justes']} justes, {r['echeance']['faux']} fausses")
        for l in r["lignes_trouvees"]:
            print(f"  trouvée     {l['attendu']}\n              écrit : {l['ecrit']}" + (" (À RELIRE)" if l["a_relire"] else ""))
        for t in r["lignes_oubliees"]:
            print(f"  oubliée     {t}")
        for cle, nom in (("inventees", "INVENTÉE"), ("en_double", "en double"), ("mal_rangees", "mal rangée"), ("tolerees", "tolérée")):
            for l in r["lignes_" + cle]:
                print(f"  {nom:<11} {l['texte']}" + (f" ({l['raison']})" if l["raison"] else ""))
                if l["replique"] and cle == "inventees":
                    print(f"              preuve citée : {l['replique']}")
        for champ in ("responsable", "echeance") if liste == "taches" else ():
            for e in r[champ]["erreurs"]:
                print(f"  {champ} {e['erreur']} : {e['tache']}, attendu {e['attendu'] or 'non précisé'}, écrit {e['ecrit'] or 'non précisé'}")
    print("\nSignaux")
    s = note["signaux"]
    print("  boucles : " + ("; ".join(f"« {b['passage'][:80]} » {b['fois']} fois" for b in s["boucles"]) or "aucune"))
    print("  caractères non latins : " + (" ".join(s["caracteres_non_latins"]) or "aucun"))
    print("  heures de preuve inexistantes : " + (", ".join(str(p["preuve"]) for p in s["preuves_inexistantes"]) or "aucune"))
    print("  lignes sans preuve : " + ("; ".join(s["lignes_sans_preuve"]) or "aucune"))
    print("  lignes justes, preuve à côté : " + ("; ".join(s["preuves_a_cote"]) or "aucune"))
    print("  noms inconnus : " + (", ".join(s["noms_inconnus"]) or "aucun"))
    b = note["bilan"]
    print(f"\nBilan décisions et tâches : {b['trouvees']} trouvées sur {b['attendues']}, {b['inventees']} inventées, "
          f"{b['mal_rangees']} mal rangées, {b['en_double']} en double, {b['a_relire']} à relire")


def main():
    p = argparse.ArgumentParser(description="Note un compte rendu avec la vérité connue de la réunion.")
    p.add_argument("verite", type=Path)
    p.add_argument("compte_rendu", type=Path)
    p.add_argument("--json", action="store_true", help="sortie pour un programme")
    p.add_argument("--voix", help='noms des voix, par exemple "0=Paul,1=Inès"')
    a = p.parse_args()
    voix = {int(n): nom.strip() for n, nom in (v.split("=") for v in a.voix.split(","))} if a.voix else None
    verite = Verite(json.loads(a.verite.read_text(encoding="utf-8")), voix)
    note = noter(verite, a.compte_rendu.read_text(encoding="utf-8", errors="replace"))
    if a.json:
        json.dump(note, sys.stdout, ensure_ascii=False, indent=2)
        print()
    else:
        afficher(note)


if __name__ == "__main__":
    main()
