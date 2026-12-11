#!/bin/bash
# ==============================================================================
# Script : check-siteconfig-diff.sh
# Objectif :
#   1) Afficher la version LTS (Cadence SAS Viya) et la config TLS dans le repo
#      Git (viya/sas-deployment-generator/) et dans le nouveau référentiel d'assets.
#   2) Lire kustomization.yaml (et sous-kustomizations) pour identifier les YAML
#      réellement utilisés dans site-config/ (et vérifier les chemins sas-bases/).
#   3) Comparer ces YAML actifs avec les nouveaux YAML (site-config ou sas-bases)
#      de la nouvelle release SAS.
#   4) Afficher à la fin DEUX TABLEAUX :
#        - Tableau 1 : Récapitulatif des modifications STRUCTURANTES à apporter
#        - Tableau 2 : Rappel des valeurs de paramètres / variables (non structurant)
#   5) [opt-in --apply] Proposer, modification par modification, de les
#      appliquer ou non dans le repo Git (avec prévisualisation, vérification
#      et sauvegarde .bak-apply).
#
# Usage : ./check-siteconfig-diff.sh [--full] [--apply]
# =============================================================================

set -uo pipefail

# Couleurs (désactivées automatiquement si la sortie est redirigée)
if [ -t 1 ]; then
    USE_COLOR_TTY="1"
    C_RESET="\033[0m"
    C_BOLD="\033[1m"
    C_BLUE="\033[1;34m"
    C_GREEN="\033[1;32m"
    C_YELLOW="\033[1;33m"
    C_RED="\033[1;31m"
    C_CYAN="\033[0;36m"
    C_BG_RED="\033[1;97;48;5;160m"
    C_BG_ORANGE="\033[1;30;48;5;208m"
    C_BG_YELLOW="\033[1;30;48;5;226m"
else
    USE_COLOR_TTY="0"
    C_RESET=""
    C_BOLD=""
    C_BLUE=""
    C_GREEN=""
    C_YELLOW=""
    C_RED=""
    C_CYAN=""
    C_BG_RED=""
    C_BG_ORANGE=""
    C_BG_YELLOW=""
fi

usage() {
    cat <<EOF
Usage: $0 [--full] [--apply] [CHEMIN_GIT_DEPLOY_OU_SITE_CONFIG] [CHEMIN_NOUVEAUX_ASSETS]

Si les chemins ne sont pas passés en arguments, le script les demande
interactivement (avec autocomplétion via la touche Tab).

Arguments optionnels :
  CHEMIN_GIT_DEPLOY_OU_SITE_CONFIG  Chemin vers deploy/, deploy/site-config/,
                                    sas-deployment-generator/ ou la racine viya/
  CHEMIN_NOUVEAUX_ASSETS            Chemin vers le nouveau référentiel d'assets
                                    (contenant sas-bases/ et/ou site-config/)

Options :
  --full    Affiche également les diffs unifiés complets dans la section 3
            (en plus des deux tableaux récapitulatifs finaux).
  --apply   EN MODE MODIFICATION : après les deux tableaux, propose pour
            chaque modification STRUCTURANTE de l'appliquer ou non dans le
            repo Git. Chaque action est prévisualisée (avant/après), vérifiée
            et le fichier est sauvegardé (.<fichier>.bak-apply) avant écriture.
            Sans cette option, le script reste en LECTURE SEULE.
  -h|--help Affiche cette aide.

Note : Sans --apply, le script est strictement en LECTURE SEULE.
       Un rapport complet est enregistré dans diff_siteconfig_YYYYMMDD_HHMMSS.log
EOF
    exit 0
}

DEFAULT_GIT_DIR="/applis/viya4/covea.sas.viya.helm/viya/sas-deployment-generator/deploy/site-config"
DEFAULT_NEW_DIR="/applis/viya4/asset-2026-03/"

SHOW_FULL=false
APPLY_MODE=false
RAW_GIT_DIR=""
RAW_NEW_DIR=""

for arg in "$@"; do
    case "$arg" in
        --full)
            SHOW_FULL=true
            ;;
        --apply)
            APPLY_MODE=true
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
    if [ "$p" != "/" ]; then
        p="${p%/}"
    fi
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
        echo -e "${C_CYAN}1) Chemin Source Git :${C_RESET}"
        echo -e "   Valeur par défaut : ${C_BOLD}${DEFAULT_GIT_DIR}${C_RESET}"
        read -e -r -p "   [Entrée] pour conserver, ou saisir un nouveau chemin > " INPUT_GIT_DIR || exit 1
        INPUT_GIT_DIR="$(normalize_path "$INPUT_GIT_DIR")"
        if [ -z "$INPUT_GIT_DIR" ]; then
            RAW_GIT_DIR="$DEFAULT_GIT_DIR"
        else
            RAW_GIT_DIR="$INPUT_GIT_DIR"
        fi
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
    if [ "$(basename "$RAW_GIT_DIR")" = "site-config" ] && [ -n "$(find_kust_file "$(dirname "$RAW_GIT_DIR")")" ]; then
        DEPLOY_DIR="$(cd "$(dirname "$RAW_GIT_DIR")" && pwd)"
    elif [ -d "$RAW_GIT_DIR/site-config" ] && [ -n "$(find_kust_file "$RAW_GIT_DIR")" ]; then
        DEPLOY_DIR="$(cd "$RAW_GIT_DIR" && pwd)"
    elif [ -d "$RAW_GIT_DIR/deploy/site-config" ] && [ -n "$(find_kust_file "$RAW_GIT_DIR/deploy")" ]; then
        DEPLOY_DIR="$(cd "$RAW_GIT_DIR/deploy" && pwd)"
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
        echo -e "${C_CYAN}2) Chemin du nouveau référentiel d'assets (sas-bases / site-config) :${C_RESET}"
        echo -e "   Valeur par défaut : ${C_BOLD}${DEFAULT_NEW_DIR}${C_RESET}"
        read -e -r -p "   [Entrée] pour conserver, ou saisir un nouveau chemin > " INPUT_NEW_DIR || exit 1
        INPUT_NEW_DIR="$(normalize_path "$INPUT_NEW_DIR")"
        if [ -z "$INPUT_NEW_DIR" ]; then
            RAW_NEW_DIR="$DEFAULT_NEW_DIR"
        else
            RAW_NEW_DIR="$INPUT_NEW_DIR"
        fi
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

# Fichiers TSV alimentant les deux tableaux finaux
TABLE1_STRUCTURAL_TSV="$TMP_DIR/table1_structural.tsv"
TABLE2_PARAMS_TSV="$TMP_DIR/table2_params.tsv"
: > "$TABLE1_STRUCTURAL_TSV"
: > "$TABLE2_PARAMS_TSV"

