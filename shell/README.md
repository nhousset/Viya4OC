# Scripts de comparaison SAS Viya 4 — `check-operator-diff.sh` & `check-siteconfig-diff.sh`

Ce dépôt contient **deux scripts Bash** qui préparent la mise à jour d'un déploiement **SAS Viya 4** vers un nouvel asset SAS. Ils comparent ce qui existe déjà dans votre dépôt Git (Bitbucket / `sas-deployment-generator`) avec les nouveaux fichiers fournis par SAS, puis produisent un **récapitulatif précis, ligne par ligne**, des actions à effectuer.

> 🔒 Par défaut, les deux scripts sont en **lecture seule** (aucun fichier modifié). Le script `check-siteconfig-diff.sh` propose en plus un mode **`--apply`** (opt-in) qui permet d'appliquer, modification par modification, les changements structurants dans le repo Git.

> 🎯 **Objectif commun** : vous donner une « liste de travaux » fiable (fichier + ligne + action) avant de toucher au dépôt, et vous éviter de écraser vos customisations locales.

| | `check-operator-diff.sh` | `check-siteconfig-diff.sh` |
|---|---|---|
| **Ce qu'il compare** | Le socle **Deployment Operator** (`operator-base/`, `operator-deploy/`) | La couche **site-config / kustomization** (`deploy/site-config/`) |
| **Question posée** | « Quelles lignes de l'operator dois-je mettre à jour ? » | « Quels YAML actifs doivent changer, et lesquels sont seulement des paramètres ? » |
| **Résultat clé** | Actions (remplacer/ajouter/supprimer) + **customisations à conserver** | **Tableau 1** (modifs structurantes) + **Tableau 2** (paramètres/variables) |
| **Rapport généré** | `diff_operator_YYYYMMDD_HHMMSS.log` | `diff_siteconfig_YYYYMMDD_HHMMSS.log` |

---

## Caractéristiques communes aux deux scripts

- **Lecture stricte par défaut** : aucun fichier de votre dépôt n'est modifié (sauf mode `--apply` de `check-siteconfig-diff.sh`, voir ci-dessous).
- **Chemin en argument ou interactif** : vous pouvez passer les chemins en paramètres, ou les saisir au clavier (autocomplétion par la touche `Tab`).
- **Option `--full`** : affiche en plus les diffs volumineux (CRD, blocs longs) directement à l'écran.
- **Option `--apply`** (siteconfig uniquement) : après les deux tableaux, propose d'appliquer ou non chaque modification **structurante** dans le repo Git (prévisualisation + vérification + sauvegarde).
- **Rapport horodaté** : toute la sortie détaillée est aussi écrite dans un fichier `.log` dans le répertoire courant (`/tmp` s'il n'est pas accessible).
- **Couleurs** : activées sur un terminal, désactivées automatiquement si la sortie est redirigée.
- **Basculez en aide** : `-h` ou `--help`.

### Prérequis

- `bash` récent (syntaxe `[ -t 1 ]`, `pipefail`).
- Outils POSIX standards : `diff`, `find`, `comm`, `grep`, `sed`, `awk`, `mktemp`, `date`.
- Un **asset SAS extrait** (décompressez d'abord les `.tgz` / `.tar.gz`).

---

## 1. `check-operator-diff.sh` — Socle Deployment Operator

### But
Comparer **l'arborescence et le contenu** du dépôt Bitbucket (votre socle `operator-deploy/operator-base`) avec le **nouvel asset SAS** de l'operator, puis générer un récapitulatif précis : **fichier + ligne + action**.

### Utilisation

```bash
./check-operator-diff.sh [--full] [CHEMIN_REPO_BITBUCKET] [CHEMIN_NOUVEL_ASSET]
```

Si vous ne passez pas les chemins, le script vous les demande un par un.

- `--full` : affiche l'intégralité des diffs volumineux (comme la CRD) **et** toutes leurs lignes détaillées à l'écran.
- `-h` / `--help` : affiche l'aide.

### Chemins attendus

Le script localise automatiquement la « base » dans chaque dossier :

- **Repo Bitbucket** : cherche `operator-deploy/operator-base` **ou** `operator-base`.
- **Nouvel asset** : cherche `deploy/operator-base` **ou** `operator-base`.

### Déroulé

1. **Saisie & validation** des deux chemins (normalisation des guillemets et du `~`).
2. **Arborescence** : fichiers ajoutés par SAS, fichiers supprimés par SAS, fichiers spécifiques à votre repo (à conserver).
3. **Aperçu versions & images** : extraction des `newTag:` / `newName:` / `image:` / `sas.com/version` des deux côtés.
4. **Diff `operator-base/`** (socle standard SAS) : comparaison fichier par fichier.
5. **Diff zone customisée** (`kustomization.yaml`, `site-config/`) : même mécanique, mais avec détection renforcée de vos customisations.
6. **Récapitulatif actionnable** :
   - **A)** Modifications à appliquer dans Bitbucket (remplacer / ajouter / supprimer, avec numéro de ligne).
   - **B)** **Customisations locales détectées — à CONSERVER telles quelles** (ne pas écraser).

