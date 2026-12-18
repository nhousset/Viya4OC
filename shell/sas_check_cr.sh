#!/bin/bash

###############################################################################
# Script de contrôle syntaxique YAML et d'affichage des diffs sur la CR SAS Viya
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

if [ -f "${SCRIPT_DIR}/sas_env.conf" ]; then
    # shellcheck source=sas_env.conf
    source "${SCRIPT_DIR}/sas_env.conf"
fi

DEFAULT_CR_FILE="${CR_TARGET_FILE:-../chart/templates/sas/viya-sasdeployment.yaml}"
FILE="${DEFAULT_CR_FILE}"
YAML_ONLY=0

show_usage() {
    cat <<EOF
Usage :
  $0 [options] [fichier_yaml]

Options :
  -y, --yaml-only   Exécute uniquement la vérification de syntaxe YAML (sans afficher les diffs Git)
  -h, --help        Affiche cette aide

Par défaut, contrôle le fichier CR : ${DEFAULT_CR_FILE}
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help)
            show_usage
            exit 0
            ;;
        -y|--yaml-only)
            YAML_ONLY=1
            shift
            ;;
        -*)
            error "Option inconnue : $1"
            show_usage
            exit 1
            ;;
        *)
            FILE="$1"
            shift
            ;;
    esac
done

EXPECT_SAS_CR=0
if [[ "$(basename "${FILE}")" == *sasdeployment* ]]; then
    EXPECT_SAS_CR=1
fi

###############################################################################
# Fonction de validation syntaxique YAML (CR + fichiers YAML embarqués)
###############################################################################