# ------------------------------------------------------------------------------
# Infrastructure d'application interactive (--apply)
#   Chaque action applicatable est décrite par 4 fichiers dans APPLY_DIR :
#     <id>.op    -> R (remplacer bloc) | I (insérer après) | D (supprimer bloc) | S (remplacer chaîne)
#     <id>.meta  -> gfile <TAB> ostart <TAB> ocount <TAB> ncnt
#     <id>.old   -> contenu actuel (bloc ou chaîne) pour vérification
#     <id>.new   -> nouveau contenu (bloc ou chaîne)
# ------------------------------------------------------------------------------
APPLY_DIR="$TMP_DIR/apply"
mkdir -p "$APPLY_DIR"
APPLY_BACKUP_DIR="$(pwd)/apply_backups_$(date +%Y%m%d_%H%M%S)"
APPLY_OK_COUNT=0
APPLY_SKIP_COUNT=0
APPLY_REJECT_COUNT=0
BSEQ=0
FILE_SEQ=0

# Émet un enregistrement d'action côté Bash (ex: sas-bases déplacés -> op S).
bash_emit_apply() {
    local op="$1" gfile="$2" ostart="$3" ocount="$4" ncnt="$5" oldcontent="$6" newcontent="$7"
    BSEQ=$((BSEQ + 1))
    local id base
    id="$(printf 'B%04d' "$BSEQ")"
    base="$APPLY_DIR/$id"
    printf '%s' "$op" > "$base.op"
    printf '%s\t%s\t%s\t%s\n' "$gfile" "$ostart" "$ocount" "$ncnt" > "$base.meta"
    printf '%s' "$oldcontent" > "$base.old"
    printf '%s' "$newcontent" > "$base.new"
}

# Vérifie que le bloc actuel du fichier Git correspond à l'enregistrement .old.
verify_block() {
    local gfile="$1" s="$2" c="$3" oldf="$4"
    [ "$c" -le 0 ] && return 0
    [ -f "$oldf" ] || return 0
    local actual
    actual="$(mktemp)"
    sed -n "${s},$((s + c - 1))p" "$gfile" > "$actual"
    local rc=1
    if diff -q "$oldf" "$actual" >/dev/null 2>&1; then
        rc=0
    fi
    rm -f "$actual"
    return $rc
}

# Applique une action (id) au fichier Git, avec sauvegarde .bak-apply.
do_apply() {
    local id="$1"
    local base="$APPLY_DIR/$id"
    local op gfile ostart ocount ncnt
    op="$(cat "$base.op" 2>/dev/null)"
    gfile="$(cut -f1 "$base.meta" 2>/dev/null)"
    ostart="$(cut -f2 "$base.meta" 2>/dev/null)"
    ocount="$(cut -f3 "$base.meta" 2>/dev/null)"
    ncnt="$(cut -f4 "$base.meta" 2>/dev/null)"

    if [ -z "$op" ] || [ -z "$gfile" ] || [ -z "$ostart" ]; then
        echo -e "   ${C_RED}[ÉCHEC] enregistrement d'action invalide ($id).${C_RESET}"
        return 1
    fi
    if [ ! -f "$gfile" ]; then
        echo -e "   ${C_RED}[ÉCHEC] fichier introuvable : $gfile${C_RESET}"
        return 1
    fi

    local oldstr newstr
    oldstr="$(cat "$base.old" 2>/dev/null)"
    newstr="$(cat "$base.new" 2>/dev/null)"

    local tmp
    tmp="$(mktemp)"

    case "$op" in
        R|D)
            if ! verify_block "$gfile" "$ostart" "$ocount" "$base.old"; then
                echo -e "   ${C_YELLOW}[SAUTÉ] le bloc actuel ne correspond plus (déjà modifié ?) -> à faire manuellement.${C_RESET}"
                rm -f "$tmp"
                return 1
            fi
            ;;
        S)
            if ! sed -n "${ostart}p" "$gfile" | grep -qF -- "$oldstr"; then
                echo -e "   ${C_YELLOW}[SAUTÉ] chaîne non trouvée à la ligne $ostart -> à faire manuellement.${C_RESET}"
                rm -f "$tmp"
                return 1
            fi
            ;;
    esac

    case "$op" in
        R)
            awk -v s="$ostart" -v c="$ocount" -v newf="$base.new" '
                BEGIN { n = 0; while ((getline l < newf) > 0) { ins[n++] = l } close(newf) }
                { if (NR >= s && NR < s + c) { if (!done) { for (i = 0; i < n; i++) print ins[i]; done = 1 } next } ; print }
            ' "$gfile" > "$tmp"
            ;;
        I)
            awk -v s="$ostart" -v newf="$base.new" '
                BEGIN { n = 0; while ((getline l < newf) > 0) { ins[n++] = l } close(newf) }
                { print }
                NR == s { for (i = 0; i < n; i++) print ins[i] }
            ' "$gfile" > "$tmp"
            ;;
        D)
            awk -v s="$ostart" -v c="$ocount" ' !(NR >= s && NR < s + c) { print } ' "$gfile" > "$tmp"
            ;;
        S)
            awk -v ln="$ostart" -v old="$oldstr" -v new="$newstr" '
                { if (NR == ln) { line = $0; idx = index(line, old); if (idx > 0) line = substr(line, 1, idx - 1) new substr(line, idx + length(old)); print line } else { print } }
            ' "$gfile" > "$tmp"
            ;;
        *)
            echo -e "   ${C_RED}[ÉCHEC] opération inconnue : $op${C_RESET}"
            rm -f "$tmp"
            return 1
            ;;
    esac

    if [ ! -f "$tmp" ]; then
        echo -e "   ${C_RED}[ÉCHEC] génération du nouveau contenu impossible.${C_RESET}"
        rm -f "$tmp"
        return 1
    fi

    mkdir -p "$APPLY_BACKUP_DIR"
    local bname
    # Nom unique (chemin complet avec / remplacés) pour éviter les collisions entre fichiers de même nom
    bname="$(printf '%s' "$gfile" | sed 's|^/||; s|/|__|g').bak-apply"
    cp -f "$gfile" "$APPLY_BACKUP_DIR/$bname" 2>/dev/null || true
    if cat "$tmp" > "$gfile" 2>/dev/null; then
        rm -f "$tmp"
        echo -e "   ${C_GREEN}[APPLIQUÉ] $gfile${C_RESET}  ${C_CYAN}(backup : $APPLY_BACKUP_DIR/$bname)${C_RESET}"
        return 0
    else
        rm -f "$tmp"
        echo -e "   ${C_RED}[ÉCHEC] écriture refusée sur $gfile${C_RESET}"
        return 1
    fi
}

