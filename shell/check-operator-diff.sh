#!/bin/bash
# ==============================================================================
# Script : check-operator-diff.sh
# Objectif : Détecter les différences (lecture seule) entre le dépôt Bitbucket
#            existant et les nouveaux assets SAS Viya 4 Deployment Operator,
#            puis générer un récapitulatif précis (fichier + ligne + action).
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
  --full    Affiche l'intégralité des diffs volumineux (comme la CRD)
            ainsi que toutes leurs lignes détaillées directement à l'écran.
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
    p="${p#"${p%%[![:space:]]*}"}"
    p="${p%"${p##*[![:space:]]}"}"
    p="${p%\"}"
    p="${p#\"}"
    p="${p%\'}"
    p="${p#\'}"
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

# Fichiers accumulateurs pour le récapitulatif final
RECAP_ACTIONS_SCREEN="$TMP_DIR/recap_actions_screen.txt"
RECAP_ACTIONS_FULL="$TMP_DIR/recap_actions_full.txt"
RECAP_KEEP="$TMP_DIR/recap_keep.txt"
: > "$RECAP_ACTIONS_SCREEN"
: > "$RECAP_ACTIONS_FULL"
: > "$RECAP_KEEP"

# Programme AWK d'analyse ligne par ligne des diffs POSIX
cat <<'EOF' > "$TMP_DIR/recap.awk"
function trim(s) {
    sub(/^[[:space:]]+/, "", s)
    sub(/[[:space:]]+$/, "", s)
    return s
}

function format_range(r,   n, arr) {
    n = split(r, arr, ",")
    if (n > 1) {
        return "lignes " arr[1] "-" arr[2]
    }
    return "ligne " r
}

function after_line(r,   n, arr) {
    n = split(r, arr, ",")
    return arr[n]
}

function flush_hunk(   i, all_old, all_new, is_keep, loc, o_trim, n_trim) {
    if (op == "") return

    all_old = ""
    for (i = 1; i <= old_count; i++) {
        all_old = all_old (i > 1 ? "\n" : "") old_lines[i]
    }
    all_new = ""
    for (i = 1; i <= new_count; i++) {
        all_new = all_new (i > 1 ? "\n" : "") new_lines[i]
    }

    # Détection des customisations propres au repo Bitbucket :
    # - Expressions Helm ({{ .Values... }}, {{ .Release... }}, {{ .Chart... }})
    # - Placeholders SAS non valorisés dans l'asset brut (ex: {{ NAME-OF-NAMESPACE }})
    # - Références locales site-config (mirror.yaml, transformers activés dans kustomization.yaml)
    is_keep = 0
    if (all_old ~ /[{][{][^}]*\.(Values|Release|Chart)\./) {
        is_keep = 1
    } else if (all_new ~ /[{][{][[:space:]]*[A-Z][A-Z0-9_-]*[[:space:]]*[}][}]/) {
        is_keep = 1
    } else if (is_custom_zone == "1" && file == "kustomization.yaml" && all_old ~ /site-config\// && (op == "d" || all_new ~ /^[[:space:]]*#/)) {
        is_keep = 1
    } else if (is_custom_zone == "1" && all_old ~ /mirror\.yaml/) {
        is_keep = 1
    }

    if (is_keep == 1) {
        keep_hunks++
        loc = (op == "a") ? ("après la ligne " after_line(old_range)) : format_range(old_range)
        if (old_count == 1 && new_count == 1) {
            print "  [CONSERVER] Fichier " file ", " loc " : garder « " trim(old_lines[1]) " » (ne pas remplacer par « " trim(new_lines[1]) " »)" >> keep_out
        } else if (op == "d" && old_count == 1) {
            print "  [CONSERVER] Fichier " file ", " loc " : garder « " trim(old_lines[1]) " »" >> keep_out
        } else {
            print "  [CONSERVER] Fichier " file ", " loc " : garder votre bloc customisé actuel :" >> keep_out
            for (i = 1; i <= old_count; i++) {
                print "        " old_lines[i] >> keep_out
            }
        }
    } else {
        action_hunks++
        if (op == "c") {
            loc = format_range(old_range)
            if (old_count == 1 && new_count == 1) {
                o_trim = trim(old_lines[1])
                n_trim = trim(new_lines[1])
                if (o_trim == n_trim) {
                    o_trim = old_lines[1]
                    n_trim = new_lines[1]
                }
                print "  * Fichier " file ", " loc " : remplacer « " o_trim " » par « " n_trim " »" >> action_out
            } else {
                print "  * Fichier " file ", " loc " : remplacer :" >> action_out
                print "      [Actuel dans Bitbucket]" >> action_out
                for (i = 1; i <= old_count; i++) {
                    print "        " old_lines[i] >> action_out
                }
                print "      [Par (nouvel asset SAS)]" >> action_out
                for (i = 1; i <= new_count; i++) {
                    print "        " new_lines[i] >> action_out
                }
            }
        } else if (op == "a") {
            loc = "après la ligne " after_line(old_range)
            if (new_count == 1) {
                print "  * Fichier " file ", " loc " : ajouter « " trim(new_lines[1]) " »" >> action_out
            } else {
                print "  * Fichier " file ", " loc " : ajouter les lignes suivantes :" >> action_out
                for (i = 1; i <= new_count; i++) {
                    print "        " new_lines[i] >> action_out
                }
            }
        } else if (op == "d") {
            loc = format_range(old_range)
            if (old_count == 1) {
                print "  * Fichier " file ", " loc " : supprimer « " trim(old_lines[1]) " »" >> action_out
            } else {
                print "  * Fichier " file ", " loc " : supprimer les lignes suivantes :" >> action_out
                for (i = 1; i <= old_count; i++) {
                    print "        " old_lines[i] >> action_out
                }
            }
        }
    }

    op = ""
    old_count = 0
    new_count = 0
}

BEGIN {
    op = ""
    old_count = 0
    new_count = 0
    action_hunks = 0
    keep_hunks = 0
}

/^[0-9]+(,[0-9]+)?[acd][0-9]+(,[0-9]+)?$/ {
    flush_hunk()
    if (index($0, "c") > 0) op = "c"
    else if (index($0, "a") > 0) op = "a"
    else if (index($0, "d") > 0) op = "d"
    split($0, parts, op)
    old_range = parts[1]
    new_range = parts[2]
    next
}

/^< / {
    old_lines[++old_count] = substr($0, 3)
    next
}

/^> / {
    new_lines[++new_count] = substr($0, 3)
    next
}

END {
    flush_hunk()
    print action_hunks "|" keep_hunks > stats_out
    if (action_hunks > 0) close(action_out)
    if (keep_hunks > 0) close(keep_out)
    close(stats_out)
}
EOF

# Initialisation du fichier de rapport complet (sans codes couleurs ANSI)
{
    echo "=============================================================================="
    echo "RAPPORT DE DIFFÉRENCES - SAS VIYA 4 DEPLOYMENT OPERATOR"
    echo "Date         : $(date '+%Y-%m-%d %H:%M:%S')"
    echo "Repo actuel  : $REPO_DEPLOY"
    echo "Nouvel asset : $NEW_DEPLOY"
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

# Compare un fichier commun, affiche le diff et alimente le récapitulatif ligne par ligne
analyze_file_diff() {
    local rel_path="$1"
    local is_custom="$2"
    local repo_file="$REPO_DEPLOY/$rel_path"
    local new_file="$NEW_DEPLOY/$rel_path"
    local udiff_tmp="$TMP_DIR/current.udiff"
    local ndiff_tmp="$TMP_DIR/current.ndiff"
    local file_actions="$TMP_DIR/file_actions.txt"
    local file_keep="$TMP_DIR/file_keep.txt"
    local file_stats="$TMP_DIR/file_stats.txt"

    if diff -u "$repo_file" "$new_file" > "$udiff_tmp" 2>&1; then
        echo -e "  ${C_GREEN}[IDENTIQUE]${C_RESET} $rel_path"
        echo "[IDENTIQUE] $rel_path" >> "$REPORT_FILE"
        return 0
    fi

    local lines added removed
    lines=$(wc -l < "$udiff_tmp" | tr -d ' ')
    added=$(grep -vE '^\+\+\+' "$udiff_tmp" | grep -cE '^\+' || true)
    removed=$(grep -vE '^---' "$udiff_tmp" | grep -cE '^-' || true)

    echo -e "  ${C_YELLOW}[MODIFIÉ]${C_RESET}   ${C_BOLD}$rel_path${C_RESET} (+${added} / -${removed} lignes)"
    {
        echo ""
        echo "--- [MODIFIÉ] $rel_path (+${added} / -${removed} lignes) ---"
        cat "$udiff_tmp"
        echo ""
    } >> "$REPORT_FILE"

    if [ "$SHOW_FULL" = true ] || [ "$lines" -le 150 ]; then
        sed 's/^/      /' "$udiff_tmp"
        echo ""
    else
        echo -e "      ${C_CYAN}(Diff volumineux de ${lines} lignes masqué ici -> détail dans $REPORT_FILE ou via --full)${C_RESET}"
    fi

    # Génération des instructions ligne par ligne à partir du diff standard
    diff "$repo_file" "$new_file" > "$ndiff_tmp" || true
    : > "$file_actions"
    : > "$file_keep"
    awk -v file="$rel_path" \
        -v is_custom_zone="$is_custom" \
        -v action_out="$file_actions" \
        -v keep_out="$file_keep" \
        -v stats_out="$file_stats" \
        -f "$TMP_DIR/recap.awk" "$ndiff_tmp"

    local action_hunks keep_hunks
    IFS='|' read -r action_hunks keep_hunks < "$file_stats"

    if [ -s "$file_actions" ]; then
        cat "$file_actions" >> "$RECAP_ACTIONS_FULL"
        if [ "$SHOW_FULL" = true ] || [ "$action_hunks" -le 30 ] || [ "$keep_hunks" -gt 0 ]; then
            cat "$file_actions" >> "$RECAP_ACTIONS_SCREEN"
        else
            echo "  * Fichier $rel_path : remplacer intégralement le fichier par $NEW_DEPLOY/$rel_path (${action_hunks} blocs modifiés — détail ligne par ligne dans $REPORT_FILE)" >> "$RECAP_ACTIONS_SCREEN"
        fi
    fi

    if [ -s "$file_keep" ]; then
        cat "$file_keep" >> "$RECAP_KEEP"
    fi

    return 1
}

echo -e "  Cible  (Repo Bitbucket) : ${C_CYAN}$REPO_DEPLOY${C_RESET}"
echo -e "  Source (Nouvel asset)   : ${C_CYAN}$NEW_DEPLOY${C_RESET}"
echo -e "  Rapport complet         : ${C_CYAN}$REPORT_FILE${C_RESET}"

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
        echo "  * Fichier $f : AJOUTER dans Bitbucket (copier depuis $NEW_DEPLOY/$f)" >> "$RECAP_ACTIONS_SCREEN"
        echo "  * Fichier $f : AJOUTER dans Bitbucket (copier depuis $NEW_DEPLOY/$f)" >> "$RECAP_ACTIONS_FULL"
    done < "$TMP_DIR/only_in_new.txt"
else
    echo "  (Aucun nouveau fichier)"
    echo "  (Aucun nouveau fichier)" >> "$REPORT_FILE"
fi

echo ""
echo -e "${C_BOLD}b) Fichiers présents uniquement dans votre repo :${C_RESET}"
echo -e "\nb) Fichiers présents uniquement dans le repo :" >> "$REPORT_FILE"
if [ -s "$TMP_DIR/only_in_repo.txt" ]; then
    while IFS= read -r f; do
        if [[ "$f" == operator-base/* ]]; then
            echo -e "  ${C_RED}- [OBSOLÈTE DANS OPERATOR-BASE]${C_RESET} $f (supprimé par SAS dans la nouvelle version)"
            echo "  - [OBSOLÈTE DANS OPERATOR-BASE] $f" >> "$REPORT_FILE"
            echo "  * Fichier $f : SUPPRIMER du dépôt Bitbucket (supprimé par SAS)" >> "$RECAP_ACTIONS_SCREEN"
            echo "  * Fichier $f : SUPPRIMER du dépôt Bitbucket (supprimé par SAS)" >> "$RECAP_ACTIONS_FULL"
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

echo -e "${C_BOLD}Dans votre repo Bitbucket actuel :${C_RESET}"
extract_version_info "$REPO_DEPLOY" | sed 's/^/  /' | tee -a "$REPORT_FILE"

echo ""
echo -e "${C_BOLD}Dans le nouvel asset SAS :${C_RESET}"
extract_version_info "$NEW_DEPLOY" | sed 's/^/  /' | tee -a "$REPORT_FILE"

# ------------------------------------------------------------------------------
# 4. Différences sur operator-base/ (Socle standard SAS)
# ------------------------------------------------------------------------------
section "3. SOCLE STANDARD SAS (operator-base/)"

grep '^operator-base/' "$TMP_DIR/common_files.txt" > "$TMP_DIR/common_base.txt" || true
while IFS= read -r f; do
    analyze_file_diff "$f" "0" || true
done < "$TMP_DIR/common_base.txt"

# ------------------------------------------------------------------------------
# 5. Différences sur kustomization.yaml & site-config/ (Zone customisée)
# ------------------------------------------------------------------------------
section "4. FICHIERS CUSTOMISÉS (kustomization.yaml & site-config/)"

grep -v '^operator-base/' "$TMP_DIR/common_files.txt" > "$TMP_DIR/common_custom.txt" || true
while IFS= read -r f; do
    analyze_file_diff "$f" "1" || true
done < "$TMP_DIR/common_custom.txt"

# ------------------------------------------------------------------------------
# 6. Récapitulatif actionnable des modifications à apporter dans Bitbucket
# ------------------------------------------------------------------------------
section "5. RÉCAPITULATIF DES MODIFICATIONS À APPORTER DANS BITBUCKET"

echo -e "${C_BOLD}${C_YELLOW}A) Modifications à appliquer dans votre dépôt Bitbucket :${C_RESET}"
echo "A) Modifications à appliquer dans votre dépôt Bitbucket :" >> "$REPORT_FILE"

if [ -s "$RECAP_ACTIONS_SCREEN" ]; then
    cat "$RECAP_ACTIONS_SCREEN"
    cat "$RECAP_ACTIONS_FULL" >> "$REPORT_FILE"
else
    echo -e "  ${C_GREEN}Aucune modification à reporter (les fichiers sont déjà à jour).${C_RESET}"
    echo "  Aucune modification à reporter." >> "$REPORT_FILE"
fi

if [ -s "$RECAP_KEEP" ]; then
    echo ""
    echo -e "${C_BOLD}${C_CYAN}B) Customisations locales détectées (À CONSERVER telles quelles dans Bitbucket) :${C_RESET}"
    cat "$RECAP_KEEP"
    {
        echo ""
        echo "B) Customisations locales détectées (À CONSERVER telles quelles dans Bitbucket) :"
        cat "$RECAP_KEEP"
    } >> "$REPORT_FILE"
fi

echo ""
echo -e "${C_BOLD}Note :${C_RESET} Une fois ces modifications reportées dans 'operator-deploy/', pensez à relancer"
echo -e "       ${C_CYAN}./run.sh${C_RESET} (sur un poste disposant de kustomize) pour mettre à jour"
echo -e "       'operator.yaml' et '../chart/templates/sas/operator.yaml'."
echo -e "${C_BOLD}Rapport complet enregistré dans :${C_RESET} ${C_CYAN}$REPORT_FILE${C_RESET}"
echo ""
