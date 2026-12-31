#!/usr/bin/env bash
# remote-tool/lib/host.sh — resolve a build host from the box model.
#
# The remote sub-suite needs to know two things: where the host is,
# and what is synced to it. hydrabox's hosts are boxes — the same
# box.pkl model every box in the estate uses — and a box carries
# more than that: a provider, a shape, a key, an address that is
# only known once the instance is running.
#
# So this file is the adapter. It reads a box and writes the small
# configuration the remote sub-suite consumes:
#
#   REMOTE_TARGET      'root@<host>:<path>' — the ssh target and the
#                      remote directory, in one value
#   REMOTE_LOCAL_DIR   the project's directory — the local end of the
#                      mutagen session
#   REMOTE_SESSION     the session's name
#
# It is written into config/default.conf, which the framework sources
# into its own process. The conf file, not the environment, is the
# delivery mechanism: the sub-suite's commands run in a process of
# their own, and the framework sources conf files into the dispatcher
# that owns them.
#
# Two facts make the small form possible:
#
#   * The ssh target is the box's config_host (its name), not its IP.
#     The address lives in the box's ssh_config, which `bf update-ip`
#     rewrites when the instance gets one. ssh resolves the name
#     through ~/.ssh/config, so nothing here needs an IP.
#
#   * The remote path is derived, not configured: the project is
#     synced to /root/<project>/ on the host, so the remote follows
#     the project.

# The remote directory the project is synced to on the build host.
#
# The build host is disposable and root-owned, so the project goes
# under root's home rather than into a system path. The name is the
# project's directory name, which is what makes two projects sharing
# one host distinguishable — and why the sync session is named per
# project for the same reason.
HYDRABOX_REMOTE_BASE="${HYDRABOX_REMOTE_BASE:-/root}"

# The publication options — how a box is published, and how a client
# reaches it.
#
# They live beside this file rather than in it, because they are
# plugins: a box names one in its model, and each knows about its own
# service and nothing else.
#
# shellcheck source=../../publication/_functions.sh
source "${HYDRABOX_PUBLICATIONS:-${g_dir:-.}/publication}/_functions.sh"

# Where the generated host configuration is written.
#
# ${g_dir}/config is where the framework looks for a config file
# (g_config_file_locations), so a file written here is found and
# sourced by name.
HYDRABOX_CONFIG_DIR="${HYDRABOX_CONFIG_DIR:-${g_dir:-.}/config}"

# hydrabox_host_project_dir() — the remote path for a project.
#
# Usage:
#   remote_dir="$(hydrabox_host_project_dir "$project_dir")"
#
# The basename of the project directory, under HYDRABOX_REMOTE_BASE.
hydrabox_host_project_dir ()
{
    local project_dir="$1"
    local name="${project_dir##*/}"

    # A trailing slash would make the basename empty. The project
    # root is the directory, so strip it before taking the name.
    while [[ "$name" == */ ]]; do
        name="${name%/}"
    done
    [[ -z "$name" ]] && name="project"

    printf '%s/%s' "$HYDRABOX_REMOTE_BASE" "$name"
}

# hydrabox_host_ssh_target() — the ssh target for a box.
#
# Usage:
#   target="$(hydrabox_host_ssh_target "$box_json")"
#
# The config_host is the ssh_config Host pattern; the user comes off
# the Ssh orthogonal. Both are in the resolved model, so no pkl is
# needed to read them — the committed .box.json is enough.
#
# The target is the ADDRESS, not the box's name. A build host is
# disposable and is not in the estate's ~/.ssh/config, so ssh has
# nothing to resolve the name against — it is given the address, the
# user and the key directly.
hydrabox_host_ssh_target ()
{
    local box_json="$1"

    local host user address
    host="$(jq -r '.ssh.config_host // empty' "$box_json" 2>/dev/null)"
    [[ -z "$host" ]] && host="$(jq -r '.box.name // empty' "$box_json" 2>/dev/null)"
    user="$(jq -r '.ssh.user // empty' "$box_json" 2>/dev/null)"

    # The address, when the box has one. Before the instance is
    # running there is none, and the name is the best answer — it
    # resolves through ~/.ssh/config for the boxes that are in it.
    address="$(jq -r '.box.publicIp // empty' "$box_json" 2>/dev/null)"
    [[ -z "$address" ]] && address="$(jq -r '.ssh.hostname // empty' "$box_json" 2>/dev/null)"

    # The AWS box class carries a publicIp flag, and its default is
    # the string "true" — it says whether to have a public address,
    # not what it is. So it is only an address when it is not a
    # boolean.
    if [[ "$address" == "true" || "$address" == "false" ]]; then
        address=""
    fi

    [[ -z "$host" ]] && return 1
    [[ -n "$address" ]] && host="$address"

    # An empty user defers to ~/.ssh/config, which is the right
    # answer — so the target carries no user prefix at all.
    if [[ -z "$user" ]]; then
        printf '%s' "$host"
    else
        printf '%s@%s' "$user" "$host"
    fi
}