### Comment il distingue « à mettre à jour » vs « à conserver »

Un hunk de diff est marqué **[CONSERVER]** s'il contient :

- Des **expressions Helm** : `{{ .Values... }}`, `{{ .Release... }}`, `{{ .Chart... }}`.
- Des **placeholders SAS non valorisés** : `{{ NAME-OF-NAMESPACE }}`.
- Des **références locales site-config** : `mirror.yaml`, transformers activés dans `kustomization.yaml`.

Tous les autres écarts sont listés en **action** (remplacer / ajouter / supprimer, ligne par ligne).

### Après l'avoir exécuté

1. Appliquez les **actions (A)** dans votre `operator-deploy/`.
2. Ne touchez **pas** aux blocs marqués **[CONSERVER] (B)**.
3. **Relancez `./run.sh`** (sur un poste avec `kustomize`) pour régénérer :
   - `operator.yaml`
   - `../chart/templates/sas/operator.yaml`

---

## 2. `check-siteconfig-diff.sh` — site-config & kustomization

### But
Aller plus loin que un simple `diff` :

1. Afficher la **version LTS (Cadence SAS Viya)** et la **config TLS** des deux côtés.
2. Lire `kustomization.yaml` (et ses sous-kustomizations) pour identifier les **YAML réellement utilisés** dans `site-config/` — et vérifier les chemins `sas-bases/`.
3. Comparer **uniquement ces YAML actifs** avec leurs équivalents dans la nouvelle release SAS.
4. Produire **deux tableaux** :
   - **Tableau 1** : modifications **STRUCTURANTES** à apporter.
   - **Tableau 2** : rappel des valeurs de **paramètres / variables** (non structurant).

### Utilisation

```bash
./check-siteconfig-diff.sh [--full] [--apply] [CHEMIN_GIT_DEPLOY_OU_SITE_CONFIG] [CHEMIN_NOUVEAUX_ASSETS]
```

- Le 1ᵉʳ chemin peut pointer vers `deploy/`, `deploy/site-config/`, `sas-deployment-generator/` ou la racine `viya/`.
- Le 2ᵉ chemin est le **référentiel d'assets** (contenant `sas-bases/` et/ou `site-config/`).
- `--full` : affiche aussi les diffs unifiés complets dans la section 3 (en plus des deux tableaux).
- `--apply` : **mode modification** — après les deux tableaux, propose d'appliquer ou non chaque modif structurante (voir ci-dessous).
- Valeurs par défaut intégrées (modifiables au clavier) :
  - Git : `/applis/viya4/covea.sas.viya.helm/viya/sas-deployment-generator/deploy/site-config`
  - Assets : `/applis/viya4/asset-2026-03/`

### Déroulé

1. **Résolution des chemins** : localisation du dossier `deploy/` contenant `kustomization.yaml` + `site-config/`, et du dossier d'assets (avec alerte si seule une `.tgz` est trouvée).
2. **Versions LTS & TLS** :
   - Détection de la **Cadence SAS** (`SAS_CADENCE_DISPLAY_NAME`, `SAS_CADENCE_NAME/VERSION/RELEASE`) via les `kustomization.yaml` et composants `sas-deployment-metadata`.
   - Détection des **composants TLS** (certframe, `TLSv1.x`, `MIN_TLS_VERSION`, …).