validate_yaml_syntax() {
    local target_file="$1"
    local expect_cr="$2"

    if [ ! -s "${target_file}" ]; then
        error "Le fichier '${target_file}' est vide."
        return 1
    fi

    if LC_ALL=C grep -q $'\r' "${target_file}" 2>/dev/null; then
        warning "Des fins de lignes Windows (CRLF) ont été détectées dans '${target_file}'."
    fi

    # 1. Validation complète via Python + PyYAML (supporte Helm {{ ... }}, clés dupliquées et YAML embarqués dans userContent)
    local py_bin=""
    if command -v python3 >/dev/null 2>&1 && python3 -c "import yaml" >/dev/null 2>&1; then
        py_bin="python3"
    elif command -v python >/dev/null 2>&1 && python -c "import yaml" >/dev/null 2>&1; then
        py_bin="python"
    fi

    if [ -n "${py_bin}" ]; then
        PYTHONIOENCODING=utf-8 "${py_bin}" - "${target_file}" "${expect_cr}" <<'PYEOF'
# -*- coding: utf-8 -*-
from __future__ import print_function
import io
import re
import sys
import yaml

try:
    TEXT_TYPES = (basestring,)
except NameError:
    TEXT_TYPES = (str,)

RED = "\033[0;31m"
GREEN = "\033[0;32m"
YELLOW = "\033[1;33m"
BLUE = "\033[0;34m"
CYAN = "\033[0;36m"
NC = "\033[0m"


def ok(msg):
    print("{}[OK]{} {}".format(GREEN, NC, msg))


def info(msg):
    print("{}[INFO]{} {}".format(BLUE, NC, msg))


def warn(msg):
    print("{}[WARNING]{} {}".format(YELLOW, NC, msg))


def err(msg):
    sys.stderr.write("{}[ERROR]{} {}\n".format(RED, NC, msg))


def format_snippet(text, line_num, col_num=None, context=2):
    lines = text.splitlines()
    if not lines or line_num < 1 or line_num > len(lines):
        return ""
    start = max(1, line_num - context)
    end = min(len(lines), line_num + context)
    out = []
    for i in range(start, end + 1):
        raw_line = lines[i - 1]
        is_err = (i == line_num)
        prefix = ">>> {:5d} | ".format(i) if is_err else "    {:5d} | ".format(i)
        if len(raw_line) > 130:
            focus = max(0, (col_num - 1) if (is_err and col_num) else 0)
            win_start = max(0, focus - 55)
            win_end = min(len(raw_line), win_start + 115)
            p_dots = "..." if win_start > 0 else ""
            s_dots = "..." if win_end < len(raw_line) else ""
            disp = p_dots + raw_line[win_start:win_end] + s_dots
            out.append(prefix + disp)
            if is_err and col_num and col_num >= 1:
                caret = len(prefix) + len(p_dots) + max(0, (col_num - 1) - win_start)
                out.append(" " * caret + "^")
        else:
            out.append(prefix + raw_line)
            if is_err and col_num and col_num >= 1:
                caret = len(prefix) + max(0, col_num - 1)
                out.append(" " * caret + "^")
    return "\n".join(out)


def check_unclosed_helm_tags(text):
    # Neutralise les commentaires Helm multi-lignes en préservant le nombre de lignes
    cleaned = re.sub(
        r"\{\{-?\s*/\*[\s\S]*?\*/\s*-?\}\}",
        lambda m: "\n" * m.group(0).count("\n"),
        text,
    )
    problems = []
    for lineno, line in enumerate(cleaned.splitlines(), 1):
        idx = 0
        while True:
            start = line.find("{{", idx)
            if start == -1:
                break
            end = line.find("}}", start + 2)
            next_open = line.find("{{", start + 2)
            if end == -1 or (next_open != -1 and next_open < end):
                problems.append((lineno, start + 1))
                break
            idx = end + 2
    return problems


def neutralize_helm(text):
    had_control_blocks = False
    out = re.sub(
        r"\{\{-?\s*/\*[\s\S]*?\*/\s*-?\}\}",
        lambda m: "\n" * m.group(0).count("\n"),
        text,
    )
    ctrl_re = re.compile(
        r"^\s*\{\{-?\s*(if|else|end|range|with|define|template|include|block)\b(?:(?!\}\}).)*\}\}\s*$"
    )
    standalone_re = re.compile(r"^\s*\{\{(?:(?!\}\}).)*\}\}\s*$")
    inline_ifelse_re = re.compile(
        r"\{\{-?\s*(?:if|with)\b.*?-?\}\}(.*?)\{\{-?\s*else\b.*?-?\}\}.*?\{\{-?\s*end\s*-?\}\}"
    )

    processed = []
    for line in out.splitlines():
        if ctrl_re.match(line):
            had_control_blocks = True
            processed.append("# helm-control")
            continue
        if standalone_re.match(line):
            processed.append("# helm-expr")
            continue
        if "{{" in line:
            if re.search(r"\{\{-?\s*(?:if|else|end|range|with)\b", line):
                had_control_blocks = True
            line = inline_ifelse_re.sub(r"\1", line)
            line = re.sub(r"\{\{-?.*?-?\}\}", "HELM_TPL_VALUE", line)
        processed.append(line)

    res = "\n".join(processed)
    if text.endswith("\n"):
        res += "\n"
    return res, had_control_blocks


def make_loader(key_lines_out=None, strict_duplicates=True, dup_warnings=None):
    class UniqueKeySafeLoader(yaml.SafeLoader):
        pass

    def construct_mapping(loader, node, deep=False):
        seen = {}
        for key_node, _ in node.value:
            if key_node.tag == "tag:yaml.org,2002:merge":
                continue
            key = loader.construct_object(key_node, deep=deep)
            try:
                hash(key)
            except TypeError:
                continue
            k_line = key_node.start_mark.line + 1
            if key_lines_out is not None and isinstance(key, TEXT_TYPES):
                key_lines_out.setdefault(key, k_line)
            if key in seen:
                msg = "clé YAML dupliquée '{}' (déjà définie à la ligne {})".format(
                    key, seen[key]
                )
                if strict_duplicates:
                    raise yaml.constructor.ConstructorError(
                        "dans un mapping YAML",
                        node.start_mark,
                        msg,
                        key_node.start_mark,
                    )
                elif dup_warnings is not None:
                    dup_warnings.append((k_line, msg))
            else:
                seen[key] = k_line
        return yaml.SafeLoader.construct_mapping(loader, node, deep=deep)

    UniqueKeySafeLoader.add_constructor(
        yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG,
        construct_mapping,
    )
    return UniqueKeySafeLoader


def parse_yaml_text(text):
    key_lines = {}
    dup_warnings = []
    try:
        loader_cls = make_loader(
            key_lines_out=key_lines,
            strict_duplicates=True,
            dup_warnings=dup_warnings,
        )
        docs = list(yaml.load_all(text, Loader=loader_cls))
        return docs, key_lines, dup_warnings, False
    except yaml.YAMLError as raw_exc:
        if "{{" not in text:
            raise raw_exc
        # Second essai après neutralisation des expressions Helm non quotées
        neutralized, had_ctrl = neutralize_helm(text)
        key_lines = {}
        dup_warnings = []
        loader_cls = make_loader(
            key_lines_out=key_lines,
            strict_duplicates=(not had_ctrl),
            dup_warnings=dup_warnings,
        )
        docs = list(yaml.load_all(neutralized, Loader=loader_cls))
        return docs, key_lines, dup_warnings, True


def describe_yaml_error(exc, source_text):
    mark = getattr(exc, "problem_mark", None) or getattr(exc, "context_mark", None)
    problem = getattr(exc, "problem", None)
    context = getattr(exc, "context", None)
    if problem and context:
        detail = "{} ({})".format(problem, context)
    elif problem:
        detail = str(problem)
    else:
        detail = str(exc)

    if mark is not None:
        line_num = mark.line + 1
        col_num = mark.column + 1
        snippet = format_snippet(source_text, line_num, col_num)
        return line_num, col_num, detail, snippet
    return None, None, detail, ""


def collect_embedded_yaml(obj):
    if isinstance(obj, dict):
        for k, v in obj.items():
            if (
                isinstance(k, TEXT_TYPES)
                and k.lower().endswith((".yaml", ".yml"))
                and isinstance(v, TEXT_TYPES)
            ):
                yield k, v
            elif isinstance(v, (dict, list)):
                for item in collect_embedded_yaml(v):
                    yield item
    elif isinstance(obj, list):
        for elem in obj:
            for item in collect_embedded_yaml(elem):
                yield item


def main():
    filepath = sys.argv[1]
    expect_cr = sys.argv[2] == "1"

    try:
        with io.open(filepath, "r", encoding="utf-8") as f:
            content = f.read()
    except UnicodeDecodeError as uerr:
        err("Encodage UTF-8 invalide dans '{}' : {}".format(filepath, uerr))
        sys.exit(1)
    except IOError as ioerr:
        err("Impossible de lire '{}' : {}".format(filepath, ioerr))
        sys.exit(1)

    has_errors = False

    # 1. Contrôle des balises Helm {{ ... }} non refermées dans le fichier global
    helm_issues = check_unclosed_helm_tags(content)
    for lineno, colno in helm_issues:
        has_errors = True
        err(
            "Balise Helm '{{{{' non refermée par '}}}}' dans '{}' (ligne {}, colonne {}) :".format(
                filepath, lineno, colno
            )
        )
        sys.stderr.write(format_snippet(content, lineno, colno) + "\n\n")

    # 2. Validation YAML globale du fichier CR
    try:
        docs, outer_key_lines, outer_dups, used_helm = parse_yaml_text(content)
    except yaml.YAMLError as yexc:
        line_num, col_num, detail, snippet = describe_yaml_error(yexc, content)
        if line_num is not None:
            err(
                "Syntaxe YAML invalide dans '{}' (ligne {}, colonne {}) :\n  -> {}".format(
                    filepath, line_num, col_num, detail
                )
            )
            if snippet:
                sys.stderr.write(snippet + "\n")
        else:
            err("Syntaxe YAML invalide dans '{}' : {}".format(filepath, detail))
        sys.exit(1)

    for dup_line, dup_msg in outer_dups:
        warn("{} (ligne {})".format(dup_msg, dup_line))

    non_empty_docs = [d for d in docs if d is not None]
    if not non_empty_docs:
        err("Aucun document YAML valide trouvé dans '{}'.".format(filepath))
        sys.exit(1)

    for idx, doc in enumerate(non_empty_docs, 1):
        if not isinstance(doc, (dict, list)):
            err(
                "Le document YAML #{} dans '{}' est un scalaire brut au lieu d'un objet YAML (':' manquant ?).".format(
                    idx, filepath
                )
            )
            sys.exit(1)

    if used_helm:
        info("Expressions Helm '{{ ... }}' détectées et prises en compte lors de l'analyse.")

    # 3. Vérification de la structure Kubernetes SASDeployment
    sas_cr_doc = None
    for doc in non_empty_docs:
        if isinstance(doc, dict) and doc.get("kind") == "SASDeployment":
            sas_cr_doc = doc
            break

    if expect_cr:
        if sas_cr_doc is None:
            err("Aucun document Kubernetes 'kind: SASDeployment' trouvé dans '{}'.".format(filepath))
            has_errors = True
        else:
            for req_field in ("apiVersion", "kind", "metadata", "spec"):
                if req_field not in sas_cr_doc or sas_cr_doc[req_field] is None:
                    err("Champ obligatoire '{}' manquant ou vide dans SASDeployment.".format(req_field))
                    has_errors = True
            if isinstance(sas_cr_doc.get("spec"), dict) is False:
                err("Le champ 'spec' de SASDeployment doit être un mapping YAML.")
                has_errors = True

    if not has_errors:
        if sas_cr_doc is not None:
            ok(
                "Syntaxe YAML principale valide ({} document(s), kind: SASDeployment)".format(
                    len(non_empty_docs)
                )
            )
        else:
            ok("Syntaxe YAML principale valide ({} document(s))".format(len(non_empty_docs)))

    # 4. Validation des fichiers YAML embarqués dans spec.userContent (kustomization.yaml, site-config/*.yaml, etc.)
    embedded_count = 0
    patch_count = 0
    embedded_errors = 0

    if sas_cr_doc and isinstance(sas_cr_doc.get("spec"), dict):
        user_content = sas_cr_doc["spec"].get("userContent")
        if user_content:
            for emb_path, emb_text in collect_embedded_yaml(user_content):
                embedded_count += 1
                cr_line = outer_key_lines.get(emb_path)
                loc_suffix = (
                    " (déclaré ligne {} du CR)".format(cr_line) if cr_line else ""
                )

                emb_helm_issues = check_unclosed_helm_tags(emb_text)
                for lineno, colno in emb_helm_issues:
                    embedded_errors += 1
                    has_errors = True
                    err(
                        "Fichier embarqué '{}'{} — balise Helm '{{{{' non refermée (ligne interne {}, col {}) :".format(
                            emb_path, loc_suffix, lineno, colno
                        )
                    )
                    sys.stderr.write(format_snippet(emb_text, lineno, colno) + "\n\n")

                try:
                    subdocs, _, sub_dups, _ = parse_yaml_text(emb_text)
                except yaml.YAMLError as sub_exc:
                    embedded_errors += 1
                    has_errors = True
                    l_num, c_num, detail, snippet = describe_yaml_error(sub_exc, emb_text)
                    if l_num is not None:
                        err(
                            "Fichier YAML embarqué '{}'{} invalide (ligne interne {}, colonne {}) :\n  -> {}".format(
                                emb_path, loc_suffix, l_num, c_num, detail
                            )
                        )
                        if snippet:
                            sys.stderr.write(snippet + "\n\n")
                    else:
                        err(
                            "Fichier YAML embarqué '{}'{} invalide : {}".format(
                                emb_path, loc_suffix, detail
                            )
                        )
                    continue

                for dup_line, dup_msg in sub_dups:
                    warn("Fichier embarqué '{}' : {} (ligne interne {})".format(emb_path, dup_msg, dup_line))

                for s_idx, subdoc in enumerate(subdocs, 1):
                    if subdoc is None:
                        continue
                    if not isinstance(subdoc, (dict, list)):
                        embedded_errors += 1
                        has_errors = True
                        err(
                            "Fichier YAML embarqué '{}'{} (doc #{}) : scalaire brut détecté au lieu d'un mapping/liste YAML (':' manquant ?).".format(
                                emb_path, loc_suffix, s_idx
                            )
                        )
                        continue

                    # Contrôle supplémentaire du champ 'patch' dans les PatchTransformer Kustomize
                    if (
                        isinstance(subdoc, dict)
                        and subdoc.get("kind") == "PatchTransformer"
                        and isinstance(subdoc.get("patch"), TEXT_TYPES)
                        and subdoc.get("patch").strip()
                    ):
                        patch_count += 1
                        patch_text = subdoc["patch"]
                        try:
                            p_docs, _, _, _ = parse_yaml_text(patch_text)
                            for p_doc in p_docs:
                                if p_doc is not None and not isinstance(p_doc, (dict, list)):
                                    raise yaml.YAMLError(
                                        "Le patch Kustomize doit être un objet ou une liste YAML/JSON6902"
                                    )
                        except yaml.YAMLError as p_exc:
                            embedded_errors += 1
                            has_errors = True
                            l_num, c_num, detail, snippet = describe_yaml_error(p_exc, patch_text)
                            if l_num is not None:
                                err(
                                    "Patch Kustomize invalide dans '{}'{} (champ 'patch', ligne {}, colonne {}) :\n  -> {}".format(
                                        emb_path, loc_suffix, l_num, c_num, detail
                                    )
                                )
                                if snippet:
                                    sys.stderr.write(snippet + "\n\n")
                            else:
                                err(
                                    "Patch Kustomize invalide dans '{}'{} : {}".format(
                                        emb_path, loc_suffix, detail
                                    )
                                )

    if embedded_count > 0:
        if embedded_errors == 0:
            ok(
                "{} fichier(s) YAML embarqué(s) dans userContent validé(s) (dont {} PatchTransformer)".format(
                    embedded_count, patch_count
                )
            )
        else:
            err(
                "{} erreur(s) détectée(s) parmi les {} fichier(s) YAML embarqué(s) dans userContent.".format(
                    embedded_errors, embedded_count
                )
            )

    sys.exit(1 if has_errors else 0)


if __name__ == "__main__":
    main()
PYEOF
        return $?
    fi

    # 2. Fallbacks si Python + PyYAML n'est pas installé (yq -> yamllint -> ruby -> awk)
    local tmp_sanitized
    tmp_sanitized=$(mktemp "${TMPDIR:-/tmp}/sas-check-cr.XXXXXX.yaml")

    # Neutralise les directives et expressions Helm en préservant exactement les numéros de lignes
    sed \
        -e 's/^[[:space:]]*{{[^}]*}}[[:space:]]*$/# helm-directive/' \
        -e 's/{{[^}]*}}/HELM_TPL_VALUE/g' \
        "${target_file}" > "${tmp_sanitized}"

    local rc=0

    if command -v yq >/dev/null 2>&1; then
        info "Validation YAML via 'yq' (PyYAML non disponible)..."
        if yq --version 2>&1 | grep -qi "mikefarah"; then
            yq eval '.' "${tmp_sanitized}" >/dev/null || rc=$?
        else
            yq '.' "${tmp_sanitized}" >/dev/null || rc=$?
        fi
        rm -f "${tmp_sanitized}"
        if [ $rc -eq 0 ]; then
            success "Syntaxe YAML validée via yq"
        else
            error "Syntaxe YAML invalide détectée par yq dans '${target_file}'"
        fi
        return $rc
    fi

    if command -v yamllint >/dev/null 2>&1; then
        info "Validation YAML via 'yamllint' (PyYAML non disponible)..."
        yamllint -d "{extends: relaxed, rules: {line-length: disable, trailing-spaces: disable, new-lines: disable, empty-lines: disable, comments: disable, comments-indentation: disable, indentation: disable}}" "${tmp_sanitized}" || rc=$?
        rm -f "${tmp_sanitized}"
        if [ $rc -eq 0 ]; then
            success "Syntaxe YAML validée via yamllint"
        else
            error "Syntaxe YAML invalide détectée par yamllint dans '${target_file}'"
        fi
        return $rc
    fi

    if command -v ruby >/dev/null 2>&1; then
        info "Validation YAML via 'ruby' (PyYAML non disponible)..."
        ruby -ryaml -e 'YAML.load_stream(File.read(ARGV[0]))' "${tmp_sanitized}" || rc=$?
        rm -f "${tmp_sanitized}"
        if [ $rc -eq 0 ]; then
            success "Syntaxe YAML validée via Ruby Psych"
        else
            error "Syntaxe YAML invalide détectée par Ruby dans '${target_file}'"
        fi
        return $rc
    fi

    rm -f "${tmp_sanitized}"

    # 3. Contrôle structurel minimal si aucun parseur YAML complet n'est installé
    warning "Aucun parseur YAML complet trouvé (python3-pyyaml, yq, yamllint ou ruby). Contrôle structurel de base uniquement."

    if awk '/\{\{/ && !/\}\}/ { print "Ligne " NR ": " $0; found=1 } END { exit (found ? 1 : 0) }' "${target_file}"; then
        :
    else
        error "Balise Helm '{{' non refermée détectée dans '${target_file}'."
        rc=1
    fi

    if [ "${expect_cr}" -eq 1 ]; then
        for field in "^apiVersion:" "^kind:[[:space:]]*SASDeployment" "^metadata:" "^spec:"; do
            if ! grep -Eq "${field}" "${target_file}"; then
                error "Champ obligatoire manquant dans '${target_file}' (attendu : ${field})"
                rc=1
            fi
        done
    fi

    if [ $rc -eq 0 ]; then
        success "Contrôles structurels de base réussis"
    fi
    return $rc
}

