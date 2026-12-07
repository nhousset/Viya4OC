#!/bin/bash
# ==============================================================================
# Script : check-operator-diff.sh
# Objectif : Détecter les différences (lecture seule) entre le dépôt Bitbucket
#            existant et les nouveaux assets SAS Viya 4 Deployment Operator.
# Usage    : ./check-operator-diff.sh [--full]
# ==============================================================================

set -uo pipefail

# Couleurs (désactivées automatiquement si la sortie est redirigée)
if [ -t 1 ]; then
    C_RESET="\033[0m"
    C_BOLD="\033[1m"
    C_BLUE="\033[1;34m"
    C_GREEN="\033[1;32m"
    C_YELLOW="\033[1;33m"
    C_RED="\033[1;31m"
    C_CYAN="\033[0;36m"
else
    C_RESET=""
    C_BOLD=""
    C_BLUE=""
    C_GREEN=""
    C_YELLOW=""
    C_RED=""
    C_CYAN=""
fi

usage() {
    cat <<EOF
Usage: $0 [--full] [CHEMIN_REPO_BITBUCKET] [CHEMIN_NOUVEL_ASSET]

Si les chemins ne sont pas passés en arguments, le script les demande
interactivement (avec autocomplétion via la touche Tab).

Options :
  --full    Affiche l'intégralité des diffs volumineux (>150 lignes, comme la CRD)
            directement dans le terminal.
  -h|--help Affiche cette aide.

Note : Ce script est strictement en LECTURE SEULE sur vos dossiers.
       Un rapport complet est généré dans diff_operator_YYYYMMDD_HHMMSS.log
EOF
    exit 0
}

SHOW_FULL=false
RAW_REPO_DIR=""
RAW_NEW_DIR=""

for arg in "$@"; do
    case "$arg" in
        --full)
            SHOW_FULL=true
            ;;
        -h|--help)
            usage
            ;;
        *)
            if [ -z "$RAW_REPO_DIR" ]; then
                RAW_REPO_DIR="$arg"
            elif [ -z "$RAW_NEW_DIR" ]; then
                RAW_NEW_DIR="$arg"
            fi
            ;;
    esac
done