# hydrabox_host_address() — the address of a running box.
#
# Usage:
#   address="$(hydrabox_host_address "$box_json")"
#
# The address is the remote configuration's target, not the box's
# json: the json says what the box *is*, and the provider hands the
# address back when the instance is created. The remote configuration
# is where it is written down.
#
# The box's own ssh_config knows it too — the box's file gives the
# address, and the estate's preparation.ssh_config gives the options.
#
# This is for the commands that need the address *later* than the
# rent: the conversion of a box that was rented some time ago, and
# the resume of a parked one. The rent itself asks the provider for
# the address as it creates the instance, so it has it already.
hydrabox_host_address ()
{
    local box_json="$1"

    local address box_dir

    # The box's own ssh_config. It is per box, so it is the answer for
    # *this* box and not for whichever one was configured last.
    box_dir="$(dirname "$box_json")"
    address="$(grep -A 6 "^Host " "${box_dir}/box.ssh_config" 2>/dev/null \
        | grep -E "^[[:space:]]+Hostname " | head -1 | awk '{print $2}')"

    if [[ -n "$address" ]]; then
        printf '%s' "$address"
        return 0
    fi

    # The remote configuration's target: root@<address>:<path>. It is
    # the fallback, because it is written for whichever box the
    # project was last pointed at.
    address="$(grep -E "^REMOTE_TARGET=" "${g_dir:-$g_dir}/config/default.conf" 2>/dev/null \
        | head -1 | sed -E "s/^REMOTE_TARGET='?[^@]*@([^:]+).*/\\1/")"

    if [[ -n "$address" ]]; then
        printf '%s' "$address"
        return 0
    fi

    return 1
}

# hydrabox_host_ssh_key() — the private key for a box.
#
# Usage:
#   key="$(hydrabox_host_ssh_key "$box_json")"
#
# The key is the box's own, from the Ssh orthogonal. A build host has
# a key of its own, so that the key it is reached with can be thrown
# away with it.
hydrabox_host_ssh_key ()
{
    local box_json="$1"

    local key
    key="$(jq -r '.ssh.keyFile // empty' "$box_json" 2>/dev/null)"
    [[ -z "$key" ]] && return 1

    # "~" is not expanded by the shell in a path that comes from a
    # model, so it is expanded here.
    printf '%s' "${key/#\~/$HOME}"
}

# hydrabox_host_resolve() — find the box a command is about.
#
# Usage:
#   box_dir="$(hydrabox_host_resolve "hydra.hcloud")"
#
# An explicit name, then the environment's HB_HOST, then the box you
# are standing in. A box's directory holds its model — box.pkl — so
# that is what the working directory is checked for.
#
# There is no default. A command that guesses a box is a command that
# acts on the wrong machine, and the boxes directory is full of them.
hydrabox_host_resolve ()
{
    local want="${1:-}"
    local boxes_dir="${HYDRABOX_BOXES:-${g_dir:-.}/hydrabox-examples}"

    [[ -z "$want" ]] && want="${HB_HOST:-}"

    if [[ -n "$want" ]]; then
        printf '%s' "${boxes_dir}/${want}"
        return 0
    fi

    if [[ -f "${PWD}/box.pkl" ]]; then
        printf '%s' "${PWD}"
        return 0
    fi

    return 1
}

