# hydrabox cook — render a box's templates.
#
# The cook step is the estate's own: it renders every "*-tmpl.*" file
# in place, with bash-tpl, from the environment. The renderer and the
# infix come from the box's cook orthogonal, so the box says how its
# tree is cooked rather than the caller saying it.
#
# The rendering runs with the tree as its working directory, so a
# template can reach the box's json by relative path.
#
# A template is a source, not an artefact. The rendered file is the
# one that goes on the box, and the template is taken away afterwards
# — unless the caller wants it left, which is the case when the tree
# is cooked in place and is going to be synced.
#
# Usage:
#   hydrabox_cook <tree> [--keep-templates] [--in-place]

# hydrabox_cook_tree() — the name of the tree that is cooked.
#
# The tree is the box's ROOT: everything in it is copied to the root
# of the installed system, so the paths in it are the paths on the
# box.
hydrabox_cook_tree ()
{
    local box_dir="$1"

    printf '%s' "${box_dir}/ROOT"
}

# hydrabox_cook_render() — render a tree's templates, in place.
#
# Usage:
#   hydrabox_cook_render <tree> <box_json> [--keep-templates]
hydrabox_cook_render ()
{
    local tree="$1"
    local box_json="$2"
    local keep_templates=false

    [[ "${3:-}" == "--keep-templates" ]] && keep_templates=true

    if [[ ! -d "$tree" ]]; then
        echo "error: no tree to cook: $tree" >&2
        return 1
    fi

    local renderer infix
    renderer="$(jq -r '.cook.templates // empty' "$box_json" 2>/dev/null)"
    infix="$(jq -r '.cook.infix // "-tmpl."' "$box_json" 2>/dev/null)"

    # A box without a cook orthogonal has nothing to cook. That is not
    # an error.
    if [[ -z "$renderer" ]]; then
        return 0
    fi

    if [[ "$renderer" != "inplace-bash-tpl" ]]; then
        echo "error: unknown renderer: $renderer" >&2
        echo "  known: inplace-bash-tpl" >&2
        return 1
    fi

    if ! command -v bash-tpl &>/dev/null; then
        echo "error: bash-tpl not found on PATH (required to cook templates)" >&2
        echo "  it is in mise: add 'github:TekWizely/bash-tpl' to the tool's mise config" >&2
        return 1
    fi

    # The box's own json is copied in, because a template reads the
    # box's facts from it by relative path — the estate's own
    # templates do the same. It is removed afterwards, because it is
    # not a file of the system's root.
    cp "$box_json" "$tree/.box.json"

    # The render runs with the tree as its working directory, so a
    # template reaches .box.json by relative path.
    #
    # The cooked name is the template's name with the infix replaced
    # by ".". Note that bash patterns treat "." as "any character", so
    # the infix's trailing "." can swallow the first letter of the
    # extension — replacing it with "." puts it back.
    local rc=0
    (
        cd "$tree" || exit 1
        find . -name "*${infix}*" -not -path "*/.git/*" -exec bash -c '
            src="$1"
            infix="$2"
            source <(bash-tpl "$src") > "${src/$infix/.}"
        ' _ {} "$infix" \;
    ) || rc=$?

    rm -f "$tree/.box.json"

    if [[ $rc -ne 0 ]]; then
        echo "error: the tree did not cook" >&2
        return 1
    fi

    # The templates are removed once they are rendered, unless the
    # caller wants them left — which is the case when the tree is
    # cooked in place and is going to be synced.
    if [[ "$keep_templates" == false ]]; then
        find "$tree" -name "*${infix}*" -delete
    fi

    return 0
}

# hydrabox_cook_refresh() — make the box's json match its model.
#
# The conversion and the cook command both read the box's json, and
# it has to be current: a stale one carries a stale path, a stale
# output name, and stale facts for the templates to read.
#
# There used to be an mtime gate here — skip if box.pkl is older than
# .box.json — but that does not track transitive imports, and a change
# in any of them produces a stale .box.json until something else
# bumps box.pkl's mtime. The gate saved a few hundred ms and produced
# silently-wrong output.
#
# Usage:
#   hydrabox_cook_refresh <box_dir>
hydrabox_cook_refresh ()
{
    local box_dir="$1"
    local model="${box_dir}/box.pkl"

    if [[ ! -f "$model" ]]; then
        echo "error: no model: $model" >&2
        return 1
    fi

    if ! command -v pkl &>/dev/null; then
        echo "error: pkl not found on PATH (required to resolve the box)" >&2
        echo "  it is in mise: add 'pkl = \"latest\"' to the tool's mise config" >&2
        return 1
    fi

    if ! pkl eval --format json "$model" > "${box_dir}/.box.json.tmp" 2>/dev/null; then
        rm -f "${box_dir}/.box.json.tmp"
        echo "error: the box's model did not resolve: $model" >&2
        return 1
    fi

    mv "${box_dir}/.box.json.tmp" "${box_dir}/.box.json"
}
