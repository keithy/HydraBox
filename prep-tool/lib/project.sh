#!/usr/bin/env bash
# prep-tool/lib/project.sh — what kind of project is this?
#
# HydraBox supplies the mise config for the project type, because a
# project may have no mise config of its own. So the type has to be
# worked out from the project's files — the marker that says what
# the project is.
#
# The marker is the project's own declaration:
#
#   go.mod          a Go project
#   Cargo.toml      a Rust project
#   package.json    a Node project
#   pyproject.toml  a Python project
#   nimble.toml     a Nim project
#   build.zig       a Zig project
#
# The project's own mise.toml, when it has one, is the better answer:
# it names the tools directly, and it overrides the type's config
# per tool. So it is asked first.
#
# What is left to decide is which of HydraBox's type configs to
# supply, and what to do when the project matches none of them.

# The markers, in the order they are checked.
#
# The order matters only where a directory has more than one: a Go
# service with a package.json in a frontend subdirectory is a Go
# project, and the earlier entry is the one that is read.
HYDRABOX_PROJECT_MARKERS=(
    "go:go.mod"
    "rust:Cargo.toml"
    "node:package.json"
    "python:pyproject.toml"
    "python:setup.py"
    "nim:nimble.toml"
    "zig:build.zig"
    "nix:flake.nix"
    "nix:flake.lock"
)

# The extensions that say a project is C or C++.
#
# C and C++ have no marker file of their own: a C project is a
# directory of .c files, and a C++ one a directory of .cpp files, and
# there is no manifest that says so. So the files themselves are the
# marker.
#
# The C++ extensions are checked first: a project with both .c and
# .cpp files is a C++ project, or at least one that wants the C++
# compiler. A .hpp header is a C++ header, but a .h is both, so it
# says nothing on its own.
HYDRABOX_PROJECT_EXTENSIONS=(
    "cpp:.cpp"
    "cpp:.cc"
    "cpp:.cxx"
    "cpp:.hpp"
    "c:.c"
    "nim:.nim"
)

# hydrabox_project_config() — the project's own mise config.
#
# Usage:
#   config="$(hydrabox_project_config "$project_dir")"
#
# Prints the path of the project's mise.toml, or nothing if there is
# none. The project directory only: a parent directory's mise.toml
# belongs to the parent project, and the host is being prepared for
# this one.
hydrabox_project_config ()
{
    local project_dir="$1"

    local candidate
    for candidate in mise.toml .mise.toml mise.local.toml; do
        if [[ -f "$project_dir/$candidate" ]]; then
            printf '%s' "$project_dir/$candidate"
            return 0
        fi
    done

    return 1
}

# hydrabox_project_has_justfile() — does this project use a justfile?
#
# Usage:
#   hydrabox_project_has_justfile "$project_dir" && ...
#
# The project may have a justfile but no mise config, and just is a
# tool like any other — so the prep installs it when the project
# needs it.
hydrabox_project_has_justfile ()
{
    local project_dir="$1"

    local candidate
    for candidate in justfile Justfile .justfile; do
        [[ -f "$project_dir/$candidate" ]] && return 0
    done

    return 1
}