3. **Analyse de `kustomization.yaml`** (récursive) :
   - Compte les fichiers **ACTIFS** (référencés) vs **NON UTILISÉS** (commentés / orphelins).
   - **Alerte** sur les références `site-config/...` introuvables.
   - **Vérifie les chemins `sas-bases/...`** contre la nouvelle release : signale les `[DÉPLACÉ]` (avec suggestion) et `[SUPPRIMÉ]`.
4. **Comparaison des YAML actifs** :
   - Associe chaque YAML Git à son **template SAS** (matching par nom, puis **scoring** par `kind`/`name`/mots-clés si ambigu).
   - Classe chaque écart en **structurant** (Tableau 1) ou **paramètre/variable** (Tableau 2).
   - Les YAML 100% custom Git (sans équivalent SAS) sont listés comme **`[CUSTOM GIT / SANS TEMPLATE SAS]`** (à conserver).
5. **Affichage des deux tableaux** + synthèse finale.
6. **[opt-in `--apply`] Application interactive** des modifications structurantes (voir ci-dessous).

### Comment il classe « structurant » vs « paramètre »

- **Structurant (Tableau 1)** — ex. : `apiVersion`, `kind`, `group`, `version`, `op`, `fieldPath`, `target`, `behavior`, `effect`, `image`, `newName`, `newTag`, `mountPath`, `subPath`, `containerPort`, `path: /...` (JSON6902), sélecteurs `annotationSelector`/`labelSelector`.
- **Paramètre (Tableau 2)** — ex. : `value`, `storage`, `cpu`, `memory`, `replicas`, `namespace`, `host`, `port`, `url`, `schedule`, `retention`, `runAsUser`, etc.
- Un **placeholder SAS** (`{{ ... }}`) rempli d'une valeur locale est traité comme un paramètre **à conserver**, pas comme une erreur.

### Gravité des lignes (Tableau 1)

| Couleur | Niveau | Signification |
|---|---|---|
| 🔴 Rouge | **CRIT** | `kustomization.yaml` / schéma K8s / ajout SAS — à traiter en priorité |
| 🟠 Orange | **WARN** | Sélecteur / valeur à adapter |
| 🟡 Jaune | **INFO** | Ajout local à vérifier |

### Mode `--apply` : appliquer les modifs structurantes (interactif)

Avec `--apply`, **après** l'affichage des deux tableaux, le script passe en **mode modification** et vous propose, **une par une**, les modifications **structurantes** (Tableau 1) à appliquer dans le repo Git.

Pour chaque modification, vous voyez :
- l'**action** (REMPLACER le bloc / AJOUTER / SUPPRIMER / REMPLACER la chaîne) et le fichier concerné ;
- le contenu **Actuel (Git)** et le **Nouveau (SAS)** ;
- puis la question : `Appliquer ? [O]ui / [n]on / [a]Tout le reste / [q]uitter`.

**Sécurité intégrée :**
- 🔍 **Vérification** : avant écriture, le script confirme que le bloc actuel correspond bien à ce qui a été analysé (sinon → `[SAUTÉ]`, à faire manuellement).
- 💾 **Sauvegarde** : chaque fichier modifié est copié dans `apply_backups_YYYYMMDD_HHMMSS/` (fichier `.<nom>.bak-apply`) **avant** d'être réécrit.
- ⛔ **Chirurgical** : seules les lignes **structurantes** sont remplacées ; vos **paramètres/variables** (Tableau 2) ne sont **pas** écrasés.

**Ce qui est applicatable :**
- Remplacement / ajout / suppression de lignes YAML **structurantes** dans les fichiers actifs de `site-config/`.
- Remplacement des chemins **`sas-bases/…` `[DÉPLACÉ]`** dans les `kustomization.yaml` (suggestion appliquée).

**Ce qui reste manuel :**
- Les références **`[SUPPRIMÉ]`** de `sas-bases/` et les **références introuvables** (à créer/corriger vous-même).
- Les **paramètres/variables** (Tableau 2) — volontairement non appliqués (vos valeurs locales).

**Bilan** en fin de session : nombre d'actions **appliquées / sautées / refusées** + emplacement des sauvegardes. Pensez à vérifier avec `git diff` puis à relancer `./run.sh` (kustomize) si besoin.

> 💡 Conseil : lancez d'abord **sans** `--apply` pour lire le rapport, puis **avec** `--apply` pour appliquer ce que vous avez validé.