# Nettoyage des guillemets éventuels et expansion du '~' saisi au clavier
normalize_path() {
    local p="$1"
    # Supprime les espaces de début/fin et guillemets éventuels
    p="${p#"${p%%[![:space:]]*}"}"
    p="${p%"${p##*[![:space:]]}"}"
    p="${p%\"}"
    p="${p#\"}"
    p="${p%\'}"
    p="${p#\'}"
    # Expansion de ~ vers $HOME
    p="${p/#\~/$HOME}"
    printf '%s' "$p"
}

echo -e "${C_BOLD}==============================================================================${C_RESET}"
echo -e "${C_BOLD}   Comparaison SAS Viya 4 Deployment Operator (Mode Lecture Seule)${C_RESET}"
echo -e "${C_BOLD}==============================================================================${C_RESET}"

# ------------------------------------------------------------------------------
# 1. Saisie interactive et validation des chemins
# ------------------------------------------------------------------------------

# a) Chemin du dépôt Bitbucket
while true; do
    if [ -z "$RAW_REPO_DIR" ]; then
        echo ""
        echo -e "${C_CYAN}1) Indiquez le chemin du dépôt Bitbucket (ex: /chemin/vers/viya ou .../viya/operator-deploy) :${C_RESET}"
        read -e -r -p "   Path Bitbucket > " RAW_REPO_DIR || exit 1
    fi
    RAW_REPO_DIR="$(normalize_path "$RAW_REPO_DIR")"

    if [ -z "$RAW_REPO_DIR" ]; then
        echo -e "   ${C_YELLOW}[!] Veuillez saisir un chemin.${C_RESET}"
        continue
    fi
    if [ ! -d "$RAW_REPO_DIR" ]; then
        echo -e "   ${C_RED}[ERREUR] Ce dossier n'existe pas ou n'est pas accessible : $RAW_REPO_DIR${C_RESET}"
        RAW_REPO_DIR=""
        continue
    fi
    if [ -d "$RAW_REPO_DIR/operator-deploy/operator-base" ]; then
        REPO_DEPLOY="$(cd "$RAW_REPO_DIR/operator-deploy" && pwd)"
        break
    elif [ -d "$RAW_REPO_DIR/operator-base" ]; then
        REPO_DEPLOY="$(cd "$RAW_REPO_DIR" && pwd)"
        break
    else
        echo -e "   ${C_RED}[ERREUR] Impossible de trouver 'operator-deploy/operator-base' ou 'operator-base' dans : $RAW_REPO_DIR${C_RESET}"
        RAW_REPO_DIR=""
    fi
done

# b) Chemin contenant les nouveaux assets SAS
while true; do
    if [ -z "$RAW_NEW_DIR" ]; then
        echo ""
        echo -e "${C_CYAN}2) Indiquez le chemin contenant les nouveaux assets SAS (ex: /chemin/vers/operator-2026.03_20261207) :${C_RESET}"
        read -e -r -p "   Path Nouveaux Assets > " RAW_NEW_DIR || exit 1
    fi
    RAW_NEW_DIR="$(normalize_path "$RAW_NEW_DIR")"

    if [ -z "$RAW_NEW_DIR" ]; then
        echo -e "   ${C_YELLOW}[!] Veuillez saisir un chemin.${C_RESET}"
        continue
    fi
    if [ ! -d "$RAW_NEW_DIR" ]; then
        echo -e "   ${C_RED}[ERREUR] Ce dossier n'existe pas ou n'est pas accessible : $RAW_NEW_DIR${C_RESET}"
        RAW_NEW_DIR=""
        continue
    fi
    if [ -d "$RAW_NEW_DIR/deploy/operator-base" ]; then
        ASSET_ROOT="$(cd "$RAW_NEW_DIR" && pwd)"
        NEW_DEPLOY="$ASSET_ROOT/deploy"
        break
    elif [ -d "$RAW_NEW_DIR/operator-base" ]; then
        NEW_DEPLOY="$(cd "$RAW_NEW_DIR" && pwd)"
        ASSET_ROOT="$(dirname "$NEW_DEPLOY")"
        break
    else
        echo -e "   ${C_RED}[ERREUR] Impossible de trouver 'deploy/operator-base' ou 'operator-base' dans : $RAW_NEW_DIR${C_RESET}"
        RAW_NEW_DIR=""
    fi
done
echo ""

if [ -w "$(pwd)" ]; then
    REPORT_FILE="$(pwd)/diff_operator_$(date +%Y%m%d_%H%M%S).log"
else
    REPORT_FILE="/tmp/diff_operator_$(date +%Y%m%d_%H%M%S).log"
fi
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Initialisation du fichier de rapport complet (sans codes couleurs ANSI)
{
    echo "=============================================================================="
    echo "RAPPORT DE DIFFÉRENCES - SAS VIYA 4 DEPLOYMENT OPERATOR"
    echo "Date         : $(date '+%Y-%m-%d %H:%M:%S')"
    echo "Nouvel asset : $NEW_DEPLOY"
    echo "Repo actuel  : $REPO_DEPLOY"
    echo "=============================================================================="
    echo ""
} > "$REPORT_FILE"

section() {
    echo ""
    echo -e "${C_BLUE}==============================================================================${C_RESET}"
    echo -e "${C_BLUE}$1${C_RESET}"
    echo -e "${C_BLUE}==============================================================================${C_RESET}"
    {
        echo ""
        echo "=============================================================================="
        echo "$1"
        echo "=============================================================================="
    } >> "$REPORT_FILE"
}

# Fonction d'affichage d'un diff unifié entre 2 fichiers (ancien = repo, nouveau = asset)
print_file_diff() {
    local rel_path="$1"
    local repo_file="$REPO_DEPLOY/$rel_path"
    local new_file="$NEW_DEPLOY/$rel_path"
    local diff_tmp="$TMP_DIR/current.diff"

    if diff -u "$repo_file" "$new_file" > "$diff_tmp" 2>&1; then
        echo -e "  ${C_GREEN}[IDENTIQUE]${C_RESET} $rel_path"
        echo "[IDENTIQUE] $rel_path" >> "$REPORT_FILE"
        return 0
    else
        local lines added removed
        lines=$(wc -l < "$diff_tmp" | tr -d ' ')
        added=$(grep -vE '^\+\+\+' "$diff_tmp" | grep -cE '^\+' || true)
        removed=$(grep -vE '^---' "$diff_tmp" | grep -cE '^-' || true)

        echo -e "  ${C_YELLOW}[MODIFIÉ]${C_RESET}   ${C_BOLD}$rel_path${C_RESET} (+${added} / -${removed} lignes)"
        {
            echo ""
            echo "--- [MODIFIÉ] $rel_path (+${added} / -${removed} lignes) ---"
            cat "$diff_tmp"
            echo ""
        } >> "$REPORT_FILE"

        if [ "$SHOW_FULL" = true ] || [ "$lines" -le 150 ]; then
            sed 's/^/      /' "$diff_tmp"
            echo ""
        else
            echo -e "      ${C_CYAN}(Diff volumineux de ${lines} lignes masqué à l'écran -> complet dans $REPORT_FILE, ou relancez avec --full)${C_RESET}"
        fi
        return 1
    fi
}

echo -e "${C_BOLD}Analyse comparative SAS Viya 4 Operator (Lecture seule)${C_RESET}"
echo -e "  Source (Nouvel asset) : ${C_CYAN}$NEW_DEPLOY${C_RESET}"
echo -e "  Cible  (Repo actuel)  : ${C_CYAN}$REPO_DEPLOY${C_RESET}"
echo -e "  Rapport complet       : ${C_CYAN}$REPORT_FILE${C_RESET}"

# ------------------------------------------------------------------------------
# 2. Comparaison de l'arborescence des fichiers
# ------------------------------------------------------------------------------
section "1. ARBORESCENCE : FICHIERS AJOUTÉS / SUPPRIMÉS / SPÉCIFIQUES AU REPO"

(cd "$NEW_DEPLOY" && find . -type f | sed 's|^\./||' | sort) > "$TMP_DIR/new_files.txt"
(cd "$REPO_DEPLOY" && find . -type f ! -name "*.bak" ! -name "*.previous" | sed 's|^\./||' | sort) > "$TMP_DIR/repo_files.txt"

comm -23 "$TMP_DIR/new_files.txt" "$TMP_DIR/repo_files.txt" > "$TMP_DIR/only_in_new.txt"
comm -13 "$TMP_DIR/new_files.txt" "$TMP_DIR/repo_files.txt" > "$TMP_DIR/only_in_repo.txt"
comm -12 "$TMP_DIR/new_files.txt" "$TMP_DIR/repo_files.txt" > "$TMP_DIR/common_files.txt"

echo -e "${C_BOLD}a) Nouveaux fichiers fournis par SAS (absents de votre repo) :${C_RESET}"
echo "a) Nouveaux fichiers fournis par SAS (absents du repo) :" >> "$REPORT_FILE"
if [ -s "$TMP_DIR/only_in_new.txt" ]; then
    while IFS= read -r f; do
        echo -e "  ${C_GREEN}+ [NOUVEAU SAS]${C_RESET} $f"
        echo "  + [NOUVEAU SAS] $f" >> "$REPORT_FILE"
    done < "$TMP_DIR/only_in_new.txt"
else
    echo "  (Aucun nouveau fichier)"
    echo "  (Aucun nouveau fichier)" >> "$REPORT_FILE"
fi

echo ""
echo -e "${C_BOLD}b) Fichiers présents uniquement dans votre repo :${C_RESET}"
echo -e "\nFichiers présents uniquement dans le repo :" >> "$REPORT_FILE"
if [ -s "$TMP_DIR/only_in_repo.txt" ]; then
    while IFS= read -r f; do
        if [[ "$f" == operator-base/* ]]; then
            echo -e "  ${C_RED}- [OBSOLÈTE DANS OPERATOR-BASE]${C_RESET} $f (supprimé par SAS dans la nouvelle version)"
            echo "  - [OBSOLÈTE DANS OPERATOR-BASE] $f" >> "$REPORT_FILE"
        else
            echo -e "  ${C_CYAN}* [CUSTOM / OUTIL REPO]${C_RESET}         $f (spécifique à votre dépôt -> à conserver)"
            echo "  * [CUSTOM / OUTIL REPO]         $f" >> "$REPORT_FILE"
        fi
    done < "$TMP_DIR/only_in_repo.txt"
else
    echo "  (Aucun fichier spécifique)"
    echo "  (Aucun fichier spécifique)" >> "$REPORT_FILE"
fi

# ------------------------------------------------------------------------------
# 3. Aperçu rapide des versions / images
# ------------------------------------------------------------------------------
section "2. APERÇU RAPIDE DES VERSIONS & IMAGES DOCKER"

extract_version_info() {
    local base_dir="$1"
    grep -rnE "newTag:|newName:|image:|sas\.com/version" "$base_dir/operator-base" 2>/dev/null | sed "s|$base_dir/||" || true
}

echo -e "${C_BOLD}Dans votre repo actuel :${C_RESET}"
extract_version_info "$REPO_DEPLOY" | sed 's/^/  /' | tee -a "$REPORT_FILE"

echo ""
echo -e "${C_BOLD}Dans le nouvel asset SAS :${C_RESET}"
extract_version_info "$NEW_DEPLOY" | sed 's/^/  /' | tee -a "$REPORT_FILE"

# ------------------------------------------------------------------------------
# 4. Différences sur operator-base/ (Socle standard SAS)
# ------------------------------------------------------------------------------
section "3. SOCLE STANDARD SAS (operator-base/) - À METTRE À JOUR"

grep '^operator-base/' "$TMP_DIR/common_files.txt" > "$TMP_DIR/common_base.txt" || true
BASE_MOD_COUNT=0
while IFS= read -r f; do
    if ! print_file_diff "$f"; then
        BASE_MOD_COUNT=$((BASE_MOD_COUNT + 1))
    fi
done < "$TMP_DIR/common_base.txt"

# ------------------------------------------------------------------------------
# 5. Différences sur kustomization.yaml & site-config/ (Zone customisée)
# ------------------------------------------------------------------------------
section "4. FICHIERS POTENTIELLEMENT CUSTOMISÉS (kustomization.yaml & site-config/)"
echo -e "${C_YELLOW}Attention : Ces fichiers contiennent vos adaptations locales (namespace, mirror.yaml, etc.).${C_RESET}"
echo -e "${C_YELLOW}Ne les écrasez pas brutalement : vérifiez si SAS a modifié la structure de leurs exemples.${C_RESET}"
echo ""

grep -v '^operator-base/' "$TMP_DIR/common_files.txt" > "$TMP_DIR/common_custom.txt" || true
CUSTOM_MOD_COUNT=0
while IFS= read -r f; do
    if ! print_file_diff "$f"; then
        CUSTOM_MOD_COUNT=$((CUSTOM_MOD_COUNT + 1))
    fi
done < "$TMP_DIR/common_custom.txt"

# ------------------------------------------------------------------------------
# 6. Vérification de cohérence du repo actuel + Simulation Kustomize à blanc
# ------------------------------------------------------------------------------
section "5. VÉRIFICATION DU CHART HELM & SIMULATION KUSTOMIZE (DRY-RUN)"

CHART_OPERATOR_YAML="$REPO_DEPLOY/../chart/templates/sas/operator.yaml"
if [ -f "$REPO_DEPLOY/operator.yaml" ] && [ -f "$CHART_OPERATOR_YAML" ]; then
    if diff -q "$REPO_DEPLOY/operator.yaml" "$CHART_OPERATOR_YAML" >/dev/null 2>&1; then
        echo -e "  ${C_GREEN}[OK]${C_RESET} operator-deploy/operator.yaml et ../chart/templates/sas/operator.yaml sont actuellement identiques."
        echo "[OK] operator.yaml et ../chart/templates/sas/operator.yaml sont identiques." >> "$REPORT_FILE"
    else
        echo -e "  ${C_YELLOW}[ATTENTION]${C_RESET} Écart existant entre operator-deploy/operator.yaml et ../chart/templates/sas/operator.yaml !"
        echo "[ATTENTION] Écart existant entre operator.yaml et ../chart/templates/sas/operator.yaml !" >> "$REPORT_FILE"
    fi
fi

if command -v kustomize >/dev/null 2>&1; then
    echo ""
    echo -e "${C_BOLD}Simulation de 'kustomize build' en répertoire temporaire (sans modifier le repo)...${C_RESET}"
    SIM_DIR="$TMP_DIR/sim_operator_deploy"
    cp -r "$REPO_DEPLOY" "$SIM_DIR"
    rm -rf "$SIM_DIR/operator-base"
    cp -r "$NEW_DEPLOY/operator-base" "$SIM_DIR/operator-base"

    if kustomize build "$SIM_DIR" -o "$TMP_DIR/operator.yaml.simulated" 2>"$TMP_DIR/kustomize_err.txt"; then
        echo -e "  ${C_GREEN}[SUCCÈS]${C_RESET} 'kustomize build' compile sans erreur avec le nouveau operator-base + votre site-config actuel !"
        echo "[SUCCÈS] Simulation kustomize build réussie." >> "$REPORT_FILE"

        if [ -f "$REPO_DEPLOY/operator.yaml" ]; then
            if diff -u "$REPO_DEPLOY/operator.yaml" "$TMP_DIR/operator.yaml.simulated" > "$TMP_DIR/sim_operator.diff" 2>&1; then
                echo -e "  ${C_GREEN}[IDENTIQUE]${C_RESET} Le manifeste operator.yaml généré est strictement identique à l'actuel."
            else
                sim_added=$(grep -vE '^\+\+\+' "$TMP_DIR/sim_operator.diff" | grep -cE '^\+' || true)
                sim_removed=$(grep -vE '^---' "$TMP_DIR/sim_operator.diff" | grep -cE '^-' || true)
                echo -e "  ${C_YELLOW}[DIFFÉRENCES MANIFESTE FINAL]${C_RESET} operator.yaml généré : +${sim_added} / -${sim_removed} lignes par rapport à l'actuel."
                {
                    echo ""
                    echo "--- DIFF SIMULATION KUSTOMIZE BUILD (operator.yaml actuel vs simulé) ---"
                    cat "$TMP_DIR/sim_operator.diff"
                } >> "$REPORT_FILE"
                echo -e "      ${C_CYAN}(Le diff complet du operator.yaml simulé a été ajouté à la fin de $REPORT_FILE)${C_RESET}"
            fi
        fi
    else
        echo -e "  ${C_RED}[ÉCHEC KUSTOMIZE]${C_RESET} Votre kustomization.yaml / site-config nécessite une adaptation pour la nouvelle version :"
        sed 's/^/      /' "$TMP_DIR/kustomize_err.txt"
        {
            echo "[ÉCHEC KUSTOMIZE] Erreur lors de la simulation :"
            cat "$TMP_DIR/kustomize_err.txt"
        } >> "$REPORT_FILE"
    fi
else
    echo -e "  ${C_CYAN}[INFO] Commande 'kustomize' non trouvée dans le PATH : simulation de build ignorée.${C_RESET}"
fi

# ------------------------------------------------------------------------------
# 7. Résumé final
# ------------------------------------------------------------------------------
section "RÉSUMÉ"
echo -e "  - Fichiers 'operator-base/' modifiés   : ${C_BOLD}${BASE_MOD_COUNT}${C_RESET}"
echo -e "  - Fichiers 'kustomization/site-config' : ${C_BOLD}${CUSTOM_MOD_COUNT}${C_RESET} avec écarts (incluant vos customisations)"
echo -e "  - Rapport détaillé sauvegardé dans     : ${C_BOLD}${REPORT_FILE}${C_RESET}"
echo ""
