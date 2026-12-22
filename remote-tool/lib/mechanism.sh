#!/usr/bin/env bash
# remote-tool/lib/mechanism.sh — how does this project build itself?
#
# A project that has a justfile or a Makefile knows how to build
# itself. hydrabox's type configs declare a build task too — "go
# build ./..." for a Go project — but that is a guess about the
# project's shape, and the project's own mechanism is not a guess.
#
# So the project's mechanism wins:
#
#   1. a justfile        -> just <recipe>
#   2. a Makefile        -> make <target>
#   3. otherwise         -> mise run build, from the type's config
#
# The third is the fallback for a project with neither — a shell
# script, or a project whose build is declared in its own mise.toml.
#
# The detection is local: the project is on this machine, and its
# files say what it is. The command that comes out of it runs on the
# build host.

# The recipes and targets to try, per mechanism.
#
# The list is what the project's mechanism *offers*, asked of the
# project rather than guessed at. A justfile with no "build" recipe
# falls through to the next candidate, so a project that names its
# recipes differently still works.
HYDRABOX_MECHANISM_RECIPES=(
    "just:build"
    "just:default"
    "make:build"
    "make:all"
    "make:default"
)

# hydrabox_project_mechanism() — what does this project build with?
#
# Usage:
#   mechanism="$(hydrabox_project_mechanism "$project_dir")"
#
# Prints "<mechanism>:<recipe>" — "just:build", "make:pkg-bin" — or
# nothing if the project has neither a justfile nor a Makefile.
#
# The recipe is chosen from what the project actually declares. For a
# justfile, the recipes are asked of the justfile itself: a recipe
# that is not there is not a candidate. For a Makefile, the targets
# are asked of make.
hydrabox_project_mechanism ()
{
    local project_dir="$1"

    # A justfile: ask it what recipes it has.
    local justfile=""
    local candidate
    for candidate in justfile Justfile .justfile; do
        [[ -f "$project_dir/$candidate" ]] && { justfile="$project_dir/$candidate"; break; }
    done

    if [[ -n "$justfile" ]]; then
        local recipes
        recipes="$(just --justfile "$justfile" --list 2>/dev/null || true)"
        local entry mech recipe
        for entry in "${HYDRABOX_MECHANISM_RECIPES[@]}"; do
            mech="${entry%%:*}"
            [[ "$mech" != "just" ]] && continue
            recipe="${entry#*:}"
            # The listing is indented; a recipe name at the start of
            # a line is the one, and the recipes are listed before
            # the "Available recipes:" header.
            if echo "$recipes" | grep -qE "^[[:space:]]*${recipe}[[:space:]]*$"; then
                printf 'just:%s' "$recipe"
                return 0
            fi
        done
    fi

    # A Makefile: ask make what targets it has.
    if [[ -f "$project_dir/Makefile" ]]; then
        local targets
        targets="$(make -C "$project_dir" -qp 2>/dev/null | grep -E '^[a-zA-Z0-9_.-]+:' | sed 's/:.*//' | sort -u)"
        for entry in "${HYDRABOX_MECHANISM_RECIPES[@]}"; do
            mech="${entry%%:*}"
            [[ "$mech" != "make" ]] && continue
            recipe="${entry#*:}"
            if echo "$targets" | grep -qx "$recipe"; then
                printf 'make:%s' "$recipe"
                return 0
            fi
        done
    fi

    return 1
}

# hydrabox_build_command() — the command that builds the project.
#
# Usage:
#   cmd="$(hydrabox_build_command "$project_dir")"
#
# Prints the command line to run on the host. It is the project's own
# mechanism when it has one, and the type's mise task when it does
# not.
hydrabox_build_command ()
{
    local project_dir="$1"

    local mechanism
    if mechanism="$(hydrabox_project_mechanism "$project_dir")"; then
        local mech recipe
        mech="${mechanism%%:*}"
        recipe="${mechanism#*:}"
        printf '%s %s' "$mech" "$recipe"
        return 0
    fi

    # No mechanism of its own: the type's mise task. The project's
    # own mise.toml may replace it — mise's task precedence says the
    # nearer file wins.
    printf '%s' "mise run build"
    return 0
}