### Après l'avoir exécuté

1. Traitez d'abord le **Tableau 1** (modifs structurantes, par gravité CRIT → WARN → INFO) — soit manuellement, soit via `--apply`.
2. Utilisez le **Tableau 2** pour **rappeler/vérifier** vos valeurs (noms de namespace, hosts, storages…) sans les confondre avec des erreurs.
3. Corrigez les **`[DÉPLACÉ]` / `[SUPPRIMÉ]`** de `sas-bases/` détectés en section 2 (les `[DÉPLACÉ]` sont applicables via `--apply`).
4. Conservez les fichiers **`[CUSTOM GIT]`** tels quels.
5. Tout le détail (diffs unifiés inclus) est dans `diff_siteconfig_YYYYMMDD_HHMMSS.log`.

---

## Différences en une ligne

- **`check-operator-diff.sh`** → « **Quoi** mettre à jour dans l'operator, et **qu'est-ce que je dois garder** ? »
- **`check-siteconfig-diff.sh`** → « **Quels YAML actifs** changent (structure vs paramètre), et **où sont passés** mes `sas-bases` ? »

---

## Exemple de session

```bash
# 1) Mettre à jour l'operator (lecture seule)
./check-operator-diff.sh /chemin/vers/viya /chemin/vers/operator-2026.03

# 2) Vérifier la couche site-config / kustomization (lecture seule, pour lire le rapport)
./check-siteconfig-diff.sh \
    /applis/viya4/covea.sas.viya.helm/viya/sas-deployment-generator/deploy/site-config \
    /applis/viya4/asset-2026-03/

# 3) ... puis appliquer les modifs structurantes validées (interactif, o / n / a / q)
./check-siteconfig-diff.sh --apply \
    /applis/viya4/covea.sas.viya.helm/viya/sas-deployment-generator/deploy/site-config \
    /applis/viya4/asset-2026-03/

# 4) Vérifier le résultat, puis régénérer :
git diff
./run.sh
```

---

## Fichiers produits (dans le répertoire courant)

| Fichier | Provenance | Contenu |
|---|---|---|
| `diff_operator_YYYYMMDD_HHMMSS.log` | `check-operator-diff.sh` | Rapport complet : arborescence, versions, diffs unifiés, actions A/B |
| `diff_siteconfig_YYYYMMDD_HHMMSS.log` | `check-siteconfig-diff.sh` | Rapport complet : versions/TLS, YAML actifs, les deux tableaux, diffs unifiés |

> Ces rapports sont horodatés et ne s'écrasent pas : vous pouvez les archiver entre deux runs.

---

## Dépannage rapide

| Symptôme | Cause probable / action |
|---|---|
| `[ERREUR] Impossible de trouver 'operator-deploy/operator-base'` | Le chemin pointé n'est pas la racine attendue — indiquer le dossier parent contenant `operator-deploy/` (ou `operator-base/`). |
| `[ERREUR] Aucun fichier .yaml trouvé` (siteconfig) | Vous pointez sur une archive `.tgz` non extraite — décompressez d'abord l'asset SAS. |
| `[ALERTE] Références site-config introuvables` | Un chemin référencé dans `kustomization.yaml` n'existe pas dans Git — corriger la référence ou le fichier manquant. |
| `[DÉPLACÉ]` sur un chemin `sas-bases/...` | Le chemin a changé dans la nouvelle release — utiliser la **suggestion** proposée (applicable via `--apply`). |
| `[SAUTÉ] le bloc actuel ne correspond plus` (`--apply`) | Le fichier a changé depuis l'analyse (ou décalage de lignes) — appliquer manuellement en vous basant sur le rapport `.log`. |
| `apply_backups_.../` apparaît dans le repo | Ce sont les **sauvegardes** des fichiers modifiés par `--apply` — vérifiez avec `git diff` puis supprimez ce dossier une fois validé. |
| Sortie sans couleurs | Normal si vous redirigez (`> fichier`) — les codes ANSI sont désactivés automatiquement. |

---

*Par défaut, lecture seule, réversible, sans effet de bord. En mode `--apply`, chaque modification est prévisualisée, vérifiée et sauvegardée (`.bak-apply`) avant écriture. Pensez à vérifier avec `git diff` puis à relancer `./run.sh` (kustomize) après avoir appliqué les actions.*