# hydrabox_host_publication_proxy_command() — how this box's ssh is
# reached.
#
# Usage:
#   line="$(hydrabox_host_publication_proxy_command "$box_json")"
#
# The publication option is the box's fact, and the option knows what
# its own way in is. A box published plainly has none, and the line is
# empty.
hydrabox_host_publication_proxy_command ()
{
    local box_json="$1"

    local publication hostname
    publication="$(jq -r '.meta.publication // "direct"' "$box_json" 2>/dev/null)"
    hostname="$(jq -r '.meta.hydraSshHost // empty' "$box_json" 2>/dev/null)"

    # A box with no published name has nothing to reach it by.
    [[ -z "$hostname" ]] && return 0

    publication_source "$publication" || return 1
    publication_proxy_command "$hostname"
}

# hydrabox_host_publish_ssh() — make the box's published name resolve.
#
# Usage:
#   hydrabox_host_publish_ssh "$box_json"
#
# The name is on the account the option lives on, so the option does
# the publishing. A box published plainly has no name to publish, and
# this does nothing.
hydrabox_host_publish_ssh ()
{
    local box_json="$1"

    local publication hostname
    publication="$(jq -r '.meta.publication // "direct"' "$box_json" 2>/dev/null)"
    hostname="$(jq -r '.meta.hydraSshHost // empty' "$box_json" 2>/dev/null)"

    [[ -z "$hostname" ]] && return 0

    publication_source "$publication" || return 1
    publication_publish "$hostname" "$@"
}

# hydrabox_host_write_ssh_config() — write the box's ssh_config.
#
# Usage:
#   hydrabox_host_write_ssh_config "$box_json" "$address"
#
# Writes <box dir>/box.ssh_config, which is what ssh reads to reach
# the host: the name, the user, the port, the key, and the address.
#
# The address lives here rather than in the box model, for the same
# reason it does in the estate: the model describes the machine, and
# the address is a fact about this particular instance of it. It is
# also what `bf update-ip` rewrites.
#
# The name is a pattern with wildcards around it, so that it matches
# the "prep^" prefixed form the estate reaches a disposable host by.
#
# And it is the FULL name — the box's name and its family — because
# the family is what makes it unique. Two boxes on different clouds
# are both named "hydra", and a pattern of "*hydra*" matches both, so
# ssh reads one box's config for the other: it resolved hydra.hcloud
# to hydra.aws's address, and the conversion sat retrying a
# terminated instance for seventy-six minutes.
#
# The estate's own configs name their boxes the same way — the name
# and the family, "*field.demo*", "*luke.lab*" — and that is what
# keeps them apart.
hydrabox_host_write_ssh_config ()
{
    local box_json="$1" address="$2"

    local host user port key box_dir tunnel_host
    host="$(jq -r '.ssh.config_host // empty' "$box_json" 2>/dev/null)"
    [[ -z "$host" ]] || host="$(jq -r '.box.fullName // .box.name // empty' "$box_json" 2>/dev/null)"
    [[ -z "$host" ]] && return 1

    box_dir="$(dirname "$box_json")"
    user="$(jq -r '.ssh.user // "root"' "$box_json" 2>/dev/null)"
    port="$(jq -r '.ssh.port // 22' "$box_json" 2>/dev/null)"
    key="$(hydrabox_host_ssh_key "$box_json" 2>/dev/null || true)"

    # How this box is published, when it is not just its address.
    #
    # The option is the box's fact — it is in the model — and the
    # option knows what its own way in is. The ProxyCommand sends the
    # ssh to the edge rather than to the box, and the tunnel carries
    # it from there, so the box needs no port open to the world.
    #
    # The Hostname stays the box's own address, and that is what makes
    # this work. The Host pattern is the box's NAME, so an ssh that
    # names the box matches and goes through the tunnel, and an ssh
    # that gives the address does not match and goes straight there.
    #
    # That is what the tool itself uses: it addresses the box by its
    # address, and a conversion needs that — a box that has just been
    # rented has no tunnel yet.
    local proxy_command=""
    proxy_command="$(hydrabox_host_publication_proxy_command "$box_json")"

    {
        printf 'Host *%s*\n' "$host"
        printf '    User %s\n' "$user"
        printf '    Port %s\n' "$port"
        [[ -n "$key" ]] && printf '    IdentityFile %s\n' "$key"
        [[ -n "$address" ]] && printf '    Hostname %s\n' "$address"
        # The newline is added here: the command substitution that
        # fetched it stripped the one it ended with.
        [[ -n "$proxy_command" ]] && printf '    %s\n' "$proxy_command"

        # The host key is not checked, for the estate's own reasons.
        #
        # A build host is disposable: it is deleted and recreated, and
        # the provider reuses the address. The address comes back with
        # a different host key, and ssh refuses a changed key — under
        # every checking mode, because it compares before it asks.
        # So the box cannot be reached by a person at all, after the
        # first recreation, unless the key is not checked.
        #
        # The estate's own preparation.ssh_config answers with the
        # same pair, and the tool's own ssh carries it too. This is
        # the third place it belongs, and it is the place a person
        # reads.
        printf '    StrictHostKeyChecking no\n'
        printf '    UserKnownHostsFile /dev/null\n'
    } > "${box_dir}/box.ssh_config"

    printf '%s' "${box_dir}/box.ssh_config"
    return 0
}