# Affiche l'action et demande si on l'applique (o / n / a / q).
prompt_apply() {
    local id="$1"
    local base="$APPLY_DIR/$id"
    local op gfile ostart
    op="$(cat "$base.op" 2>/dev/null)"
    gfile="$(cut -f1 "$base.meta" 2>/dev/null)"
    ostart="$(cut -f2 "$base.meta" 2>/dev/null)"

    local op_label
    case "$op" in
        R) op_label="REMPLACER le bloc" ;;
        I) op_label="AJOUTER après la ligne" ;;
        D) op_label="SUPPRIMER le bloc" ;;
        S) op_label="REMPLACER la chaîne" ;;
        *) op_label="ACTION" ;;
    esac

    echo ""
    echo -e "  ${C_BOLD}➤ $op_label — $gfile${C_RESET}  ${C_CYAN}(ligne $ostart)${C_RESET}"
    if [ -s "$base.old" ]; then
        echo -e "   ${C_RED}-- Actuel (Git) --${C_RESET}"
        sed 's/^/      /' "$base.old"
    fi
    if [ -s "$base.new" ]; then
        echo -e "   ${C_GREEN}-- Nouveau (SAS) --${C_RESET}"
        sed 's/^/      /' "$base.new"
    fi

    if [ "$APPLY_ALL" = true ]; then
        if do_apply "$id"; then APPLY_OK_COUNT=$((APPLY_OK_COUNT + 1)); else APPLY_SKIP_COUNT=$((APPLY_SKIP_COUNT + 1)); fi
        return 0
    fi

    local ans
    while true; do
        read -r -p "   Appliquer cette modification ? [O]ui / [n]on / [a]Tout le reste / [q]uitter > " ans
        case "$ans" in
            [Oo]*) if do_apply "$id"; then APPLY_OK_COUNT=$((APPLY_OK_COUNT + 1)); else APPLY_SKIP_COUNT=$((APPLY_SKIP_COUNT + 1)); fi; return 0 ;;
            [Nn]*) APPLY_REJECT_COUNT=$((APPLY_REJECT_COUNT + 1)); return 0 ;;
            [Aa]*) APPLY_ALL=true; continue ;;
            [Qq]*) APPLY_ABORT_ALL=true; return 1 ;;
            *) echo "   (répondez : o / n / a / q)" ;;
        esac
    done
}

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

# AWK 3 : Classification fine entre modifications STRUCTURANTES (Tableau 1)
#         et différences de PARAMÈTRES / VARIABLES non structurantes (Tableau 2)
cat <<'EOF' > "$TMP_DIR/recap_siteconfig.awk"
function trim(s) {
    sub(/^[[:space:]]+/, "", s)
    sub(/[[:space:]]+$/, "", s)
    return s
}

function clean_cell(s) {
    gsub(/\t/, "  ", s)
    return trim(s)
}

function short_range(r,   n, arr) {
    n = split(r, arr, ",")
    if (n > 1) {
        return "L." arr[1] "-" arr[2]
    }
    return "L." r
}

function after_line(r,   n, arr) {
    n = split(r, arr, ",")
    return arr[n]
}

function yaml_key(s,   k) {
    if (s ~ /^[[:space:]]*(-[[:space:]]*)?[A-Za-z0-9_./-]+:[[:space:]]*/) {
        k = s
        sub(/:.*/, "", k)
        k = trim(k)
        sub(/^-[[:space:]]+/, "- ", k)
        return k
    }
    return ""
}

function bare_key(k,   b) {
    b = k
    sub(/^-[[:space:]]*/, "", b)
    return b
}

function yaml_val(s,   v) {
    v = s
    if (v ~ /^[[:space:]]*(-[[:space:]]*)?[A-Za-z0-9_./-]+:[[:space:]]*/) {
        sub(/^[[:space:]]*(-[[:space:]]*)?[A-Za-z0-9_./-]+:[[:space:]]*/, "", v)
    }
    return clean_cell(v)
}

