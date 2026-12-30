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
# The rendered file and the template both stay. The estate's cook
# leaves them, and the tree that goes onto the box is the tree — the
# template and what it rendered.
#
# Usage:
#   hydrabox_cook <tree>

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
#   hydrabox_cook_render <tree> <box_json>
hydrabox_cook_render ()
{
    local tree="$1"
    local box_json="$2"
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
            out="${src/${infix}/.}"
            err_file="$(mktemp)"
            # The render is checked, and a template that could not be
            # rendered is an error.
            #
            # A template reads the model with a command substitution,
            # and a command that fails inside one does not fail the
            # substitution — it yields an empty string, and the file
            # is written with an empty value where the model had a
            # real one. The render would report success and the box
            # would carry a blank where a fact belongs.
            #
            # The failing command says so on stderr, and the stderr is
            # where the source reads it: bash-tpl emits the template
            # text with the substitution still unevaluated, so it is
            # the sourcing shell that runs the command, and it is the
            # sourcing shell stderr that carries the complaint.
            #
            # And the rendered file is checked for being there and not
            # empty — a template that renders to nothing is a template
            # that did not render.
            #
            # The mode is set from the first line of the template, if it
            # declares one.
            #
            # A rendered file is created by a redirection, and a
            # redirection creates it 0644 — world readable. That is
            # right for a configuration file and wrong for a secret,
            # and the tree is copied to the box with its modes intact
            # (the conversion tars it with tar -p), so the mode here is
            # the mode on the box.
            #
            # So a secret template declares its mode, in a comment on
            # its first line:
            #
            #   #! mode: 0640
            #
            # and the cook applies it. Nothing else changes: the file
            # is the same file, with the mode it should have had.
            #
            # The mode is declared in the template with a bash-tpl
            # comment, so it never reaches the output:
            #
            #   %#! mode: 0640
            #
            # and the cook reads it from the template and applies it.
            #
            # The comment is a bash-tpl one, and not a plain one, for
            # the same reason the password template uses them: a plain
            # comment is part of the generated script and is printed.
            #
            # A template whose content is read as it stands — a
            # password, say — must not carry its documentation into the
            # output. The passwordeval of msmtp sets the password to
            # the output of the command it names, so every byte of that
            # output is the credential, and a comment above the
            # password would be sent as part of it.
            mode=""
            line="$(head -n 1 "$src")"
            case "$line" in
                "%#! mode: "*) mode="${line#\%#! mode: }" ;;
                "#! mode: "*) mode="${line#\#! mode: }" ;;
            esac
            source <(bash-tpl "$src") > "$out" 2>"$err_file"
            err="$(cat "$err_file")"
            rm -f "$err_file"
            if [[ -n "$mode" ]]; then
                chmod "$mode" "$out"
            fi
            if [[ -n "$err" ]]; then
                printf "%s\n" "$err" >&2
                printf "bash-tpl: error: %s did not render\n" "$src" >&2
                touch .cook-failed
                exit 1
            fi
            if [[ ! -s "$out" ]]; then
                printf "bash-tpl: error: %s rendered empty\n" "$src" >&2
                touch .cook-failed
                exit 1
            fi
        ' _ {} "$infix" \;
    ) || rc=$?

    # find -exec does not fail when the command fails, so a failed
    # render is marked in the tree and noticed here. The marker is
    # removed either way — it is the tree's, and the tree goes onto
    # the box.
    if [[ -f "${tree}/.cook-failed" ]]; then
        rm -f "${tree}/.cook-failed"
        rc=1
    fi

    rm -f "$tree/.box.json"

    if [[ $rc -ne 0 ]]; then
        echo "error: the tree did not cook" >&2
        return 1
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