# hydrabox_project_config_tool() — the tool the project's config names.#
# Usage:
#   tool="$(hydrabox_project_config_tool "$config")"
#
# Prints the first tool in the [tools] table of a mise config, or
# nothing if there is none. The first tool is the type: a project
# whose config names go and rust is a Go project for the purpose of
# choosing a base config, because Go is the one that needs a
# compiler and Rust does not.
hydrabox_project_config_tool ()
{
    local config="$1"
    [[ -f "$config" ]] || return 1

    local tool
    tool="$(awk '
        /^\[tools\]/ { in_tools = 1; next }
        /^\[/ { in_tools = 0 }
        in_tools && /^[[:space:]]*[A-Za-z0-9_.-]+[[:space:]]*=/ {
            line = $0
            sub(/^[[:space:]]*/, "", line)
            sub(/[[:space:]]*=.*$/, "", line)
            if (line != "") { print line; exit }
        }
    ' "$config")"

    [[ -n "$tool" ]] || return 1
    printf '%s' "$tool"
    return 0
}

# hydrabox_project_type() — what kind of project is this?
#
# Usage:
#   type="$(hydrabox_project_type "$project_dir")"
#
# Prints the type, or "base" if nothing matched. "base" is not an
# error: a Makefile-driven C project or a shell script has no
# marker, and it needs the base packages and nothing more.
#
# Two sources, in this order:
#
#   1. The project's own mise config. A project that declares
#      `go = "1.23"` in its mise.toml IS a Go project, and it says so
#      more directly than any marker file could. The tool named in
#      the config is the type.
#
#   2. The marker files. A project with no mise config still says
#      what it is with go.mod, Cargo.toml, package.json.
#
# The search starts at the project directory and walks up, because a
# monorepo has its marker at the root and its projects in
# subdirectories.
hydrabox_project_type ()
{
    local project_dir="$1"

    # The project's own declaration, when it has one.
    local config
    config="$(hydrabox_project_config "$project_dir")" || config=""
    if [[ -n "$config" ]]; then
        local tool
        tool="$(hydrabox_project_config_tool "$config")"
        if [[ -n "$tool" ]]; then
            printf '%s' "$tool"
            return 0
        fi
    fi

    local dir="$project_dir"

    while [[ -n "$dir" && "$dir" != "/" ]]; do
        local entry type marker
        for entry in "${HYDRABOX_PROJECT_MARKERS[@]}"; do
            type="${entry%%:*}"
            marker="${entry#*:}"
            if [[ -f "$dir/$marker" ]]; then
                printf '%s' "$type"
                return 0
            fi
        done

        # The source files, for the languages that have no manifest.
        #
        # The top of the project is looked at, and one directory down:
        # a C project's sources are usually in src/, and a project
        # that keeps them in the top is just as common. Further down
        # than that would find a test fixture or a vendored copy and
        # believe it.
        for entry in "${HYDRABOX_PROJECT_EXTENSIONS[@]}"; do
            type="${entry%%:*}"
            marker="${entry#*:}"
            if compgen -G "$dir/*$marker" >/dev/null 2>&1; then
                printf '%s' "$type"
                return 0
            fi
            if compgen -G "$dir/*/*$marker" >/dev/null 2>&1; then
                printf '%s' "$type"
                return 0
            fi
        done

        dir="$(dirname "$dir")"
    done

    printf '%s' "base"
    return 0
}

# Where this library is.
#
# The types live next to it, one directory up. It is worked out from
# the library's own path rather than from my_dir, because my_dir is
# the directory of whatever script sourced this — and this is sourced
# from more than one place.
project_lib_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

# hydrabox_project_type_ignore() — the type's ignore list.
#
# Usage:
#   ignore="$(hydrabox_project_type_ignore "$type")"
#
# What is not synced, for this type of project. A Rust project's
# build directory holds the artefact as well as the rubbish, so the
# list says which is which.
#
# A type with no list of its own has everything ignored that the
# general list covers.
hydrabox_project_type_ignore ()
{
    local type="$1"
    local types_dir="${PREP_TYPES_DIR:-${project_lib_dir}/../types}"

    local config="${types_dir}/${type}.toml"
    [[ -f "$config" ]] || config="${types_dir}/base.toml"
    [[ -f "$config" ]] || return 1

    local value
    value="$(sed -n "s/^ignore[[:space:]]*=[[:space:]]*['\"]\(.*\)['\"][[:space:]]*$/\1/p" "$config" | head -1)"

    [[ -z "$value" ]] && value=".git/*,node_modules/*,target/*,*.tmp"

    printf '%s' "$value"
    return 0
}

# hydrabox_project_type_config() — the type's mise config.
#
# Usage:
#   config="$(hydrabox_project_type_config "$type")"
#
# Prints the path of the type's config in prep-tool/types/. A type
# with no config of its own falls back to the base one.
#
# The config is written with the project directory substituted for
# {{project}}, so that the build task runs in the project. A task
# defined in the system config runs in the system config's directory
# — which is "/" on a build host — and "mise run -C" does not change
# that, because it only applies to tasks in project config. So the
# task says where it belongs.
hydrabox_project_type_config ()
{
    local type="$1"
    local types_dir="${PREP_TYPES_DIR:-${project_lib_dir}/../types}"

    [[ -f "$types_dir/$type.toml" ]] && {
        printf '%s' "$types_dir/$type.toml"
        return 0
    }

    printf '%s' "$types_dir/base.toml"
    return 0
}

# hydrabox_project_type_config_body() — the type's config, with the
# project directory in it.
#
# Usage:
#   body="$(hydrabox_project_type_config_body "$type" "$project_dir")"
#
# The project's path is substituted for {{project}} in the task's
# run line. It is substituted into the config as it is written, so
# that the task on the host is a plain command with no placeholders
# left in it.
hydrabox_project_type_config_body ()
{
    local type="$1" project_dir="$2"

    local config
    config="$(hydrabox_project_type_config "$type")"

    [[ -f "$config" ]] || return 1

    # The project's path has no spaces in it — it is a path made of a
    # directory name — so it is substituted literally.
    #
    # The ignore list is taken out: it is HydraBox's own note about
    # what is not synced, not something mise knows about, and a
    # config with a key mise does not know makes mise complain.
    sed -e "s|{{project}}|${project_dir}|g" \
        -e "/^ignore[[:space:]]*=/d" \
        "$config"
}

# hydrabox_project_tools() — the tools the project declares.
#
# Usage:
#   hydrabox_project_tools "$project_dir"
#
# Prints the tool names, one per line, from the [tools] table of the
# project's own mise config. This is what the report shows: the
# operator can see what the host is about to be given before it is
# given it.
hydrabox_project_tools ()
{
    local project_dir="$1"

    local config
    config="$(hydrabox_project_config "$project_dir")" || return 1
    [[ -f "$config" ]] || return 1

    # The [tools] table runs until the next table header.
    awk '
        /^\[tools\]/ { in_tools = 1; next }
        /^\[/ { in_tools = 0 }
        in_tools && /^[[:space:]]*[A-Za-z0-9_.-]+[[:space:]]*=/ {
            line = $0
            sub(/^[[:space:]]*/, "", line)
            sub(/[[:space:]]*=.*$/, "", line)
            if (line != "") print line
        }
    ' "$config"
}