function is_comment_or_blank(s) {
    return (s ~ /^[[:space:]]*(#.*)?$/)
}

function is_helm_control_only(s) {
    return (s ~ /^[[:space:]]*[{][{]-?[[:space:]]*(if|else|end|with|range|define|template|include)([[:space:]].*)?-?[}][}][[:space:]]*$/)
}

function has_var_or_placeholder(s) {
    if (s ~ /[{][{].*[}][}]/) return 1
    if (s ~ /\$\{[A-Za-z_][A-Za-z0-9_.-]*\}/) return 1
    if (s ~ /\$\([A-Za-z_][A-Za-z0-9_.-]*\)/) return 1
    if (s ~ /\$[A-Za-z_][A-Za-z0-9_]*/) return 1
    if (s ~ /<[A-Z][A-Z0-9_-]*>/) return 1
    return 0
}

function is_structural_schema_key(bk, oval, nval) {
    if (bk ~ /^(apiVersion|kind|group|version|op|fieldPath|target|behavior|effect|operator|protocol|type|mountPath|subPath|containerPort|serviceAccountName|automountServiceAccountToken|allowPrivilegeEscalation|privileged|readOnlyRootFilesystem|seccompProfile|image|newName|newTag)$/) {
        return 1
    }
    if (bk == "path" && (oval ~ /^\// || nval ~ /^\//)) {
        return 1
    }
    if (bk ~ /^(annotationSelector|labelSelector)$/) {
        return 1
    }
    return 0
}

function is_known_param_key(bk) {
    return (bk ~ /^(value|storage|storageClassName|claimName|secretName|configMapName|cpu|memory|ephemeral-storage|workers|replicas|backupNodes|server|namespace|host|hosts|domain|port|runAsUser|runAsGroup|fsGroup|supplementalGroups|timeout|retention|schedule|capacity|size|minAvailable|maxUnavailable|name|casServerName|instance|url|uri|ip|address|email|commonName)$/)
}

function is_valid_sas_jsonpath(p,   i) {
    if (p in sas_paths) return 1
    for (i = 1; i <= sas_pref_cnt; i++) {
        if (index(p, sas_path_prefixes[i]) == 1) return 1
    }
    return 0
}

function old_block_respects_sas_paths(arr, cnt,   i, k, v) {
    for (i = 1; i <= cnt; i++) {
        k = bare_key(yaml_key(arr[i]))
        v = yaml_val(arr[i])
        if (k == "path" && v ~ /^\//) {
            if (!is_valid_sas_jsonpath(v)) return 0
        }
    }
    return 1
}

function is_map_header_only(s) {
    return (yaml_key(s) != "" && yaml_val(s) == "")
}

# Verifie si un bloc "c" (meme asymetrique, ex: nfs {{ HOST }} -> persistentVolumeClaim ou blocs repetes)
# n'est qu'une substitution normale de variables/placeholders SAS sans ecart structurel
function is_new_block_parameterized(o_arr, o_cnt, n_arr, n_cnt,   i, in_old, o_keys, nl, nk, bk, var_leaves, param_leaves, unmatched_leaves, has_old_var) {
    if (!old_block_respects_sas_paths(o_arr, o_cnt)) return 0

    has_old_var = 0
    for (i = 1; i <= o_cnt; i++) {
        in_old[trim(o_arr[i])] = 1
        if (has_var_or_placeholder(o_arr[i])) has_old_var = 1
        nk = bare_key(yaml_key(o_arr[i]))
        if (nk != "") o_keys[nk] = 1
    }

    var_leaves = 0
    param_leaves = 0
    unmatched_leaves = 0

    for (i = 1; i <= n_cnt; i++) {
        nl = n_arr[i]
        if (is_map_header_only(nl)) continue

        if (has_var_or_placeholder(nl)) {
            var_leaves++
        } else if (trim(nl) in in_old) {
            # Ligne structurelle identique des deux cotes (ex: - op: add, path: /spec/...)
        } else {
            bk = bare_key(yaml_key(nl))
            if (bk != "" && is_known_param_key(bk) && (bk in o_keys)) {
                param_leaves++
            } else {
                unmatched_leaves++
            }
        }
    }

    if (unmatched_leaves == 0 && (var_leaves > 0 || param_leaves > 0 || has_old_var == 1)) {
        return 1
    }
    return 0
}

# Verifie si un bloc "d" (lignes en plus dans Git) correspond simplement a la repetition
# d'operations d'un template SAS parametrable (ex: plusieurs montages NFS / allowlist)
function is_repeated_template_instances(o_arr, o_cnt,   i, k, v, has_valid_path, all_list_scalars) {
    if (sas_has_placeholders == 0) return 0
    if (o_arr[1] !~ /^[[:space:]]*-[[:space:]]+/) return 0
    if (!old_block_respects_sas_paths(o_arr, o_cnt)) return 0

    has_valid_path = 0
    all_list_scalars = 1
    for (i = 1; i <= o_cnt; i++) {
        k = bare_key(yaml_key(o_arr[i]))
        v = yaml_val(o_arr[i])
        if (k != "") all_list_scalars = 0
        if (k == "path" && v ~ /^\// && is_valid_sas_jsonpath(v)) {
            has_valid_path = 1
        }
    }

    if (has_valid_path == 1 || (sas_has_jsonpath == 0 && all_list_scalars == 1)) {
        return 1
    }
    return 0
}

# Resume proprement les longs blocs de valeurs dans le Tableau 2 (evite d'afficher 180 lignes de - op: add)
function summarize_param_block(arr, cnt,   i, k, v, kept, shown, res, total_meaningful) {
    if (cnt <= 6) {
        return join_lines(arr, cnt)
    }
    shown = 0
    total_meaningful = 0
    res = ""
    for (i = 1; i <= cnt; i++) {
        if (is_map_header_only(arr[i])) continue
        k = bare_key(yaml_key(arr[i]))
        v = yaml_val(arr[i])
        if (k == "op" || (k == "path" && v ~ /^\//)) continue
        total_meaningful++
        if (shown < 5) {
            shown++
            res = res (shown > 1 ? "<BR>" : "") clean_cell(arr[i])
        }
    }
    if (shown == 0) {
        for (i = 1; i <= 5 && i <= cnt; i++) {
            res = res (i > 1 ? "<BR>" : "") clean_cell(arr[i])
        }
        res = res "<BR>... (" cnt " lignes au total)"
    } else if (total_meaningful > shown) {
        res = res "<BR>... (+" (total_meaningful - shown) " autres valeurs, " cnt " lignes)"
    }
    return res
}

function summarize_param_keys(arr, cnt,   i, k, seen, res, n) {
    res = ""
    n = 0
    for (i = 1; i <= cnt; i++) {
        if (is_map_header_only(arr[i])) continue
        k = bare_key(yaml_key(arr[i]))
        if (k == "" || k == "op") continue
        if (!(k in seen)) {
            seen[k] = 1
            n++
            if (n <= 3) {
                res = res (n > 1 ? ", " : "") k
            }
        }
    }
    if (res == "") return "(bloc valeurs)"
    if (n > 3) res = res "..."
    return res
}

# Retourne : 2 = commentaire pur (ignorer), 1 = parametre/variable (Tableau 2), 0 = structurel (Tableau 1)
function classify_single_pair(o_line, n_line,   ok, nk, bk, oval, nval, o_norm, prefix) {
    if (is_comment_or_blank(o_line) && is_comment_or_blank(n_line)) return 2
    if (is_comment_or_blank(o_line) || is_comment_or_blank(n_line)) return 0

    o_norm = o_line
    gsub(/experimentation/, "default", o_norm)
    if (trim(o_norm) == trim(n_line)) return 1

    # Cle elle-meme sous forme de placeholder SAS (ex: "{{ ANNOTATION-KEY }}: {{ ANNOTATION-VALUE }}")
    if (n_line ~ /^[[:space:]]*(-[[:space:]]*)?[{][{].*[}][}][[:space:]]*:/) return 1

    ok = yaml_key(o_line)
    nk = yaml_key(n_line)
    if (ok != nk) {
        # Si le cote SAS est un pur placeholder et le cote Git ne touche pas a un chemin JSON6902 invalide
        if (has_var_or_placeholder(n_line) && !is_map_header_only(n_line)) {
            bk = bare_key(ok)
            oval = yaml_val(o_line)
            if (!(bk == "path" && oval ~ /^\// && !is_valid_sas_jsonpath(oval))) {
                return 1
            }
        }
        return 0
    }

    bk = bare_key(ok)
    oval = yaml_val(o_line)
    nval = yaml_val(n_line)

    # Pointeur JSON6902 "path: /..." : structurel sauf si seul un placeholder {{ ... }} en fin de chemin est valorise
    if (bk == "path" && (oval ~ /^\// || nval ~ /^\//)) {
        if (index(nval, "{{") > 0) {
            prefix = substr(nval, 1, index(nval, "{{") - 1)
            if (index(oval, prefix) == 1) return 1
        }
        if (index(oval, "{{") > 0) {
            prefix = substr(oval, 1, index(oval, "{{") - 1)
            if (index(nval, prefix) == 1) return 1
        }
        return 0
    }

    if (has_var_or_placeholder(o_line) || has_var_or_placeholder(n_line)) {
        return 1
    }

    if (bk != "" && is_structural_schema_key(bk, oval, nval)) {
        return 0
    }

    if (bk != "" && is_known_param_key(bk) && oval != "" && nval != "") {
        return 1
    }

    return 0
}

function join_lines(arr, cnt,   i, res, c) {
    res = ""
    for (i = 1; i <= cnt; i++) {
        c = clean_cell(arr[i])
        res = res (i > 1 ? "<BR>" : "") c
    }
    return res
}

# --apply : écrit un enregistrement d'action applicatable dans APPLY_DIR.
# op: R (remplacer bloc) | I (insérer après ostart) | D (supprimer bloc)
# oarr/ocnt : lignes actuelles (Git) ; narr/ncnt : nouvelles lignes (SAS)
function emit_apply(op, gfile, ostart, oarr, ocnt, narr, ncnt,   i, id, base, of, nf2) {
    if (apply_dir == "") return
    id = sprintf("%s%03d", id_prefix, ++aseq)
    base = apply_dir "/" id
    print op > (base ".op"); close(base ".op")
    printf "%s\t%d\t%d\t%d\n", gfile, ostart, ocnt, ncnt > (base ".meta"); close(base ".meta")
    of = base ".old"
    for (i = 1; i <= ocnt; i++) print oarr[i] > of
    if (ocnt > 0) close(of)
    nf2 = base ".new"
    for (i = 1; i <= ncnt; i++) print narr[i] > nf2
    if (ncnt > 0) close(nf2)
}

function line_is_crit(s,   bk, v) {
    if (file ~ /(^|\/)kustomization\.ya?ml$/) return 1
    bk = bare_key(yaml_key(s))
    v = yaml_val(s)
    if (bk ~ /^(apiVersion|kind|group|version|op|fieldPath|image|newName|newTag)$/) return 1
    if (bk == "path" && v ~ /^\//) return 1
    return 0
}

function pair_severity(o_line, n_line,   ot, nt) {
    if (line_is_crit(o_line) || line_is_crit(n_line)) return "CRIT"
    ot = trim(o_line)
    nt = trim(n_line)
    if (ot == "---" || nt == "---" || ot == nt) return "INFO"
    return "WARN"
}

function block_replace_severity(o_arr, o_cnt, n_arr, n_cnt,   i) {
    for (i = 1; i <= o_cnt; i++) {
        if (line_is_crit(o_arr[i])) return "CRIT"
    }
    for (i = 1; i <= n_cnt; i++) {
        if (line_is_crit(n_arr[i])) return "CRIT"
    }
    return "WARN"
}

function flush_hunk(   i, r_arr, start_old, eff_old_cnt, eff_new_cnt, eff_old, eff_old_ln, eff_new, eff_op, ln, cls, pkey, oval, nval, loc, all_old_str, all_helm_ctrl, nk1, same_kind_list) {
    if (op == "") return

    split(old_range, r_arr, ",")
    start_old = r_arr[1] + 0

    # 1. Filtrage des lignes purement commentaires/vides a l'interieur du bloc
    #    (evite qu'un commentaire SAS adjacent a une variable ne fausse la comparaison)
    eff_old_cnt = 0
    for (i = 1; i <= old_count; i++) {
        if (!is_comment_or_blank(old_lines[i])) {
            eff_old[++eff_old_cnt] = old_lines[i]
            eff_old_ln[eff_old_cnt] = start_old + i - 1
        }
    }
    eff_new_cnt = 0
    for (i = 1; i <= new_count; i++) {
        if (!is_comment_or_blank(new_lines[i])) {
            eff_new[++eff_new_cnt] = new_lines[i]
        }
    }

    if (eff_old_cnt == 0 && eff_new_cnt == 0) {
        comment_hunks++
        op = ""; old_count = 0; new_count = 0
        return
    }

    eff_op = op
    if (eff_old_cnt == 0 && eff_new_cnt > 0) eff_op = "a"
    else if (eff_old_cnt > 0 && eff_new_cnt == 0) eff_op = "d"
    else eff_op = "c"

    # 2. Remplacement 1-pour-1 sur les lignes YAML utiles : analyse ligne par ligne
    #    (sauf si un sous-bloc de même taille remplace un groupe 100% placeholder comme hostPath: -> persistentVolumeClaim:)
    if (eff_op == "c" && eff_old_cnt == eff_new_cnt) {
        has_non_param_pair = 0
        for (i = 1; i <= eff_old_cnt; i++) {
            if (classify_single_pair(eff_old[i], eff_new[i]) == 0) {
                has_non_param_pair = 1
                break
            }
        }
        if (eff_old_cnt > 1 && has_non_param_pair == 1 && is_new_block_parameterized(eff_old, eff_old_cnt, eff_new, eff_new_cnt)) {
            loc = "L." eff_old_ln[1] "-" eff_old_ln[eff_old_cnt]
            keep_hunks++
            pkey = summarize_param_keys(eff_new, eff_new_cnt)
            print file "\t" loc "\t" pkey "\t" summarize_param_block(eff_old, eff_old_cnt) "\t" summarize_param_block(eff_new, eff_new_cnt) >> keep_out
            op = ""; old_count = 0; new_count = 0
            return
        }
        for (i = 1; i <= eff_old_cnt; i++) {
            ln = "L." eff_old_ln[i]
            cls = classify_single_pair(eff_old[i], eff_new[i])
            if (cls == 2) {
                comment_hunks++
            } else if (cls == 1) {
                keep_hunks++
                pkey = bare_key(yaml_key(eff_old[i]))
                if (pkey == "") {
                    pkey = (eff_old[i] ~ /^[[:space:]]*-[[:space:]]+/) ? "(element liste)" : "(valeur)"
                }
                oval = (yaml_key(eff_old[i]) != "") ? yaml_val(eff_old[i]) : clean_cell(eff_old[i])
                nval = (yaml_key(eff_new[i]) != "") ? yaml_val(eff_new[i]) : clean_cell(eff_new[i])
                if (oval == "") oval = clean_cell(eff_old[i])
                if (nval == "") nval = clean_cell(eff_new[i])
                print file "\t" ln "\t" pkey "\t" oval "\t" nval >> keep_out
            } else {
                action_hunks++
                sev = pair_severity(eff_old[i], eff_new[i])
                print file "\t" ln "\tREMPLACER\t" clean_cell(eff_old[i]) "\t" clean_cell(eff_new[i]) "\t" sev >> action_out
                if (apply_dir != "") {
                    split("", AO); split("", AN)
                    AO[1] = eff_old[i]; AN[1] = eff_new[i]
                    emit_apply("R", gfile_abs, eff_old_ln[i], AO, 1, AN, 1)
                }
            }
        }
        op = ""; old_count = 0; new_count = 0
        return
    }

    # 3. Remplacement multiligne asymetrique (ex: nfs {{ HOST }} -> PVC, ou blocs de montages repetes)
    if (eff_op == "c") {
        loc = (eff_old_cnt == 1) ? ("L." eff_old_ln[1]) : ("L." eff_old_ln[1] "-" eff_old_ln[eff_old_cnt])
        if (is_new_block_parameterized(eff_old, eff_old_cnt, eff_new, eff_new_cnt)) {
            keep_hunks++
            pkey = summarize_param_keys(eff_new, eff_new_cnt)
            print file "\t" loc "\t" pkey "\t" summarize_param_block(eff_old, eff_old_cnt) "\t" summarize_param_block(eff_new, eff_new_cnt) >> keep_out
        } else {
            action_hunks++
            sev = block_replace_severity(eff_old, eff_old_cnt, eff_new, eff_new_cnt)
            print file "\t" loc "\tREMPLACER\t" join_lines(eff_old, eff_old_cnt) "\t" join_lines(eff_new, eff_new_cnt) "\t" sev >> action_out
            if (apply_dir != "") {
                emit_apply("R", gfile_abs, start_old, old_lines, old_count, new_lines, new_count)
            }
        }
    }
    # 4. Lignes YAML ajoutees dans le nouveau template SAS (ou commentees cote Git)
    else if (eff_op == "a") {
        action_hunks++
        loc = (op == "a") ? ("Apres L." after_line(old_range)) : short_range(old_range)
        print file "\t" loc "\tAJOUTER\t(absent/commente Git)\t" join_lines(eff_new, eff_new_cnt) "\tCRIT" >> action_out
        if (apply_dir != "") {
            emit_apply("I", gfile_abs, start_old, old_lines, 0, new_lines, new_count)
        }
    }
    # 5. Lignes YAML presentes dans Git mais absentes du template SAS
    else if (eff_op == "d") {
        loc = (eff_old_cnt == 1) ? ("L." eff_old_ln[1]) : ("L." eff_old_ln[1] "-" eff_old_ln[eff_old_cnt])
        all_helm_ctrl = 1
        for (i = 1; i <= eff_old_cnt; i++) {
            if (!is_helm_control_only(eff_old[i])) { all_helm_ctrl = 0; break }
        }
        if (all_helm_ctrl == 1) {
            keep_hunks++
            print file "\t" loc "\t(directive Helm)\t" join_lines(eff_old, eff_old_cnt) "\t(absent - propre a Helm)" >> keep_out
        } else if (is_repeated_template_instances(eff_old, eff_old_cnt)) {
            keep_hunks++
            print file "\t" loc "\t(instances repetees)\t" summarize_param_block(eff_old, eff_old_cnt) "\t(repetition du template SAS)" >> keep_out
        } else {
            action_hunks++
            sev = (file ~ /(^|\/)kustomization\.ya?ml$/) ? "WARN" : "INFO"
            print file "\t" loc "\tSUPPRIMER?\t" join_lines(eff_old, eff_old_cnt) "\t(absent du template SAS)\t" sev >> action_out
            if (apply_dir != "") {
                emit_apply("D", gfile_abs, start_old, old_lines, old_count, new_lines, 0)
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
    aseq = 0
    action_hunks = 0
    keep_hunks = 0
    comment_hunks = 0
    sas_has_placeholders = 0
    sas_has_jsonpath = 0
    sas_pref_cnt = 0

    if (new_filepath != "") {
        while ((getline sline < new_filepath) > 0) {
            if (is_comment_or_blank(sline)) continue
            if (has_var_or_placeholder(sline)) {
                sas_has_placeholders = 1
            }
            sk = bare_key(yaml_key(sline))
            sv = yaml_val(sline)
            if (sk == "path" && sv ~ /^\//) {
                sas_has_jsonpath = 1
                if (index(sv, "{{") > 0) {
                    sas_path_prefixes[++sas_pref_cnt] = substr(sv, 1, index(sv, "{{") - 1)
                } else {
                    sas_paths[sv] = 1
                }
            }
        }
        close(new_filepath)
    }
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

# AWK 4 : Formateur de tableau ASCII multi-lignes (sans troncature)
cat <<'EOF' > "$TMP_DIR/render_table.awk"
function draw_sep(   c, i, s) {
    s = "+"
    for (c = 1; c <= ncols; c++) {
        for (i = 1; i <= W[c] + 2; i++) s = s "-"
        s = s "+"
    }
    print s
}

function wrap_cell(col_idx, text,   maxw, nseg, segs, s_idx, rem, cut, ch, pos) {
    maxw = W[col_idx]
    cell_h[col_idx] = 0
    if (text == "") {
        cell_lines[col_idx, ++cell_h[col_idx]] = ""
        return
    }
    gsub(/<BR>/, "\n", text)
    nseg = split(text, segs, "\n")
    for (s_idx = 1; s_idx <= nseg; s_idx++) {
        rem = segs[s_idx]
        if (rem == "") {
            cell_lines[col_idx, ++cell_h[col_idx]] = ""
            continue
        }
        while (length(rem) > maxw) {
            cut = maxw
            for (pos = maxw; pos >= int(maxw * 0.55); pos--) {
                ch = substr(rem, pos, 1)
                if (ch == " " || ch == "/" || ch == ",") {
                    cut = pos
                    break
                }
            }
            cell_lines[col_idx, ++cell_h[col_idx]] = substr(rem, 1, cut)
            rem = substr(rem, cut + 1)
            sub(/^ +/, "", rem)
        }
        if (length(rem) > 0) {
            cell_lines[col_idx, ++cell_h[col_idx]] = rem
        }
    }
}

function badge_color(sev) {
    if (sev == "CRIT") return BG_RED
    if (sev == "WARN") return BG_ORANGE
    if (sev == "INFO") return BG_YELLOW
    return ""
}

function print_row_from_cells(sev,   max_h, c, r, line_out, val, pad_len, pad, bcol) {
    max_h = 1
    for (c = 1; c <= ncols; c++) {
        if (cell_h[c] > max_h) max_h = cell_h[c]
    }
    bcol = (use_color == "1") ? badge_color(sev) : ""
    for (r = 1; r <= max_h; r++) {
        line_out = "|"
        for (c = 1; c <= ncols; c++) {
            val = (r <= cell_h[c]) ? cell_lines[c, r] : ""
            pad_len = W[c] - length(val)
            pad = (pad_len > 0) ? sprintf("%*s", pad_len, "") : ""
            if (c == 3 && val != "" && bcol != "") {
                line_out = line_out bcol " " val pad " " RST "|"
            } else {
                line_out = line_out " " val pad " |"
            }
        }
        print line_out
    }
}

BEGIN {
    FS = "\t"
    ESC = sprintf("%c", 27)
    BG_RED = ESC "[1;97;48;5;160m"
    BG_ORANGE = ESC "[1;30;48;5;208m"
    BG_YELLOW = ESC "[1;30;48;5;226m"
    RST = ESC "[0m"

    ncols = split(widths, W, ",")
    split(headers, H, "|")
    draw_sep()
    for (c = 1; c <= ncols; c++) {
        wrap_cell(c, H[c])
    }
    print_row_from_cells("")
    draw_sep()
}

NF >= 1 {
    for (c = 1; c <= ncols; c++) {
        wrap_cell(c, (c <= NF ? $c : ""))
    }
    print_row_from_cells(NF >= 6 ? $6 : "")
    draw_sep()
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
        clean_cp="$(printf '%s' "$cp" | tr '\t' ' ')"
        printf '%s\tL.%s\tCORRIGER\t%s\t(fichier introuvable dans Git)\tCRIT\n' "$kf" "$ln" "$clean_cp" >> "$TABLE1_STRUCTURAL_TSV"
    done < "$TMP_DIR/missing_in_git.txt"
fi

if [ "$UNUSED_COUNT" -gt 0 ]; then
    echo ""
    echo -e "  ${C_CYAN}[INFO] Fichiers présents dans site-config/ mais non utilisés dans kustomization.yaml (ignorés) :${C_RESET}"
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
            clean_raw="$(printf '%s' "$raw_cand" | tr '\t' ' ')"
            if [ -n "$suggestion" ]; then
                echo -e "    ${C_RED}[DÉPLACÉ]${C_RESET} Fichier ${C_BOLD}$kf${C_RESET}, ligne ${C_BOLD}$ln${C_RESET} : « $raw_cand » -> ${C_GREEN}$suggestion${C_RESET}"
                printf '%s\tL.%s\tREMPLACER\t%s\t%s\tCRIT\n' "$kf" "$ln" "$clean_raw" "$suggestion" >> "$TABLE1_STRUCTURAL_TSV"
                if [ "$APPLY_MODE" = true ]; then
                    bash_emit_apply "S" "$DEPLOY_DIR/$kf" "$ln" 1 1 "$clean_raw" "$suggestion"
                fi
            else
                echo -e "    ${C_RED}[SUPPRIMÉ]${C_RESET} Fichier ${C_BOLD}$kf${C_RESET}, ligne ${C_BOLD}$ln${C_RESET} : « $raw_cand » n'existe plus dans sas-bases !"
                printf '%s\tL.%s\tSUPPRIMER\t%s\t(supprime du nouveau sas-bases)\tCRIT\n' "$kf" "$ln" "$clean_raw" >> "$TABLE1_STRUCTURAL_TSV"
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
section "3. ANALYSE DES YAML ACTIFS DE SITE-CONFIG FACE À LA NOUVELLE RELEASE"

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

    local cands_file="$TMP_DIR/cands.txt"
    awk -F'\t' -v b="$bname" '$1 == b { print $2 }' "$TMP_DIR/new_by_base.tsv" > "$cands_file"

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
COUNT_PARAMS_ONLY=0
COUNT_STRUCTURAL=0
COUNT_NO_MATCH=0

# Si --apply, on demande à l'AWK d'émettre des actions applicatables ; sinon vide.
if [ "$APPLY_MODE" = true ]; then
    APPLY_DIR_ARG="$APPLY_DIR"
else
    APPLY_DIR_ARG=""
fi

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
    f_actions="$TMP_DIR/sc_actions.tsv"
    f_keep="$TMP_DIR/sc_keep.tsv"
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

    FILE_SEQ=$((FILE_SEQ + 1))
    awk -v file="$rel_path" \
        -v new_filepath="$new_file" \
        -v action_out="$f_actions" \
        -v keep_out="$f_keep" \
        -v stats_out="$f_stats" \
        -v apply_dir="$APPLY_DIR_ARG" \
        -v id_prefix="F${FILE_SEQ}" \
        -v gfile_abs="$git_file" \
        -f "$TMP_DIR/recap_siteconfig.awk" "$ndiff_tmp"

    IFS='|' read -r action_hunks keep_hunks comment_hunks < "$f_stats"

    if [ "$action_hunks" -eq 0 ]; then
        COUNT_PARAMS_ONLY=$((COUNT_PARAMS_ONLY + 1))
        echo -e "  ${C_GREEN}[OK - VARIABLES/PARAMÈTRES SEULS]${C_RESET} $rel_path  ${C_CYAN}(<- $matched_rel | ${keep_hunks} paramètre(s))${C_RESET}"
        {
            echo ""
            echo "--- [OK - VARIABLES/PARAMÈTRES SEULS] $rel_path (<- $matched_rel) ---"
            cat "$udiff_tmp"
        } >> "$REPORT_FILE"
    else
        COUNT_STRUCTURAL=$((COUNT_STRUCTURAL + 1))
        echo -e "  ${C_YELLOW}[MODIF STRUCTURANTE]${C_RESET}             ${C_BOLD}$rel_path${C_RESET}  ${C_CYAN}(<- $matched_rel | ${action_hunks} modif(s) structurante(s), ${keep_hunks} paramètre(s))${C_RESET}"
        {
            echo ""
            echo "--- [MODIF STRUCTURANTE] $rel_path (comparé à $matched_rel) ---"
            cat "$udiff_tmp"
            echo ""
        } >> "$REPORT_FILE"

        if [ "$SHOW_FULL" = true ]; then
            sed 's/^/      /' "$udiff_tmp"
            echo ""
        fi
    fi

    if [ -s "$f_actions" ]; then
        cat "$f_actions" >> "$TABLE1_STRUCTURAL_TSV"
    fi
    if [ -s "$f_keep" ]; then
        cat "$f_keep" >> "$TABLE2_PARAMS_TSV"
    fi
done < "$TMP_DIR/active_siteconfig.txt"

# ------------------------------------------------------------------------------
# 5. Affichage des deux tableaux récapitulatifs finaux
# ------------------------------------------------------------------------------
section "4. TABLEAUX RÉCAPITULATIFS"

STRUCT_ROW_COUNT=$(wc -l < "$TABLE1_STRUCTURAL_TSV" | tr -d ' ')
PARAM_ROW_COUNT=$(wc -l < "$TABLE2_PARAMS_TSV" | tr -d ' ')

# --- TABLEAU 1 : Modifications structurantes à apporter ---
echo ""
echo -e "${C_BOLD}${C_YELLOW}TABLEAU 1 : RÉCAPITULATIF DES MODIFICATIONS STRUCTURANTES À APPORTER (${STRUCT_ROW_COUNT})${C_RESET}"
echo -e "  Importance : ${C_BG_RED} ROUGE = Critique ${C_RESET} (kustomization / schéma K8s / ajout SAS)   ${C_BG_ORANGE} ORANGE = Moyen ${C_RESET} (sélecteur / valeur à adapter)   ${C_BG_YELLOW} JAUNE = Mineur ${C_RESET} (ajout local à vérifier)"
echo -e "\nTABLEAU 1 : RECAPITULATIF DES MODIFICATIONS STRUCTURANTES A APPORTER ($STRUCT_ROW_COUNT)" >> "$REPORT_FILE"

if [ -s "$TABLE1_STRUCTURAL_TSV" ]; then
    if [ "$USE_COLOR_TTY" = "1" ]; then
        awk -v widths="38,11,10,35,35" \
            -v use_color="1" \
            -v headers="Fichier (Git)|Ligne(s)|Action|Actuel (Git)|Attendu (Nouvel Asset SAS)" \
            -f "$TMP_DIR/render_table.awk" "$TABLE1_STRUCTURAL_TSV"
        awk -v widths="38,11,10,35,35" \
            -v use_color="0" \
            -v headers="Fichier (Git)|Ligne(s)|Action|Actuel (Git)|Attendu (Nouvel Asset SAS)" \
            -f "$TMP_DIR/render_table.awk" "$TABLE1_STRUCTURAL_TSV" >> "$REPORT_FILE"
    else
        awk -v widths="38,11,10,35,35" \
            -v use_color="0" \
            -v headers="Fichier (Git)|Ligne(s)|Action|Actuel (Git)|Attendu (Nouvel Asset SAS)" \
            -f "$TMP_DIR/render_table.awk" "$TABLE1_STRUCTURAL_TSV" | tee -a "$REPORT_FILE"
    fi
else
    echo -e "  ${C_GREEN}Aucune modification structurante à apporter sur vos fichiers actifs !${C_RESET}"
    echo "  Aucune modification structurante a apporter sur vos fichiers actifs." >> "$REPORT_FILE"
fi

# --- TABLEAU 2 : Rappel des valeurs de paramètres / variables non structurantes ---
echo ""
echo -e "${C_BOLD}${C_CYAN}TABLEAU 2 : RAPPEL DES VALEURS DE PARAMÈTRES & VARIABLES - NON STRUCTURANT (${PARAM_ROW_COUNT})${C_RESET}"
echo -e "\nTABLEAU 2 : RAPPEL DES VALEURS DE PARAMETRES & VARIABLES - NON STRUCTURANT ($PARAM_ROW_COUNT)" >> "$REPORT_FILE"

if [ -s "$TABLE2_PARAMS_TSV" ]; then
    awk -v widths="38,10,21,33,33" \
        -v headers="Fichier (Git)|Ligne(s)|Parametre / Cle|Valeur Git (Actuelle)|Placeholder / Defaut SAS" \
        -f "$TMP_DIR/render_table.awk" "$TABLE2_PARAMS_TSV" | tee -a "$REPORT_FILE"
else
    echo "  (Aucune différence de paramètre ou variable détectée)"
    echo "  (Aucune difference de parametre ou variable detectee)" >> "$REPORT_FILE"
fi

# --- Synthèse courte en pied de page ---
echo ""
echo -e "${C_BOLD}Synthèse finale (${ACTIVE_COUNT} YAML actifs analysés) :${C_RESET}"
echo -e "  - Fichiers identiques                         : ${C_GREEN}${COUNT_IDENTICAL}${C_RESET}"
echo -e "  - Fichiers avec paramètres/variables seuls    : ${C_GREEN}${COUNT_PARAMS_ONLY}${C_RESET} (${PARAM_ROW_COUNT} paramètre(s) rappelés dans le Tableau 2)"
echo -e "  - Fichiers avec modifications structurantes   : ${C_YELLOW}${COUNT_STRUCTURAL}${C_RESET} (${STRUCT_ROW_COUNT} entrée(s) à traiter dans le Tableau 1)"
echo -e "  - Fichiers 100% custom Git (sans réf. SAS)    : ${C_CYAN}${COUNT_NO_MATCH}${C_RESET}"
echo -e "  - Rapport complet (tableaux + diffs unifiés)  : ${C_CYAN}${REPORT_FILE}${C_RESET}"
echo ""

# ------------------------------------------------------------------------------
# 5. APPLICATION INTERACTIVE DES MODIFICATIONS STRUCTURANTES (--apply)
#    Après les deux tableaux, propose pour chaque modification structurante de
#    l'appliquer ou non dans le repo Git (prévisualisation + vérification + backup).
# ------------------------------------------------------------------------------
if [ "$APPLY_MODE" = true ]; then
    section "5. APPLICATION DES MODIFICATIONS DANS LE REPO GIT (--apply)"

    APPLY_ALL=false
    APPLY_ABORT_ALL=false
    APPLY_TOTAL=0
    for m in "$APPLY_DIR"/*.meta; do
        [ -e "$m" ] || continue
        APPLY_TOTAL=$((APPLY_TOTAL + 1))
    done

    if [ "$APPLY_TOTAL" -eq 0 ]; then
        echo -e "  ${C_GREEN}Aucune modification structurante applicatable détectée — rien à faire.${C_RESET}"
    else
        echo ""
        echo -e "  ${C_BOLD}Mode MODIFICATION actif.${C_RESET} ${C_BOLD}${APPLY_TOTAL}${C_RESET} modification(s) structurante(s) applicatable(s)."
        echo -e "  Chaque action est ${C_BOLD}prévisualisée${C_RESET}, ${C_BOLD}vérifiée${C_RESET} et le fichier ${C_BOLD}sauvegardé${C_RESET} avant écriture."
        echo -e "  Sauvegardes regroupées dans : ${C_CYAN}$APPLY_BACKUP_DIR${C_RESET}"
        echo -e "  (Les différences de PARAMÈTRES du Tableau 2 ne sont PAS appliquées automatiquement.)"

        # Recense les actions : id <TAB> gfile <TAB> ostart
        : > "$TMP_DIR/apply_list.tsv"
        for m in "$APPLY_DIR"/*.meta; do
            [ -e "$m" ] || continue
            aid="$(basename "$m" .meta)"
            gf="$(cut -f1 "$m")"
            ost="$(cut -f2 "$m")"
            printf '%s\t%s\t%s\n' "$aid" "$gf" "$ost" >> "$TMP_DIR/apply_list.tsv"
        done

        # Fichier par fichier (ordre d'analyse), et dans chaque fichier du bas vers le haut
        cut -f2 "$TMP_DIR/apply_list.tsv" | sort -u > "$TMP_DIR/apply_files.txt"
        while IFS= read -r gf <&4; do
            [ -z "$gf" ] && continue
            awk -F'\t' -v g="$gf" '$2 == g { print $1 "\t" $3 }' "$TMP_DIR/apply_list.tsv" \
                | sort -t"$(printf '\t')" -k2,2nr > "$TMP_DIR/apply_one_file.tsv"
            while IFS=$'\t' read -r aid ost <&3; do
                [ -z "$aid" ] && continue
                prompt_apply "$aid"
                if [ "$APPLY_ABORT_ALL" = true ]; then
                    break
                fi
            done 3< "$TMP_DIR/apply_one_file.tsv"
            if [ "$APPLY_ABORT_ALL" = true ]; then
                break
            fi
        done 4< "$TMP_DIR/apply_files.txt"

        if [ "$APPLY_ABORT_ALL" = true ]; then
            echo -e "\n  ${C_YELLOW}Arrêt demandé — les actions restantes n'ont pas été traitées.${C_RESET}"
        fi
    fi

    echo ""
    echo -e "${C_BOLD}Bilan de l'application :${C_RESET}"
    echo -e "  - Appliquées              : ${C_GREEN}${APPLY_OK_COUNT}${C_RESET}"
    echo -e "  - Sautées (vérif. échouée): ${C_YELLOW}${APPLY_SKIP_COUNT}${C_RESET} (à faire manuellement)"
    echo -e "  - Refusées                : ${C_RED}${APPLY_REJECT_COUNT}${C_RESET}"
    if [ -d "$APPLY_BACKUP_DIR" ] && [ -n "$(ls -A "$APPLY_BACKUP_DIR" 2>/dev/null)" ]; then
        echo -e "  - Sauvegardes (.bak-apply): ${C_CYAN}$APPLY_BACKUP_DIR${C_RESET}"
    fi
    echo -e "  ${C_BOLD}Conseil :${C_RESET} vérifiez avec git diff, puis relancez ${C_CYAN}./run.sh${C_RESET} (kustomize) si besoin."
    echo ""
fi
