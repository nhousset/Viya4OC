#!/bin/bash
# ==============================================================================
# Script : check-siteconfig-diff.sh
# Objectif :
#   1) Afficher la version LTS (Cadence SAS Viya) et la config TLS dans le repo
#      Git (viya/sas-deployment-generator/) et dans le nouveau référentiel d'assets.
#   2) Lire kustomization.yaml (et sous-kustomizations) pour identifier les YAML
#      réellement utilisés dans site-config/ (et vérifier les chemins sas-bases/).
#   3) Comparer ces YAML actifs avec les nouveaux YAML (site-config ou sas-bases)
#      de la nouvelle release SAS et produire un récapitulatif ligne par ligne.
#
# Usage : ./check-siteconfig-diff.sh [--full]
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
Usage: $0 [--full] [CHEMIN_GIT_DEPLOY_OU_SITE_CONFIG] [CHEMIN_NOUVEAUX_ASSETS]

Si les chemins ne sont pas passés en arguments, le script les demande
interactivement (avec autocomplétion via la touche Tab).

Arguments optionnels :
  CHEMIN_GIT_DEPLOY_OU_SITE_CONFIG  Chemin vers deploy/, deploy/site-config/,
                                    sas-deployment-generator/ ou la racine viya/
  CHEMIN_NOUVEAUX_ASSETS            Chemin vers le nouveau référentiel d'assets
                                    (contenant sas-bases/ et/ou site-config/)

Options :
  --full    Affiche l'intégralité des diffs et toutes les lignes [CONSERVER]
            directement à l'écran.
  -h|--help Affiche cette aide.

Note : Ce script est strictement en LECTURE SEULE.
       Un rapport complet est enregistré dans diff_siteconfig_YYYYMMDD_HHMMSS.log
EOF
    exit 0
}

SHOW_FULL=false
RAW_GIT_DIR=""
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
            if [ -z "$RAW_GIT_DIR" ]; then
                RAW_GIT_DIR="$arg"
            elif [ -z "$RAW_NEW_DIR" ]; then
                RAW_NEW_DIR="$arg"
            fi
            ;;
    esac
done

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

find_kust_file() {
    local d="$1"
    if [ -f "$d/kustomization.yaml" ]; then
        printf '%s' "$d/kustomization.yaml"
    elif [ -f "$d/kustomization.yml" ]; then
        printf '%s' "$d/kustomization.yml"
    elif [ -f "$d/Kustomization" ]; then
        printf '%s' "$d/Kustomization"
    else
        printf '%s' ""
    fi
}

echo -e "${C_BOLD}==============================================================================${C_RESET}"
echo -e "${C_BOLD}   Comparaison SAS Viya 4 site-config & kustomization (Mode Lecture Seule)${C_RESET}"
echo -e "${C_BOLD}==============================================================================${C_RESET}"

# ------------------------------------------------------------------------------
# 1. Saisie interactive et résolution des deux chemins
# ------------------------------------------------------------------------------

# a) Chemin Git (site-config / deploy / sas-deployment-generator / viya)
while true; do
    if [ -z "$RAW_GIT_DIR" ]; then
        echo ""
        echo -e "${C_CYAN}1) Indiquez le chemin Git (ex: .../sas-deployment-generator/deploy ou .../deploy/site-config) :${C_RESET}"
        read -e -r -p "   Path Source Git > " RAW_GIT_DIR || exit 1
    fi
    RAW_GIT_DIR="$(normalize_path "$RAW_GIT_DIR")"

    if [ -z "$RAW_GIT_DIR" ]; then
        echo -e "   ${C_YELLOW}[!] Veuillez saisir un chemin.${C_RESET}"
        continue
    fi
    if [ ! -d "$RAW_GIT_DIR" ]; then
        echo -e "   ${C_RED}[ERREUR] Ce dossier n'existe pas ou n'est pas accessible : $RAW_GIT_DIR${C_RESET}"
        RAW_GIT_DIR=""
        continue
    fi

    DEPLOY_DIR=""
    # Cas 1 : l'utilisateur pointe directement sur site-config/
    if [ "$(basename "$RAW_GIT_DIR")" = "site-config" ] && [ -n "$(find_kust_file "$(dirname "$RAW_GIT_DIR")")" ]; then
        DEPLOY_DIR="$(cd "$(dirname "$RAW_GIT_DIR")" && pwd)"
    # Cas 2 : l'utilisateur pointe sur deploy/ (contenant kustomization.yaml + site-config/)
    elif [ -d "$RAW_GIT_DIR/site-config" ] && [ -n "$(find_kust_file "$RAW_GIT_DIR")" ]; then
        DEPLOY_DIR="$(cd "$RAW_GIT_DIR" && pwd)"
    # Cas 3 : l'utilisateur pointe sur sas-deployment-generator/ (contenant deploy/)
    elif [ -d "$RAW_GIT_DIR/deploy/site-config" ] && [ -n "$(find_kust_file "$RAW_GIT_DIR/deploy")" ]; then
        DEPLOY_DIR="$(cd "$RAW_GIT_DIR/deploy" && pwd)"
    # Cas 4 : l'utilisateur pointe sur viya/ (contenant sas-deployment-generator/deploy/)
    elif [ -d "$RAW_GIT_DIR/sas-deployment-generator/deploy/site-config" ] && [ -n "$(find_kust_file "$RAW_GIT_DIR/sas-deployment-generator/deploy")" ]; then
        DEPLOY_DIR="$(cd "$RAW_GIT_DIR/sas-deployment-generator/deploy" && pwd)"
    fi

    if [ -n "$DEPLOY_DIR" ]; then
        SITE_CONFIG_DIR="$DEPLOY_DIR/site-config"
        ROOT_KUST_FILE="$(find_kust_file "$DEPLOY_DIR")"
        GENERATOR_DIR="$(dirname "$DEPLOY_DIR")"
        break
    else
        echo -e "   ${C_RED}[ERREUR] Impossible de localiser un dossier contenant à la fois 'kustomization.yaml' et 'site-config/' depuis : $RAW_GIT_DIR${C_RESET}"
        RAW_GIT_DIR=""
    fi