###############################################################################
# Exécution principale
###############################################################################

banner "Check & Diff SAS CR"

require_git_repo

BRANCH=$(get_current_branch)
echo -e "Branche courante : ${YELLOW}${BRANCH}${NC}"

if [ "${BRANCH}" = "master" ]; then
    echo -e "${RED}⚠ Vous êtes sur master${NC}"
fi

if [ ! -f "${FILE}" ]; then
    echo
    error "Fichier CR introuvable : ${FILE}"
    echo "Lancez ./sas_build_cr.sh pour générer le fichier."
    exit 1
fi

###############################################################################
# Informations sur le fichier CR actuel
###############################################################################

echo
echo -e "${CYAN}=========================================${NC}"
echo -e "${CYAN}Informations du fichier CR${NC}"
echo -e "${CYAN}=========================================${NC}"

ls -lh "${FILE}"

CADENCE_NAME_CR=$(awk '/cadenceName:/ { gsub(/"/, "", $2); print $2; exit }' "${FILE}")
CADENCE_VERSION_CR=$(awk '/cadenceVersion:/ { gsub(/"/, "", $2); print $2; exit }' "${FILE}")
CADENCE_RELEASE_CR=$(awk '/cadenceRelease:/ { gsub(/"/, "", $2); print $2; exit }' "${FILE}")