# hydrabox_host_write_config() — write the remote configuration for a
# box and a project.
#
# Usage:
#   hydrabox_host_write_config "$box_json" "$project_dir" [address]
#
# The address is the instance's, when it is known. A build host that
# has not been rented yet has none, and the box's name is used — which
# resolves through ~/.ssh/config for the boxes that are in it.
#
# Writes ${HYDRABOX_CONFIG_DIR}/default.conf.
#
# The name matters. The framework reads configuration in layers, and
# the layer that fits a generated file is the Config layer: it looks
# for "${CONFIG:-default}.conf" in ${g_dir}/config and sources it
# after the hand-written conf, so a generated file overrides the
# hand-written defaults rather than competing with them.
#
# A build host is disposable and there is only ever one, so the
# configuration is three values rather than a list of hosts: where
# the host is, what is synced to it, and what the session is called.
hydrabox_host_write_config ()
{
    local box_json="$1" project_dir="$2" address="${3:-}"

    local host ssh_target remote project_name ssh_key
    host="$(jq -r '.box.name // empty' "$box_json" 2>/dev/null)"
    [[ -z "$host" ]] && return 1

    ssh_target="$(hydrabox_host_ssh_target "$box_json")" || return 1
    ssh_key="$(hydrabox_host_ssh_key "$box_json" 2>/dev/null || true)"
    remote="$(hydrabox_host_project_dir "$project_dir")"

    # The address, when it is known, replaces the name in the target.
    if [[ -n "$address" ]]; then
        local user
        user="$(jq -r '.ssh.user // empty' "$box_json" 2>/dev/null)"
        if [[ -z "$user" ]]; then
            ssh_target="$address"
        else
            ssh_target="${user}@${address}"
        fi
    fi
    project_name="${project_dir##*/}"
    while [[ "$project_name" == */ ]]; do
        project_name="${project_name%/}"
    done
    [[ -z "$project_name" ]] && project_name="project"

    mkdir -p "$HYDRABOX_CONFIG_DIR" || return 1

    local conf="${HYDRABOX_CONFIG_DIR}/default.conf"
    cat > "$conf" <<EOF
# default.conf — generated by hydrabox from the box model.
#
# The remote configuration, translated from the box model. It is
# regenerated by 'bb host-select', not edited.
#
# The host:      ${host}
# The project:   ${project_dir}
# The ssh:       ${ssh_target}
# The remote:    ${remote}

# Where the host is and what is synced to it, as one value.
REMOTE_TARGET='${ssh_target}:${remote}'

# The private key the host is reached with. A build host has a key of
# its own, and ssh is given it directly: the host is disposable and
# is not in the estate's ~/.ssh/config, so there is nothing to
# resolve its name against.
REMOTE_KEY='${ssh_key}'

# The local end of the session: the project's directory. This is the
# payload — it is not the tool's own directory.
REMOTE_LOCAL_DIR='${project_dir}'

# The session's name. It carries the project and the host, so two
# projects sharing a host do not collide.
#
# The dots become dashes: mutagen rejects a session name with a dot
# in it, and a build host's name is "amd64.large.hetzner".
REMOTE_SESSION='hydrabox-${project_name}-${host//./-}'
EOF

    printf '%s' "$conf"
    return 0
}