done

# b) Chemin du nouveau référentiel d'assets (sas-bases ou nouveau site-config)
while true; do
    if [ -z "$RAW_NEW_DIR" ]; then
        echo ""
        echo -e "${C_CYAN}2) Indiquez le chemin du nouveau référentiel d'assets (contenant sas-bases et/ou site-config) :${C_RESET}"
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

    NEW_ASSET_DIR="$(cd "$RAW_NEW_DIR" && pwd)"
    YAML_CHECK_COUNT=$(find "$NEW_ASSET_DIR" -maxdepth 4 \( -name "*.yaml" -o -name "*.yml" \) 2>/dev/null | head -n 5 | wc -l | tr -d ' ')
    if [ "$YAML_CHECK_COUNT" -eq 0 ]; then
        TGZ_CHECK=$(find "$NEW_ASSET_DIR" -maxdepth 2 \( -name "*.tgz" -o -name "*.tar.gz" \) 2>/dev/null | head -n 1)
        if [ -n "$TGZ_CHECK" ]; then
            echo -e "   ${C_YELLOW}[ATTENTION] Aucun fichier .yaml trouvé dans $NEW_ASSET_DIR, mais une archive a été détectée : $(basename "$TGZ_CHECK")${C_RESET}"
            echo -e "   ${C_YELLOW}            Décompressez l'archive d'assets SAS puis indiquez le dossier extrait.${C_RESET}"
        else
            echo -e "   ${C_RED}[ERREUR] Aucun fichier .yaml/.yml trouvé dans : $NEW_ASSET_DIR${C_RESET}"
        fi
        RAW_NEW_DIR=""
        continue
    fi
    break
done
echo ""

# Détection d'un éventuel dossier sas-bases dans le nouvel asset
NEW_SAS_BASES_ROOT=""
if [ -d "$NEW_ASSET_DIR/sas-bases/base" ] || [ -d "$NEW_ASSET_DIR/sas-bases/examples" ]; then
    NEW_SAS_BASES_ROOT="$NEW_ASSET_DIR/sas-bases"
elif [ -d "$NEW_ASSET_DIR/deploy/sas-bases/base" ] || [ -d "$NEW_ASSET_DIR/deploy/sas-bases/examples" ]; then
    NEW_SAS_BASES_ROOT="$NEW_ASSET_DIR/deploy/sas-bases"
elif [ -d "$NEW_ASSET_DIR/base" ] && [ -d "$NEW_ASSET_DIR/overlays" ]; then
    NEW_SAS_BASES_ROOT="$NEW_ASSET_DIR"
fi

if [ -w "$(pwd)" ]; then
    REPORT_FILE="$(pwd)/diff_siteconfig_$(date +%Y%m%d_%H%M%S).log"
else
    REPORT_FILE="/tmp/diff_siteconfig_$(date +%Y%m%d_%H%M%S).log"
fi
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Fichiers accumulateurs pour le récapitulatif final
RECAP_KUST_BREAKING="$TMP_DIR/recap_kust_breaking.txt"
RECAP_ACTIONS_SCREEN="$TMP_DIR/recap_actions_screen.txt"
RECAP_ACTIONS_FULL="$TMP_DIR/recap_actions_full.txt"
RECAP_KEEP="$TMP_DIR/recap_keep.txt"
: > "$RECAP_KUST_BREAKING"
: > "$RECAP_ACTIONS_SCREEN"
: > "$RECAP_ACTIONS_FULL"
: > "$RECAP_KEEP"

# ------------------------------------------------------------------------------
# Préparation des scripts AWK embarqués
# ------------------------------------------------------------------------------

