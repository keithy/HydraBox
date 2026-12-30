#!/usr/bin/env bash
# cook — render a box's templates.
#
# The tree is the box's ROOT: everything in it is copied to the root
# of the installed system, so the paths in it are the paths on the
# box. The templates in it are rendered from the environment — the
# tunnel's credentials, from the estate's secrets file.
#
# A secret in a flake is a secret in the nix store, and the store is
# what the snapshot keeps. So the secret is not in the flake: it is a
# template, and this renders it.
#
# The rendering is the estate's own — bash-tpl, in place — and the
# renderer and the infix come from the box's cook orthogonal, so the
# box says how its tree is cooked.
#
# The templates stay in the tree: the template is the source and the
# rendered file is the artefact. What leaves them behind is the
# transport — the conversion excludes them from what crosses, the way
# the estate's mutagen excludes them.
#
# The conversion cooks the tree too, as it copies it, so this command
# is for looking at what will be cooked rather than for cooking it
# twice.
#
# Usage:
#   hb cook                 ; cook the default box
#   hb cook <name>          ; cook this box
#   hb cook --show          ; show what would be cooked
#   hb cook --confirm       ; do it for real

me "$BASH_SOURCE" #tradition

s_description="cook a box's tree — render its templates"
s_usage=\
"
$breadcrumbs              ; cook the default box
$breadcrumbs <name>       ; cook this box
$breadcrumbs --show       ; show what would be cooked
$breadcrumbs --confirm    ; do it for real
"

$METADATAONLY && return

# shellcheck source=../remote-tool/lib/cook.sh
source "${HYDRABOX_LIB:-${g_dir}/remote-tool/lib}/cook.sh"

# The box-model library — find_box_json and refresh_box_json.
#
# The box is found by walking up from the current directory, so a box
# is worked on from its own directory and from anywhere beneath it.
if [[ -r "${PICKLELIB:-}" ]]; then
    # shellcheck source=/dev/null
    source "${PICKLELIB}"
fi

boxes_dir="${HYDRABOX_BOXES:-${g_dir}/hydrabox-examples}"
boxes_dir="${boxes_dir/#\~/$HOME}"

want=""
show=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --show) show=true ;;
        --confirm|-Y) ;;
        --dry-run|-N) ;;
        --help|-H|-?) ;;
        -*) ;;
        *) want="$1" ;;
    esac
    shift
done

host="${want:-${HB_HOST:-hydra.hcloud}}"

# The box is found by walking up from the current directory — the
# estate's own find_box_json — so a box is worked on from its own
# directory, and from anywhere beneath it.
#
# A box named on the command line wins over that, because naming one
# is asking for it. The default name is only a fallback: it is what
# the catalogue is asked for when the current directory is not a box.
if [[ -n "$want" ]]; then
    box_dir="${boxes_dir}/${host}"
    if [[ ! -f "${box_dir}/box.pkl" ]]; then
        echo "error: no such box: $host" >&2
        echo "  the boxes are in $boxes_dir" >&2
        echo "  available: $(cd "$boxes_dir" && ls -d */ 2>/dev/null | tr -d '/' | tr '\n' ' ')" >&2
        exit 1
    fi
elif box_json="$(QUIET=true find_box_json)" 2>/dev/null; then
    box_dir="$(dirname "$box_json")"
else
    box_dir="${boxes_dir}/${host}"
    if [[ ! -f "${box_dir}/box.pkl" ]]; then
        echo "error: no box here, and no such box: $host" >&2
        echo "  looked in the current directory, and in $boxes_dir" >&2
        echo "  available: $(cd "$boxes_dir" && ls -d */ 2>/dev/null | tr -d '/' | tr '\n' ' ')" >&2
        exit 1
    fi
fi

# The box's directory is absolute.
#
# The paths built from it are read by the tools, and mise resolves a
# relative path against MISE_CD — not against the working directory the
# tool was given. So a relative path here is a path that is looked for
# in the wrong place, and the command it fails in says nothing,
# because the failure is swallowed.
#
# The estate's own host-select makes the path absolute for the same
# reason: "A relative path that ends in a dotfile trips the mise shim
# for jq". Here it is not only dotfiles — it is every relative path.
[[ "$box_dir" != /* ]] && box_dir="$PWD/$box_dir"

tree="$(hydrabox_cook_tree "$box_dir")"

if [[ ! -d "$tree" ]]; then
    echo "error: the box has no tree: $tree" >&2
    exit 1
fi

# The box's json is refreshed first, so the orthogonal that says how
# the tree is cooked is the current one.
hydrabox_cook_refresh "$box_dir" || exit 1

renderer="$(jq -r '.cook.templates // empty' "${box_dir}/.box.json" 2>/dev/null)"

if [[ -z "$renderer" ]]; then
    echo "  the box declares no cook orthogonal, so there is nothing to cook"
    exit 0
fi

infix="$(jq -r '.cook.infix // "-tmpl."' "${box_dir}/.box.json" 2>/dev/null)"

templates="$(find "$tree" -name "*${infix}*" -not -path "*/.git/*" 2>/dev/null)"

if [[ -z "$templates" ]]; then
    echo "  the tree has no templates, so there is nothing to cook"
    exit 0
fi

echo "box:     $host"
echo "tree:    $tree"
echo "renders: $renderer, infix $infix"
echo
echo "the templates:"
printf '%s\n' "$templates" | sed "s|^$tree/|  |"

if [[ "$show" == true ]]; then
    echo
    echo "would cook them, and take them away."
    exit 0
fi

if ! $CONFIRM; then
    echo
    echo "would cook them, and take them away."
    echo "  the conversion cooks the tree as it copies it, so this is"
    echo "  for looking at what will be cooked."
    exit 0
fi

echo
# The templates are kept. They are the source, and they are tracked:
# a template that is cooked in place and then taken away cannot be
# cooked again.
#
# The conversion's copy has them removed, because the copy is what
# goes on the box and a template has no business being on a system.
hydrabox_cook_render "$tree" "${box_dir}/.box.json" || exit 1

echo "  cooked"
echo "  the rendered files are not tracked — .gitignore covers them"