echo
echo -e "Chemin         : ${YELLOW}${FILE}${NC}"
echo -e "cadenceName    : ${YELLOW}${CADENCE_NAME_CR:-N/A}${NC}"
echo -e "cadenceVersion : ${YELLOW}${CADENCE_VERSION_CR:-N/A}${NC}"
echo -e "cadenceRelease : ${YELLOW}${CADENCE_RELEASE_CR:-AUCUNE}${NC}"

HAS_LOCAL_DIFF=0

if [ "${YAML_ONLY}" -eq 0 ]; then
    ###########################################################################
    # Statut Git du fichier
    ###########################################################################

    echo
    echo -e "${CYAN}=========================================${NC}"
    echo -e "${CYAN}Statut Git du fichier${NC}"
    echo -e "${CYAN}=========================================${NC}"

    STATUS_OUT=$(git status --short -- "${FILE}" || true)
    if [ -z "${STATUS_OUT}" ]; then
        echo -e "${GREEN}Aucune modification locale (fichier propre par rapport à HEAD).${NC}"
    else
        echo "${STATUS_OUT}"
    fi

    ###########################################################################
    # Différences non commitées (Working Tree / Index vs HEAD)
    ###########################################################################

    echo
    echo -e "${CYAN}=========================================${NC}"
    echo -e "${CYAN}Différences locales (vs HEAD)${NC}"
    echo -e "${CYAN}=========================================${NC}"

    if ! git ls-files --error-unmatch "${FILE}" >/dev/null 2>&1; then
        HAS_LOCAL_DIFF=1
        echo -e "${YELLOW}Le fichier n'est pas encore suivi par Git (nouveau fichier).${NC}"
    elif git diff --quiet HEAD -- "${FILE}"; then
        echo -e "${GREEN}Aucune différence entre le fichier local et le dernier commit (HEAD).${NC}"
    else
        HAS_LOCAL_DIFF=1
        echo -e "${YELLOW}Statistiques :${NC}"
        git diff --stat --color=always HEAD -- "${FILE}"
        echo
        echo -e "${YELLOW}Détail des modifications :${NC}"
        git --no-pager diff --color=always HEAD -- "${FILE}"
    fi

    ###########################################################################
    # Différences par rapport à origin/master (si sur une branche de travail)
    ###########################################################################

    if [ "${BRANCH}" != "master" ] && git rev-parse --verify "origin/master" >/dev/null 2>&1; then
        echo
        echo -e "${CYAN}=========================================${NC}"
        echo -e "${CYAN}Différences cumulées (vs origin/master)${NC}"
        echo -e "${CYAN}=========================================${NC}"

        if git diff --quiet "origin/master" -- "${FILE}"; then
            echo -e "${GREEN}Aucune différence par rapport à origin/master.${NC}"
        else
            git diff --stat --color=always "origin/master" -- "${FILE}"
            if [ "${HAS_LOCAL_DIFF}" -eq 0 ]; then
                echo
                git --no-pager diff --color=always "origin/master" -- "${FILE}"
            fi
        fi
    fi