# AWK 1 : Extraction des chemins référencés dans un kustomization.yaml
cat <<'EOF' > "$TMP_DIR/parse_kust.awk"
{
    line = $0
    sub(/^[[:space:]]*#.*/, "", line)
    sub(/[[:space:]]+#.*/, "", line)
    if (line ~ /^[[:space:]]*$/) next

    cand = ""
    if (line ~ /^[[:space:]]*(-[[:space:]]*)?path:[[:space:]]*/) {
        cand = line
        sub(/^[[:space:]]*(-[[:space:]]*)?path:[[:space:]]*/, "", cand)
    } else if (line ~ /^[[:space:]]*-[[:space:]]+/) {
        tmp = line
        sub(/^[[:space:]]*-[[:space:]]+/, "", tmp)
        if (tmp !~ /:[[:space:]]/ && tmp !~ /:$/) {
            cand = tmp
        }
    }

    if (cand != "") {
        sub(/^[[:space:]]+/, "", cand)
        sub(/[[:space:]]+$/, "", cand)
        gsub(/^["']|["']$/, "", cand)
        if (index(cand, "=") > 0) {
            sub(/^[^=]*=/, "", cand)
        }
        sub(/^\.\//, "", cand)
        sub(/\/+$/, "", cand)
        if (cand != "") {
            print NR "|" cand
        }
    }
}
EOF

# AWK 2 : Scoring pour associer un fichier site-config au bon template sas-bases
cat <<'EOF' > "$TMP_DIR/score_candidates.awk"
function extract_meta(filepath, meta,   line, k, n) {
    k = ""
    n = ""
    while ((getline line < filepath) > 0) {
        if (k == "" && line ~ /^kind:[[:space:]]*/) {
            k = line
            sub(/^kind:[[:space:]]*/, "", k)
            sub(/[[:space:]]*(#.*)?$/, "", k)
            gsub(/["']/, "", k)
        } else if (n == "" && line ~ /^[[:space:]]*name:[[:space:]]*/) {
            n = line
            sub(/^[[:space:]]*name:[[:space:]]*/, "", n)
            sub(/[[:space:]]*(#.*)?$/, "", n)
            gsub(/["']/, "", n)
        }
        if (k != "" && n != "") break
    }
    close(filepath)
    meta["kind"] = k
    meta["name"] = n
}

BEGIN {
    extract_meta(git_file, git_meta)
    git_kind = git_meta["kind"]
    git_name = git_meta["name"]

    dir_part = tolower(rel_in_sc)
    sub(/\/[^\/]*$/, "", dir_part)
    nt = split(dir_part, raw_toks, /[\/_-]+/)
    kw_count = 0
    for (i = 1; i <= nt; i++) {
        t = raw_toks[i]
        if (length(t) >= 3 && t != "site" && t != "config" && t != "shared" && t != "default" && t != "experimentation" && t != "patch" && t != "custom") {
            kws[++kw_count] = t
        }
    }

    best_score = -9999
    best_cand = ""
}

{
    cand = $0
    if (cand == "") next
    cand_low = tolower(cand)
    score = 0

    for (i = 1; i <= kw_count; i++) {
        if (index(cand_low, kws[i]) > 0) {
            score += 25
        }
    }

    if (cand_low ~ /(^|\/)examples\//) score += 12
    else if (cand_low ~ /(^|\/)overlays\//) score += 8
    else if (cand_low ~ /(^|\/)components\//) score += 4

    extract_meta(new_root "/" cand, cand_meta)
    ck = cand_meta["kind"]
    cn = cand_meta["name"]

    if (git_kind != "" && ck != "") {
        if (git_kind == ck) {
            score += 15
            if (git_name != "" && cn != "") {
                gn_norm = git_name
                gsub(/experimentation/, "default", gn_norm)
                if (git_name == cn || gn_norm == cn) {
                    score += 40
                }
            }
        } else {
            score -= 100
        }
    }

    if (score > best_score) {
        best_score = score
        best_cand = cand
    }
}

END {
    min_req = (is_generic == "1") ? 20 : 0
    if (best_cand != "" && best_score >= min_req) {
        print best_cand
    }
}
EOF

# AWK 3 : Analyse fine des diffs POSIX entre fichier Git site-config et template SAS
cat <<'EOF' > "$TMP_DIR/recap_siteconfig.awk"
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

function yaml_key(s,   k) {
    if (s ~ /^[[:space:]]*(-[[:space:]]*)?[A-Za-z0-9_.-]+:[[:space:]]*/) {
        k = s
        sub(/:.*/, "", k)
        return trim(k)
    }
    return ""
}

function is_comment_or_blank(s) {
    return (s ~ /^[[:space:]]*(#.*)?$/)
}

function is_custom_pair(o_line, n_line,   ok, nk, o_norm) {
    if (is_comment_or_blank(o_line) && is_comment_or_blank(n_line)) return 1

    o_norm = o_line
    gsub(/experimentation/, "default", o_norm)
    if (trim(o_norm) == trim(n_line)) return 1

    ok = yaml_key(o_line)
    nk = yaml_key(n_line)
    if (ok != "" && nk != "" && ok != nk) return 0

    if (o_line ~ /[{][{][^}]*\.(Values|Release|Chart)\./) return 1
    if (n_line ~ /[{][{][[:space:]]*[A-Z][A-Z0-9_-]*[[:space:]]*[}][}]/) return 1

    return 0
}

function flush_hunk(   i, all_comments, is_keep, loc, o_trim, n_trim) {
    if (op == "") return

    # Ignore les blocs qui ne portent que sur des commentaires (# Copyright, doc SAS...)
    all_comments = 1
    for (i = 1; i <= old_count; i++) {
        if (!is_comment_or_blank(old_lines[i])) { all_comments = 0; break }
    }
    if (all_comments == 1) {
        for (i = 1; i <= new_count; i++) {
            if (!is_comment_or_blank(new_lines[i])) { all_comments = 0; break }
        }
    }
    if (all_comments == 1) {
        comment_hunks++
        op = ""; old_count = 0; new_count = 0
        return
    }

    # Vérifie si le bloc correspond uniquement à des valorisations locales (Helm / placeholders SAS)
    is_keep = 0
    if (op == "c" && old_count == new_count) {
        is_keep = 1
        for (i = 1; i <= old_count; i++) {
            if (!is_custom_pair(old_lines[i], new_lines[i])) {
                is_keep = 0
                break
            }
        }
    }

    if (is_keep == 1) {
        keep_hunks++
        loc = format_range(old_range)
        if (old_count == 1) {
            print "  [CONSERVER] Fichier " file ", " loc " : garder « " trim(old_lines[1]) " » (template SAS : « " trim(new_lines[1]) " »)" >> keep_out
        } else {
            print "  [CONSERVER] Fichier " file ", " loc " : garder vos valeurs customisées (" old_count " lignes)" >> keep_out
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
                print "      [Actuel dans Git]" >> action_out
                for (i = 1; i <= old_count; i++) {
                    print "        " old_lines[i] >> action_out
                }
                print "      [Nouvel asset SAS (" ref_file ")]" >> action_out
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
                print "  * Fichier " file ", " loc " : supprimer (ou vérifier si custom) « " trim(old_lines[1]) " »" >> action_out
            } else {
                print "  * Fichier " file ", " loc " : supprimer (ou vérifier si custom) les lignes :" >> action_out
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
    comment_hunks = 0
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
    print action_hunks "|" keep_hunks "|" comment_hunks > stats_out
    if (action_hunks > 0) close(action_out)
    if (keep_hunks > 0) close(keep_out)
    close(stats_out)
}
EOF

# En-tête du rapport
{
    echo "=============================================================================="
    echo "RAPPORT DE COMPARAISON SITE-CONFIG & KUSTOMIZATION - SAS VIYA 4"
    echo "Date                : $(date '+%Y-%m-%d %H:%M:%S')"
    echo "Dossier deploy Git  : $DEPLOY_DIR"
    echo "Dossier generator   : $GENERATOR_DIR"
    echo "Nouveaux assets SAS : $NEW_ASSET_DIR"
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

echo -e "  Dossier deploy Git    : ${C_CYAN}$DEPLOY_DIR${C_RESET}"
echo -e "  Dossier generator Git : ${C_CYAN}$GENERATOR_DIR${C_RESET}"
echo -e "  Nouvel asset SAS      : ${C_CYAN}$NEW_ASSET_DIR${C_RESET}"
echo -e "  Rapport complet       : ${C_CYAN}$REPORT_FILE${C_RESET}"

# ------------------------------------------------------------------------------
# 2. Détection de la version LTS (Cadence SAS Viya) et des infos TLS
# ------------------------------------------------------------------------------
section "1. VERSIONS LTS (CADENCE SAS VIYA) & CONFIGURATION TLS"

detect_lts_version() {
    local target_dir="$1"
    local check_chart="$2"
    local out_tmp="$TMP_DIR/lts_detect.txt"
    : > "$out_tmp"

    # a) Recherche des métadonnées officielles SAS_CADENCE_* dans sas-bases
    local sb_cand=""
    for p in \
        "$target_dir/sas-bases/base/components/sas-deployment-metadata/kustomization.yaml" \
        "$target_dir/deploy/sas-bases/base/components/sas-deployment-metadata/kustomization.yaml" \
        "$target_dir/base/components/sas-deployment-metadata/kustomization.yaml" \
        "$target_dir/sas-bases/base/kustomization.yaml" \
        "$target_dir/deploy/sas-bases/base/kustomization.yaml" \
        "$target_dir/base/kustomization.yaml" \
        "$target_dir/sas-bases/overlays/required/kustomization.yaml" \
        "$target_dir/overlays/required/kustomization.yaml" \
        "$target_dir/sas-bases/overlays/required/transformers.yaml" \
        "$target_dir/overlays/required/transformers.yaml"; do
        if [ -f "$p" ] && grep -q "SAS_CADENCE_" "$p" 2>/dev/null; then
            sb_cand="$p"
            break
        fi
    done

    if [ -z "$sb_cand" ]; then
        sb_cand=$(grep -rlI --include="*.yaml" --include="*.yml" "SAS_CADENCE_VERSION" "$target_dir" 2>/dev/null | head -n 1 || true)
    fi

    if [ -n "$sb_cand" ]; then
        local c_disp c_name c_ver c_rel
        c_disp=$(grep -Eo "SAS_CADENCE_DISPLAY_NAME=[^\"']+" "$sb_cand" 2>/dev/null | head -n 1 | cut -d= -f2- || true)
        c_name=$(grep -Eo "SAS_CADENCE_NAME=[^\"'[:space:]]+" "$sb_cand" 2>/dev/null | head -n 1 | cut -d= -f2- || true)
        c_ver=$(grep -Eo "SAS_CADENCE_VERSION=[^\"'[:space:]]+" "$sb_cand" 2>/dev/null | head -n 1 | cut -d= -f2- || true)
        c_rel=$(grep -Eo "SAS_CADENCE_RELEASE=[^\"'[:space:]]+" "$sb_cand" 2>/dev/null | head -n 1 | cut -d= -f2- || true)
        echo "Cadence SAS : ${c_disp:-N/A} | $(printf '%s' "${c_name:-}" | tr '[:lower:]' '[:upper:]') ${c_ver:-} (Release: ${c_rel:-N/A}) [source: ${sb_cand#"$target_dir"/}]" >> "$out_tmp"
    fi

    # b) Recherche d'archives .tgz ou noms de dossiers SASViyaV4_*_lts_*
    local tgz_list
    tgz_list=$(find "$target_dir" -maxdepth 3 \( -name "*.tgz" -o -name "*.tar.gz" -o -name "SASViyaV4*" \) 2>/dev/null | sort || true)
    if [ -n "$tgz_list" ]; then
        while IFS= read -r item; do
            [ -z "$item" ] && continue
            echo "Archive/Asset : $(basename "$item") [dans ${item#"$target_dir"/}]" >> "$out_tmp"
        done <<EOF_TGZ
$tgz_list
EOF_TGZ
    fi

    # c) Recherche dans les fichiers de viya/sas-deployment-generator/ (hors deploy/site-config et sas-bases)
    local meta_hits
    meta_hits=$(find "$target_dir" -maxdepth 2 -type f \
        ! -name "*.bak" ! -name "*.tgz" ! -name "*.tar.gz" \
        2>/dev/null | while IFS= read -r f; do
            grep -HnI -m 3 -E "(cadence(Name|Version|Release|-name|-version|-release)|SAS_CADENCE|SASViyaV4|lts[_ -]?20[0-9]{2}\.[0-9]{2}|LTS[_ -]?20[0-9]{2}\.[0-9]{2}|20[0-9]{2}\.[0-9]{2})" "$f" 2>/dev/null || true
        done | head -n 12 || true)

    if [ -n "$meta_hits" ]; then
        while IFS= read -r h; do
            [ -z "$h" ] && continue
            echo "Fichier : ${h#"$target_dir"/}" >> "$out_tmp"
        done <<EOF_HITS
$meta_hits
EOF_HITS
    fi

    # d) Vérification complémentaire dans ../chart (values.yaml / Chart.yaml) pour le repo Git
    if [ "$check_chart" = "true" ] && [ -d "$target_dir/../chart" ]; then
        local chart_dir
        chart_dir="$(cd "$target_dir/../chart" && pwd)"
        local chart_hits
        chart_hits=$(grep -rnI --include="*.yaml" --include="*.yml" -E "(cadence|SASViyaV4|lts|LTS)" "$chart_dir" 2>/dev/null | grep -vE "no-tls|tls" | head -n 8 || true)
        if [ -n "$chart_hits" ]; then
            while IFS= read -r ch; do
                [ -z "$ch" ] && continue
                echo "Chart Helm (../chart) : ${ch#"$chart_dir"/}" >> "$out_tmp"
            done <<EOF_CH
$chart_hits
EOF_CH
        fi
    fi

    # Nom du dossier lui-même s'il contient l'information de version (ex: lts-2025.03 / 2026.03)
    local base_d
    base_d="$(basename "$target_dir")"
    if printf '%s' "$base_d" | grep -qiE "(20[0-9]{2}\.[0-9]{2}|lts|stable)"; then
        echo "Dossier : $base_d" >> "$out_tmp"
    fi

    if [ -s "$out_tmp" ]; then
        sed 's/^/    /' "$out_tmp"
    else
        echo "    (Aucune mention explicite de version LTS/Cadence trouvée dans $target_dir)"
    fi
}

detect_tls_info() {
    local label_dir="$1"
    local kust_f="$2"
    local tls_tmp="$TMP_DIR/tls_detect.txt"
    : > "$tls_tmp"

    if [ -n "$kust_f" ] && [ -f "$kust_f" ]; then
        awk '
            /^[[:space:]]*#/ { next }
            { sub(/[[:space:]]+#.*/, "") }
            tolower($0) ~ /(tls|certframe|truststore|security\/)/ {
                sub(/^[[:space:]]+/, "")
                print "kustomization.yaml (ligne " NR ") : " $0
            }
        ' "$kust_f" >> "$tls_tmp"
    fi

    # Recherche version sas-certframe ou TLS minVersion éventuelle
    local cert_hit
    cert_hit=$(grep -rnI --include="*.yaml" --include="*.yml" -m 5 -E "(newName:.*sas-certframe|newTag:.*certframe|TLSv1\.[23]|VersionTLS1[23]|MIN_TLS_VERSION)" "$label_dir" 2>/dev/null | head -n 5 || true)
    if [ -n "$cert_hit" ]; then
        while IFS= read -r c; do
            [ -z "$c" ] && continue
            echo "${c#"$label_dir"/}" >> "$tls_tmp"
        done <<EOF_CERT
$cert_hit
EOF_CERT
    fi

    if [ -s "$tls_tmp" ]; then
        sed 's/^/    /' "$tls_tmp"
    else
        echo "    (Aucun transformer/composant TLS spécifique détecté)"
    fi
}

echo -e "${C_BOLD}A) Version LTS / Cadence SAS Viya :${C_RESET}"
echo -e "  ${C_CYAN}1. Repo Git ($GENERATOR_DIR) :${C_RESET}"
echo "A) Version LTS / Cadence SAS Viya :" >> "$REPORT_FILE"
echo "  1. Repo Git ($GENERATOR_DIR) :" >> "$REPORT_FILE"
detect_lts_version "$GENERATOR_DIR" "true" | tee -a "$REPORT_FILE"

echo ""
echo -e "  ${C_CYAN}2. Nouveau référentiel d'assets ($NEW_ASSET_DIR) :${C_RESET}"
echo -e "\n  2. Nouveau référentiel d'assets ($NEW_ASSET_DIR) :" >> "$REPORT_FILE"
detect_lts_version "$NEW_ASSET_DIR" "false" | tee -a "$REPORT_FILE"

echo ""
echo -e "${C_BOLD}B) Configuration / Composants TLS détectés :${C_RESET}"
echo -e "  ${C_CYAN}1. Repo Git ($DEPLOY_DIR) :${C_RESET}"
echo -e "\nB) Configuration / Composants TLS détectés :" >> "$REPORT_FILE"
echo "  1. Repo Git ($DEPLOY_DIR) :" >> "$REPORT_FILE"
detect_tls_info "$GENERATOR_DIR" "$ROOT_KUST_FILE" | tee -a "$REPORT_FILE"

echo ""
echo -e "  ${C_CYAN}2. Nouveau référentiel d'assets ($NEW_ASSET_DIR) :${C_RESET}"
echo -e "\n  2. Nouveau référentiel d'assets ($NEW_ASSET_DIR) :" >> "$REPORT_FILE"
NEW_ROOT_KUST="$(find_kust_file "$NEW_ASSET_DIR")"
detect_tls_info "$NEW_ASSET_DIR" "$NEW_ROOT_KUST" | tee -a "$REPORT_FILE"

# ------------------------------------------------------------------------------
# 3. Lecture de kustomization.yaml pour lister les YAML actifs de site-config/
# ------------------------------------------------------------------------------
section "2. ANALYSE DE KUSTOMIZATION.YAML (YAML UTILISÉS DANS SITE-CONFIG)"

: > "$TMP_DIR/visited_kust.txt"
: > "$TMP_DIR/active_siteconfig_raw.txt"
: > "$TMP_DIR/used_sas_bases.txt"
: > "$TMP_DIR/missing_in_git.txt"
KUST_SEQ=0

parse_kustomize_recursive() {
    local kust_file="$1"
    local kust_dir
    kust_dir="$(cd "$(dirname "$kust_file")" && pwd)"
    local kust_real="$kust_dir/$(basename "$kust_file")"

    if grep -Fxq "$kust_real" "$TMP_DIR/visited_kust.txt" 2>/dev/null; then
        return 0
    fi
    echo "$kust_real" >> "$TMP_DIR/visited_kust.txt"

    case "$kust_real" in
        "$SITE_CONFIG_DIR"/*)
            echo "${kust_real#"$DEPLOY_DIR"/}" >> "$TMP_DIR/active_siteconfig_raw.txt"
            ;;
    esac

    local kust_rel="${kust_real#"$DEPLOY_DIR"/}"
    KUST_SEQ=$((KUST_SEQ + 1))
    local parsed_tmp="$TMP_DIR/kust_parsed_${KUST_SEQ}.txt"
    awk -f "$TMP_DIR/parse_kust.awk" "$kust_real" > "$parsed_tmp"

    local line_no cand norm_sb target_path sub_kust real_file
    while IFS='|' read -r line_no cand; do
        [ -z "$cand" ] && continue
        case "$cand" in
            /*) continue ;;
        esac

        norm_sb="$(printf '%s' "$cand" | sed 's|^\(\.\./\)*||')"
        case "$norm_sb" in
            sas-bases/*|sas-bases)
                echo "${kust_rel}|${line_no}|${cand}|${norm_sb}" >> "$TMP_DIR/used_sas_bases.txt"
                continue
                ;;
        esac

        target_path="$kust_dir/$cand"
        if [ -d "$target_path" ]; then
            sub_kust="$(find_kust_file "$target_path")"
            if [ -n "$sub_kust" ]; then
                parse_kustomize_recursive "$sub_kust"
            fi
        elif [ -f "$target_path" ]; then
            real_file="$(cd "$(dirname "$target_path")" && pwd)/$(basename "$target_path")"
            case "$real_file" in
                "$SITE_CONFIG_DIR"/*)
                    echo "${real_file#"$DEPLOY_DIR"/}" >> "$TMP_DIR/active_siteconfig_raw.txt"
                    ;;
            esac
        else
            case "$cand" in
                site-config/*)
                    echo "${kust_rel}|${line_no}|${cand}" >> "$TMP_DIR/missing_in_git.txt"
                    ;;
                *.yaml|*.yml)
                    case "$kust_real" in
                        "$SITE_CONFIG_DIR"/*)
                            echo "${kust_rel}|${line_no}|${cand}" >> "$TMP_DIR/missing_in_git.txt"
                            ;;
                    esac
                    ;;
            esac
        fi
    done < "$parsed_tmp"
}

parse_kustomize_recursive "$ROOT_KUST_FILE"

sort -u "$TMP_DIR/active_siteconfig_raw.txt" > "$TMP_DIR/active_siteconfig.txt"
(cd "$DEPLOY_DIR" && find site-config -type f \( -name "*.yaml" -o -name "*.yml" \) | sort) > "$TMP_DIR/all_disk_siteconfig.txt"
comm -23 "$TMP_DIR/all_disk_siteconfig.txt" "$TMP_DIR/active_siteconfig.txt" > "$TMP_DIR/unused_siteconfig.txt"

ACTIVE_COUNT=$(wc -l < "$TMP_DIR/active_siteconfig.txt" | tr -d ' ')
DISK_COUNT=$(wc -l < "$TMP_DIR/all_disk_siteconfig.txt" | tr -d ' ')
UNUSED_COUNT=$(wc -l < "$TMP_DIR/unused_siteconfig.txt" | tr -d ' ')

echo -e "  - Fichiers présents dans site-config/ sur disque : ${C_BOLD}${DISK_COUNT}${C_RESET}"
echo -e "  - Fichiers ${C_GREEN}ACTIFS${C_RESET} (utilisés via kustomization.yaml) : ${C_BOLD}${ACTIVE_COUNT}${C_RESET}"
echo -e "  - Fichiers ${C_YELLOW}NON UTILISÉS${C_RESET} (commentés / non référencés) : ${C_BOLD}${UNUSED_COUNT}${C_RESET}"
{
    echo "Fichiers site-config sur disque : $DISK_COUNT"
    echo "Fichiers ACTIFS (kustomization) : $ACTIVE_COUNT"
    echo "Fichiers NON UTILISÉS           : $UNUSED_COUNT"
} >> "$REPORT_FILE"

if [ -s "$TMP_DIR/missing_in_git.txt" ]; then
    echo ""
    echo -e "  ${C_RED}[ALERTE] Références site-config introuvables dans le repo Git :${C_RESET}"
    while IFS='|' read -r kf ln cp; do
        echo -e "    ${C_RED}- Fichier $kf, ligne $ln : « $cp » est introuvable !${C_RESET}"
        echo "  * Fichier $kf, ligne $ln : corriger ou supprimer la référence introuvable « $cp »" >> "$RECAP_KUST_BREAKING"
    done < "$TMP_DIR/missing_in_git.txt"
fi

if [ "$UNUSED_COUNT" -gt 0 ]; then
    echo ""
    echo -e "  ${C_CYAN}[INFO] Fichiers présents dans site-config/ mais non utilisés dans kustomization.yaml (ignorés pour la comparaison) :${C_RESET}"
    sed 's/^/    - /' "$TMP_DIR/unused_siteconfig.txt"
    {
        echo ""
        echo "Fichiers non utilisés dans kustomization.yaml :"
        sed 's/^/  - /' "$TMP_DIR/unused_siteconfig.txt"
    } >> "$REPORT_FILE"
fi

# Vérification de la validité des chemins sas-bases/... dans la nouvelle release
if [ -n "$NEW_SAS_BASES_ROOT" ] && [ -s "$TMP_DIR/used_sas_bases.txt" ]; then
    echo ""
    echo -e "  ${C_BOLD}Vérification des références 'sas-bases/...' de kustomization.yaml dans la nouvelle release :${C_RESET}"
    SB_MISSING=0
    while IFS='|' read -r kf ln raw_cand norm_sb; do
        sb_sub="${norm_sb#sas-bases}"
        sb_sub="${sb_sub#/}"
        if [ -n "$sb_sub" ] && [ ! -e "$NEW_SAS_BASES_ROOT/$sb_sub" ]; then
            SB_MISSING=$((SB_MISSING + 1))
            sb_base="$(basename "$sb_sub")"
            suggestion=$(cd "$NEW_SAS_BASES_ROOT" && find . -name "$sb_base" 2>/dev/null | sed 's|^\./|sas-bases/|' | head -n 1 || true)
            if [ -n "$suggestion" ]; then
                echo -e "    ${C_RED}[DÉPLACÉ]${C_RESET} Fichier ${C_BOLD}$kf${C_RESET}, ligne ${C_BOLD}$ln${C_RESET} : « $raw_cand » n'existe plus -> nouveau chemin probable : ${C_GREEN}$suggestion${C_RESET}"
                echo "  * Fichier $kf, ligne $ln : remplacer « $raw_cand » par « $suggestion » (déplacé dans le nouveau sas-bases)" >> "$RECAP_KUST_BREAKING"
            else
                echo -e "    ${C_RED}[SUPPRIMÉ]${C_RESET} Fichier ${C_BOLD}$kf${C_RESET}, ligne ${C_BOLD}$ln${C_RESET} : « $raw_cand » n'existe plus dans le nouveau sas-bases !"
                echo "  * Fichier $kf, ligne $ln : supprimer ou remplacer « $raw_cand » (supprimé du nouveau sas-bases)" >> "$RECAP_KUST_BREAKING"
            fi
        fi
    done < "$TMP_DIR/used_sas_bases.txt"
    if [ "$SB_MISSING" -eq 0 ]; then
        echo -e "    ${C_GREEN}[OK] Toutes les références sas-bases/... utilisées dans kustomization.yaml existent dans la nouvelle release.${C_RESET}"
        echo "[OK] Toutes les références sas-bases/... existent dans la nouvelle release." >> "$REPORT_FILE"
    fi
fi

# ------------------------------------------------------------------------------
# 4. Indexation du nouvel asset et comparaison des YAML actifs de site-config/
# ------------------------------------------------------------------------------
section "3. COMPARAISON DES YAML ACTIFS DE SITE-CONFIG AVEC LA NOUVELLE RELEASE"

(cd "$NEW_ASSET_DIR" && find . -type f \( -name "*.yaml" -o -name "*.yml" \) | sed 's|^\./||' | sort) > "$TMP_DIR/new_all_yamls.txt"
awk -F'/' '{ print $NF "\t" $0 }' "$TMP_DIR/new_all_yamls.txt" > "$TMP_DIR/new_by_base.tsv"

is_generic_basename() {
    case "$1" in
        kustomization.yaml|kustomization.yml|Kustomization|kustomizeconfig.yaml|annotations.yaml|configmaps.yaml|transformer.yaml|transformers.yaml|role.yaml|service.yaml|patches.yaml)
            printf '1'
            ;;
        *)
            printf '0'
            ;;
    esac
}

find_matching_new_file() {
    local rel_in_deploy="$1"
    local rel_in_sc="${rel_in_deploy#site-config/}"
    local bname
    bname="$(basename "$rel_in_deploy")"

    # 1. Correspondance directe de chemin relatif (si le nouvel asset a une arborescence site-config)
    if [ -f "$NEW_ASSET_DIR/$rel_in_deploy" ]; then
        printf '%s' "$rel_in_deploy"
        return 0
    fi
    if [ -f "$NEW_ASSET_DIR/deploy/$rel_in_deploy" ]; then
        printf '%s' "deploy/$rel_in_deploy"
        return 0
    fi
    if [ "$rel_in_sc" != "$bname" ] && [ -f "$NEW_ASSET_DIR/$rel_in_sc" ]; then
        printf '%s' "$rel_in_sc"
        return 0
    fi

    # 2. Recherche par nom de fichier exact dans l'index (sas-bases/examples, overlays, etc.)
    local cands_file="$TMP_DIR/cands.txt"
    awk -F'\t' -v b="$bname" '$1 == b { print $2 }' "$TMP_DIR/new_by_base.tsv" > "$cands_file"

    # 3. Fallback pour les fichiers renommés pour une instance dédiée (ex: experimentation -> default)
    if [ ! -s "$cands_file" ]; then
        local norm1 norm2 norm3
        norm1="$(printf '%s' "$bname" | sed 's/experimentation/default/g')"
        norm2="$(printf '%s' "$bname" | sed 's/-experimentation//g; s/experimentation-//g')"
        norm3="$(printf '%s' "$bname" | sed -E 's/^cas-[a-z0-9]+-/cas-/')"
        for nb in "$norm1" "$norm2" "$norm3"; do
            if [ "$nb" != "$bname" ]; then
                awk -F'\t' -v b="$nb" '$1 == b { print $2 }' "$TMP_DIR/new_by_base.tsv" >> "$cands_file"
            fi
        done
        if [ -s "$cands_file" ]; then
            sort -u "$cands_file" -o "$cands_file"
        fi
    fi

    if [ ! -s "$cands_file" ]; then
        return 1
    fi

    local cand_count is_gen
    cand_count=$(wc -l < "$cands_file" | tr -d ' ')
    is_gen="$(is_generic_basename "$bname")"

    if [ "$cand_count" -eq 1 ] && [ "$is_gen" = "0" ]; then
        head -n 1 "$cands_file"
        return 0
    fi

    local best
    best=$(awk -v git_file="$DEPLOY_DIR/$rel_in_deploy" \
               -v rel_in_sc="$rel_in_sc" \
               -v new_root="$NEW_ASSET_DIR" \
               -v is_generic="$is_gen" \
               -f "$TMP_DIR/score_candidates.awk" "$cands_file")

    if [ -n "$best" ]; then
        printf '%s' "$best"
        return 0
    fi
    return 1
}

COUNT_IDENTICAL=0
COUNT_CUSTOM_ONLY=0
COUNT_ACTION_NEEDED=0
COUNT_NO_MATCH=0

while IFS= read -r rel_path; do
    [ -z "$rel_path" ] && continue
    git_file="$DEPLOY_DIR/$rel_path"

    if ! matched_rel="$(find_matching_new_file "$rel_path")"; then
        COUNT_NO_MATCH=$((COUNT_NO_MATCH + 1))
        echo -e "  ${C_CYAN}[CUSTOM GIT / SANS TEMPLATE SAS]${C_RESET} $rel_path"
        echo "[CUSTOM GIT / SANS TEMPLATE SAS] $rel_path" >> "$REPORT_FILE"
        continue
    fi

    new_file="$NEW_ASSET_DIR/$matched_rel"
    udiff_tmp="$TMP_DIR/sc.udiff"
    ndiff_tmp="$TMP_DIR/sc.ndiff"
    f_actions="$TMP_DIR/sc_actions.txt"
    f_keep="$TMP_DIR/sc_keep.txt"
    f_stats="$TMP_DIR/sc_stats.txt"

    if diff -u "$git_file" "$new_file" > "$udiff_tmp" 2>&1; then
        COUNT_IDENTICAL=$((COUNT_IDENTICAL + 1))
        echo -e "  ${C_GREEN}[IDENTIQUE]${C_RESET}                      $rel_path  ${C_CYAN}(<- $matched_rel)${C_RESET}"
        echo "[IDENTIQUE] $rel_path (<- $matched_rel)" >> "$REPORT_FILE"
        continue
    fi

    diff "$git_file" "$new_file" > "$ndiff_tmp" || true
    : > "$f_actions"
    : > "$f_keep"

    awk -v file="$rel_path" \
        -v ref_file="$matched_rel" \
        -v action_out="$f_actions" \
        -v keep_out="$f_keep" \
        -v stats_out="$f_stats" \
        -f "$TMP_DIR/recap_siteconfig.awk" "$ndiff_tmp"

    IFS='|' read -r action_hunks keep_hunks comment_hunks < "$f_stats"

    if [ "$action_hunks" -eq 0 ]; then
        COUNT_CUSTOM_ONLY=$((COUNT_CUSTOM_ONLY + 1))
        echo -e "  ${C_GREEN}[OK - CUSTOM LOCALE SEULE]${C_RESET}       $rel_path  ${C_CYAN}(<- $matched_rel | ${keep_hunks} valeur(s) custom)${C_RESET}"
        {
            echo ""
            echo "--- [OK - CUSTOM LOCALE SEULE] $rel_path (<- $matched_rel) ---"
            cat "$udiff_tmp"
        } >> "$REPORT_FILE"
    else
        COUNT_ACTION_NEEDED=$((COUNT_ACTION_NEEDED + 1))
        lines=$(wc -l < "$udiff_tmp" | tr -d ' ')
        echo -e "  ${C_YELLOW}[ÉCARTS À VÉRIFIER]${C_RESET}              ${C_BOLD}$rel_path${C_RESET}  ${C_CYAN}(<- $matched_rel | ${action_hunks} écart(s) SAS)${C_RESET}"
        {
            echo ""
            echo "--- [ÉCARTS À VÉRIFIER] $rel_path (comparé à $matched_rel) ---"
            cat "$udiff_tmp"
            echo ""
        } >> "$REPORT_FILE"

        if [ "$SHOW_FULL" = true ] || [ "$lines" -le 120 ]; then
            sed 's/^/      /' "$udiff_tmp"
            echo ""
        else
            echo -e "      ${C_CYAN}(Diff de ${lines} lignes masqué à l'écran -> complet dans $REPORT_FILE ou via --full)${C_RESET}"
        fi

        {
            echo "  --- $rel_path (réf nouvel asset : $matched_rel) ---"
            cat "$f_actions"
        } >> "$RECAP_ACTIONS_FULL"

        if [ "$SHOW_FULL" = true ] || [ "$action_hunks" -le 25 ]; then
            {
                echo -e "  ${C_BOLD}--- $rel_path ${C_CYAN}(réf : $matched_rel)${C_RESET} ${C_BOLD}---${C_RESET}"
                cat "$f_actions"
            } >> "$RECAP_ACTIONS_SCREEN"
        else
            echo "  * Fichier $rel_path (réf : $matched_rel) : ${action_hunks} blocs d'écarts à vérifier (détail ligne par ligne dans $REPORT_FILE)" >> "$RECAP_ACTIONS_SCREEN"
        fi
    fi

    if [ -s "$f_keep" ]; then
        cat "$f_keep" >> "$RECAP_KEEP"
    fi
done < "$TMP_DIR/active_siteconfig.txt"

# ------------------------------------------------------------------------------
# 5. Récapitulatif final des modifications à apporter dans Git / Bitbucket
# ------------------------------------------------------------------------------
section "4. RÉCAPITULATIF DES MODIFICATIONS À APPORTER DANS GIT / BITBUCKET"

echo -e "  Synthèse des ${C_BOLD}${ACTIVE_COUNT}${C_RESET} fichiers actifs de site-config/ :"
echo -e "    - Identiques au nouvel asset               : ${C_GREEN}${COUNT_IDENTICAL}${C_RESET}"
echo -e "    - Structure SAS inchangée (customs seules) : ${C_GREEN}${COUNT_CUSTOM_ONLY}${C_RESET}"
echo -e "    - Avec écarts SAS / valeurs à vérifier     : ${C_YELLOW}${COUNT_ACTION_NEEDED}${C_RESET}"
echo -e "    - 100% custom Git (sans équivalent SAS)    : ${C_CYAN}${COUNT_NO_MATCH}${C_RESET}"
echo ""

# A) Customisations détectées à conserver (affiché avant les actions pour garder les actions visibles en bas d'écran)
if [ -s "$RECAP_KEEP" ]; then
    KEEP_LINES=$(wc -l < "$RECAP_KEEP" | tr -d ' ')
    echo -e "${C_BOLD}${C_CYAN}A) Customisations locales détectées (À CONSERVER dans vos fichiers site-config) :${C_RESET}"
    if [ "$SHOW_FULL" = true ] || [ "$KEEP_LINES" -le 25 ]; then
        cat "$RECAP_KEEP"
    else
        head -n 20 "$RECAP_KEEP"
        echo -e "  ${C_CYAN}... (${KEEP_LINES} lignes au total — liste intégrale enregistrée dans $REPORT_FILE, ou relancez avec --full)${C_RESET}"
    fi
    {
        echo ""
        echo "A) Customisations locales détectées (À CONSERVER) :"
        cat "$RECAP_KEEP"
    } >> "$REPORT_FILE"
    echo ""
fi

# B) Références kustomization.yaml cassées ou déplacées dans sas-bases
if [ -s "$RECAP_KUST_BREAKING" ]; then
    echo -e "${C_BOLD}${C_RED}B) Mises à jour requises dans kustomization.yaml (chemins déplacés/supprimés) :${C_RESET}"
    cat "$RECAP_KUST_BREAKING"
    {
        echo ""
        echo "B) Mises à jour requises dans kustomization.yaml :"
        cat "$RECAP_KUST_BREAKING"
    } >> "$REPORT_FILE"
    echo ""
fi

# C) Modifications / vérifications ligne par ligne sur les YAML actifs de site-config
echo -e "${C_BOLD}${C_YELLOW}C) Modifications / écarts SAS à reporter ou vérifier dans site-config/ :${C_RESET}"
echo -e "\nC) Modifications / écarts SAS à reporter ou vérifier dans site-config/ :" >> "$REPORT_FILE"

if [ -s "$RECAP_ACTIONS_SCREEN" ]; then
    cat "$RECAP_ACTIONS_SCREEN"
    cat "$RECAP_ACTIONS_FULL" >> "$REPORT_FILE"
else
    echo -e "  ${C_GREEN}Aucun écart structurel détecté sur vos YAML actifs par rapport à la nouvelle release SAS !${C_RESET}"
    echo "  Aucun écart structurel détecté." >> "$REPORT_FILE"
fi

echo ""
echo -e "${C_BOLD}Rapport complet enregistré dans :${C_RESET} ${C_CYAN}$REPORT_FILE${C_RESET}"
echo ""
