#!/usr/bin/env bash
# remote-tool/lib/hydra.sh — driving Hydra on the build host.
#
# Hydra is not a build command. It is a queue: a project has jobsets,
# a jobset has builds, and the evaluator builds them. So putting a
# project's derivations through Hydra is three steps, not one:
#
#   1. the account that owns the project exists
#   2. the project and its .jobsets jobset exist
#   3. the jobset is triggered, and the build is watched
#
# The account is made with hydra-create-user, the project with the
# evaluator's own machinery, and the trigger is an HTTP POST to
# /api/push. All of it happens on the host, because that is where
# Hydra is.
#
# The project's own flake is what Hydra builds. This says nothing about
# what the project is — the jobset says that, and the jobset is the
# project's own.

# The name of the Hydra account that owns the projects.
HYDRABOX_HYDRA_USER="${HYDRABOX_HYDRA_USER:-hydra}"

# The name of the project. A Hydra project is named, and the jobset
# within it is what is evaluated — ".jobsets" is the one that holds
# the project's own jobsets.
HYDRABOX_HYDRA_PROJECT="${HYDRABOX_HYDRA_PROJECT:-hydrabox}"

# hydrabox_hydra_ensure_user() — make sure the account exists.
#
# Usage:
#   hb remote exec -- hydrabox_hydra_ensure_user "hydra"
#
# The account is made if it is not there, and its roles are set if
# they are not right. Creating an account that already exists is not
# an error: the tool updates it, and says so.
#
# The roles are Hydra's own names, bare. "hydra_admin" is what the
# LDAP mapping calls the admin role, and it is not what the database
# holds: Hydra checks
#
#   $c->user_exists && $c->check_user_roles('admin')
#
# so a role of "hydra_admin" matches nothing, and the account has no
# privileges at all.
hydrabox_hydra_ensure_user ()
{
    local user="$1"

    # The password is not asked for. Hydra needs one to log in, and a
    # build host has no one to type it: the account is only ever used
    # by the evaluator, over the local socket.
    #
    # This is the build account, not the administrator. The
    # administrator is a person, and 'hb user' makes that one — with
    # a password, and from the secrets file. The build account only
    # needs to evaluate jobsets.
    hb remote exec -- "
        if [ -e /run/hydra ]; then
            hydra-create-user '${user}' --role eval-jobset 2>&1 | tail -3
        else
            echo 'hydra is not on this host yet' >&2
            exit 1
        fi
    "
}

# hydrabox_hydra_trigger() — evaluate a jobset.
#
# Usage:
#   hb remote exec -- hydrabox_hydra_trigger "<project>" "<jobset>"
#
# The trigger is an HTTP POST to the API, which returns the builds
# it started.
hydrabox_hydra_trigger ()
{
    local project="$1" jobset="$2"

    hb remote exec -- "
        curl -sS -X POST \
            'http://127.0.0.1:3000/api/push?jobsets=${project}:${jobset}&force=1' \
            -o /tmp/hydra-push.json -w '%{http_code}' 2>/dev/null
        echo
        cat /tmp/hydra-push.json 2>/dev/null
    "
}

# hydrabox_hydra_status() — how is the build doing?
#
# Usage:
#   hb remote exec -- hydrabox_hydra_status "<project>" "<jobset>"
#
# The jobset's overview: how many builds there are, and how many have
# failed. It is what the build waits on.
hydrabox_hydra_status ()
{
    local project="$1" jobset="$2"

    hb remote exec -- "
        curl -sS \
            'http://127.0.0.1:3000/api/jobsets?project=${project}' \
            2>/dev/null
    "
}
