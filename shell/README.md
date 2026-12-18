# Outillage Git & Build CR — SAS Viya 4

Ensemble de scripts Bash interactifs permettant de sécuriser les opérations Git et d'automatiser la génération de la Custom Resource `SASDeployment` (`viya-sasdeployment.yaml`) pour le chart Helm **SAS Viya 4**.

Compatible avec :
- **Linux natif**
- **WSL (Windows Subsystem for Linux)**
- **Git Bash / MSYS2 / Cygwin**
- **Environnements conteneurisés / Rootless Podman** (gestion automatique des droits entre un dépôt Git appartenant à `root` et l'utilisateur `sas` du conteneur `sas-orchestration`)

---

## Structure du projet

| Fichier | Rôle |
| :--- | :--- |
| `sas_env.conf` | Fichier de configuration centralisant l'image `sas-orchestration`, la licence `.jwt`, le certificat CA, la cadence SAS et le chemin cible dans le chart Helm. |
| `common.sh` | Bibliothèque partagée (couleurs, logs, validations Git, protection de la branche `master`, gestion de `safe.directory`). |
| `sas_build_cr.sh` | Génère la CR `SASDeployment` via Podman (dans un espace temporaire `/tmp`), injecte le Secret Kubernetes de licence et copie le résultat dans le chart Helm. |
| `sas_check_cr.sh` | Contrôle la syntaxe YAML complète de la CR (et des fichiers YAML/Kustomize embarqués dans `userContent`, avec prise en charge des balises Helm `{{ ... }}`), affiche les informations de cadence et les différences Git (`HEAD` et `origin/master`). |
| `sas_add_cr.sh` | Ajoute, commite et pousse **uniquement** le fichier CR (`../chart/templates/sas/viya-sasdeployment.yaml`). |
| `git_change_branch.sh` | Menu interactif pour basculer sur une branche existante (locale ou distante) ou créer une nouvelle branche de travail. |
| `git_status.sh` | Affiche un état synthétique du dépôt (fichiers modifiés, stagés, non suivis et commits en attente de push). |
| `git_add.sh` | Affiche les informations et le `diff` d'un ou plusieurs fichiers avant de les ajouter à l'index Git. |
| `git_commit.sh` | Crée un commit après vérification des fichiers stagés et confirmation interactive. |
| `git_push.sh` | Affiche la liste détaillée des commits et des fichiers impactés avant de pousser vers `origin/<branche>`. |
| `.gitattributes` | Force l'encodage des fins de lignes en `LF` (`\n`) sur tous les scripts `.sh`, `.conf` et fichiers YAML. |

---

## Configuration (`sas_env.conf`)

Lors d'un renouvellement de licence, d'un changement d'image `sas-orchestration` ou d'une montée de cadence SAS Viya, modifiez uniquement `sas_env.conf` :

```bash
# Image d'orchestration SAS Viya 4
IMAGE="docker.pic.covea.priv/viya-4-x64_oci_linux_2-docker/sas-orchestration:1.147.1-20251124.1764004273016"

# Certificats et licence
CERT="SASViyaV4_9D1JN9_certs.zip"
CACERT="/cwd/CA-COVEA-chain.pem"
JWT="SASViyaV4_9D1JN9_1_lts_2025.09_license_1765449939311.jwt"

# Paramètres de cadence SAS
CADENCE_NAME="lts"
CADENCE_VERSION="2025.09"

# Registries et dépôts
IMAGE_REGISTRY="docker.pic.covea.priv"
REPOSITORY_WAREHOUSE="https://pic.covea.priv/artifactory/sas-download"

# Fichier cible dans le chart Helm
CR_TARGET_FILE="../chart/templates/sas/viya-sasdeployment.yaml"

# Secret Kubernetes contenant la licence
K8S_LICENSE_SECRET_NAME="sas-viya"
K8S_LICENSE_SECRET_KEY="license"
```

---

## Workflow d'utilisation recommandé

### 1. Se positionner sur une branche de travail
Toutes les opérations d'écriture et de build sont **bloquées sur `master`**. Commencez par sélectionner ou créer votre branche :

```bash
./git_change_branch.sh
```
- Choisissez un numéro pour basculer sur une branche existante.
- Tapez `N` pour créer une nouvelle branche locale.
- Tapez `Q` pour quitter.

---

### 2. Générer la Custom Resource (`SASDeployment`)
Après avoir modifié vos fichiers dans `deploy/` (ex. `deploy/kustomization.yaml` ou `deploy/site-config/`), lancez le build :

```bash
# Génération standard (sans cadenceRelease spécifique)
./sas_build_cr.sh

# Génération avec une cadenceRelease précise
./sas_build_cr.sh 20261001.1790885427341

# Forcer le mode Linux (sans conversion de chemin cygpath)
./sas_build_cr.sh linux
./sas_build_cr.sh linux 20261001.1790885427341
```

#### Ce que fait `sas_build_cr.sh` automatiquement :
1. **Vérification Git** : contrôle que vous n'êtes pas sur `master` et demande confirmation de la branche active.
2. **Espace temporaire `/tmp`** : crée un dossier `/tmp/sas-build-cr.XXXXXX`, y copie `deploy/`, le certificat CA et le fichier `.jwt` sans conserver le propriétaire `root`, puis applique les droits `777` (`a+rwX`). Cela permet au compte `sas` à l'intérieur du conteneur Podman d'accéder aux fichiers sans erreur `Permission denied`.
3. **Nettoyage & Contrôle** : supprime les fichiers `.bak` et compare les fichiers déclarés dans `deploy/kustomization.yaml` avec ceux présents dans `deploy/site-config/`.
4. **Exécution Podman** : lance `sas-orchestration create sas-deployment-cr` depuis `/tmp` et compare le fichier généré avec la version précédente (`diff -u`).
5. **Post-traitement YAML & Secret Kubernetes** : extrait le document `apiVersion: orchestration.sas.com/v1alpha1` et remplace la licence en clair par la référence au Secret Kubernetes (`secretKeyRef: sas-viya`).
6. **Mise à jour du chart Helm** : copie le fichier final vers `../chart/templates/sas/viya-sasdeployment.yaml` et nettoie automatiquement le répertoire `/tmp/sas-build-cr.XXXXXX`.

---

### 3. Vérifier, commiter et pousser la CR générée
Pour inspecter les différences apportées au fichier `../chart/templates/sas/viya-sasdeployment.yaml` (ainsi que sa `cadenceVersion` / `cadenceRelease`) et **valider la syntaxe YAML** (structure du `SASDeployment`, clés dupliquées, expressions Helm `{{ ... }}`, ainsi que tous les fichiers `.yaml` et `PatchTransformer` embarqués dans `spec.userContent`) :

```bash
./sas_check_cr.sh

# Ou uniquement le contrôle de syntaxe YAML (sans afficher le git diff) :
./sas_check_cr.sh --yaml-only
```

Pour commiter et pousser **uniquement** le fichier `../chart/templates/sas/viya-sasdeployment.yaml` :

```bash
./sas_add_cr.sh
# Ou directement avec un message de commit :
./sas_add_cr.sh "Mise à jour de la CR SASDeployment"
```

---

### 4. Gérer les autres fichiers Git (`deploy/`, `site-config/`, etc.)

1. **Vérifier l'état du dépôt :**
   ```bash
   ./git_status.sh
   ```
2. **Ajouter un ou plusieurs fichiers à l'index (avec prévisualisation du `diff`) :**
   ```bash
   ./git_add.sh deploy/kustomization.yaml deploy/site-config/mon-patch.yaml
   ```
3. **Créer un commit :**
   ```bash
   ./git_commit.sh
   # Ou directement :
   ./git_commit.sh "Ajout du patch site-config"
   ```
4. **Pousser la branche vers `origin` :**
   ```bash
   ./git_push.sh
   ```

---

## Garde-fous et sécurités intégrées

- **Protection de `master`** : aucun script (`git_add.sh`, `git_commit.sh`, `git_push.sh`, `sas_add_cr.sh`, `sas_build_cr.sh`) ne permet d'agir directement sur `master`.
- **Gestion `safe.directory` Git** : si le dépôt appartient à `root` et que les scripts sont exécutés avec un autre utilisateur (ex. `sas`), `common.sh` configure automatiquement `safe.directory` pour éviter l'erreur `fatal: detected dubious ownership in repository`.
- **Nettoyage automatique** : le dossier temporaire créé dans `/tmp` lors du build Podman est systématiquement supprimé à la sortie du script (`trap EXIT`), même en cas d'erreur ou d'interruption (`Ctrl+C`).