else
    if ! git ls-files --error-unmatch "${FILE}" >/dev/null 2>&1 || ! git diff --quiet HEAD -- "${FILE}"; then
        HAS_LOCAL_DIFF=1
    fi
fi

###############################################################################
# Contrôle de syntaxe YAML (placé juste avant le résumé pour rester visible)
###############################################################################

echo
echo -e "${CYAN}=========================================${NC}"
echo -e "${CYAN}Contrôle de syntaxe YAML${NC}"
echo -e "${CYAN}=========================================${NC}"

YAML_VALID=1
if ! validate_yaml_syntax "${FILE}" "${EXPECT_SAS_CR}"; then
    YAML_VALID=0
fi

###############################################################################
# Résumé
###############################################################################

echo
if [ "${YAML_VALID}" -eq 1 ]; then
    echo -e "${GREEN}=========================================${NC}"
    echo -e "${GREEN}Résumé${NC}"
    echo -e "${GREEN}=========================================${NC}"
else
    echo -e "${RED}=========================================${NC}"
    echo -e "${RED}Résumé (ERREUR YAML DÉTECTÉE)${NC}"
    echo -e "${RED}=========================================${NC}"
fi

echo -e "Branche      : ${YELLOW}${BRANCH}${NC}"
echo -e "Fichier      : ${YELLOW}${FILE}${NC}"

if [ "${YAML_VALID}" -eq 1 ]; then
    echo -e "Syntaxe YAML : ${GREEN}✓ Valide${NC}"
else
    echo -e "Syntaxe YAML : ${RED}✗ INVALIDE (voir les erreurs ci-dessus)${NC}"
fi

if [ "${HAS_LOCAL_DIFF}" -eq 1 ]; then
    echo -e "État Git     : ${YELLOW}Modifié localement (non commité)${NC}"
    echo
    if [ "${YAML_VALID}" -eq 1 ]; then
        echo -e "Pour commiter et pousser cette CR, lancez : ${CYAN}./sas_add_cr.sh${NC}"
    else
        echo -e "${RED}Corrigez les erreurs de syntaxe YAML avant de commiter la CR !${NC}"
    fi
else
    echo -e "État Git     : ${GREEN}À jour avec HEAD${NC}"
fi
echo

if [ "${YAML_VALID}" -ne 1 ]; then
    exit 1
fi
