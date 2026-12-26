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

boxes_dir="${g_dir}/boxes"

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
box_dir="${boxes_dir}/${host}"

if [[ ! -d "$box_dir" ]]; then
    echo "error: no such box: $host" >&2
    echo "  the boxes are in $boxes_dir" >&2
    exit 1
fi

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
