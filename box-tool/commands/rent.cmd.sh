#!/usr/bin/env bash
# `"$g_path" box rent` — create a build host.
#
# A build host is disposable: it exists to run one build, and it is
# destroyed afterwards. Renting it is the first step of a build, and
# it is the step that costs money, so it is the step that says what
# it will cost before it does it.
#
# "Afterwards" is `hb box release`, and it is not optional. A stopped
# server is still billed, so a box left running costs exactly what a
# box being used costs -- the price falls when the shape changes, not
# when the work is finished. The work is finished when the release is
# run, and not when the ssh answers.
#
# The cost of a box that was never released is the cost of a box
# rented for a test and left standing after the test: two minutes of
# work, a quarter of a day of billing.
#
# The host is a box — the same box.pkl model the estate uses — and
# the provider work is bashaform's: hb does not know how to launch a
# Hetzner server, it knows how to ask bashaform to.
#
# Usage:
#   "$g_path" box rent                    ; rent $HB_HOST, or the default
#   "$g_path" box rent <name>             ; rent this box
#   "$g_path" box rent --dry-run          ; print what would happen
#   "$g_path" box rent --confirm          ; rent it for real
#
# The project is $HB_PROJECT, or the current directory.

me "$BASH_SOURCE" #tradition

s_description="create a build host"
s_usage=\
"
$breadcrumbs              ; rent the default host
$breadcrumbs <name>       ; rent this box
$breadcrumbs --confirm     ; rent it for real
"

$METADATAONLY && return

if ! command -v jq &>/dev/null; then
    echo "error: jq not found on PATH" >&2
    exit 1
fi

# shellcheck source=../remote-tool/lib/host.sh
source "${HYDRABOX_LIB:-${g_dir}/remote-tool/lib}/host.sh"

boxes_dir="${HYDRABOX_BOXES:-${g_dir}/hydrabox-examples}"
boxes_dir="${boxes_dir/#\~/$HOME}"

# The default host: the cheapest large x86 box. A build host that is
# not asked for is not chosen for its speed, only for its price.
default_host="${HB_HOST:-hydra.hcloud}"

want=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --confirm|--dry-run|--help|-H) ;;   # the framework handles these
        -*) echo "error: unknown option: $1" >&2; exit 2 ;;
        *)  want="$1" ;;
    esac
    shift
done

host="${want:-$default_host}"
box_dir="${boxes_dir}/${host}"
# The box dir is absolute. A relative path that ends in a dotfile
# trips the mise shim for jq — "jq: open boxes/x/.box.json: no such
# file or directory", for a file that is there. The shim is not
# HydraBox's to fix, so the path is made absolute rather than worked
# around.
[[ "$box_dir" != /* ]] && box_dir="$PWD/$box_dir"

if [[ ! -f "${box_dir}/.box.json" ]]; then
    echo "error: no build host named '$host'" >&2
    echo "  looked in $boxes_dir" >&2
    echo "  available: $(cd "$boxes_dir" && ls -d */ 2>/dev/null | tr -d '/' | tr '\n' ' ')" >&2
    exit 1
fi

# The cost, before the cost. The box carries its own cost note, and
# the shape carries the price.
cost="$(jq -r '.meta.costNote // "?"' "${box_dir}/.box.json")"
shape="$(jq -r '.box.instance.shape // "?"' "${box_dir}/.box.json")"
region="$(jq -r '.box.location.location // "?"' "${box_dir}/.box.json")"

echo "host:    $host"
echo "shape:   $shape  ($region)"
echo "cost:    $cost"
echo

# The launch itself. It runs in the box's directory, because that is
# where the box model lives and that is where bashaform reads it from.
#
# The command is provider-neutral: bashaform's own launch command
# reads the provider out of the box and dispatches to that provider's
# launch. So hb never names a provider — the box does, and a new
# provider is a box change and not a code change.
#
# bashaform's launch command is not idempotent: running it twice
# leaves two servers, both billing. So the check comes first — a
# server that already exists with this name is used, not duplicated.
#
# The check asks about THIS box's provider, not every provider: the
# status command with no provider queries each cloud in turn, which
# takes seconds and asks about clouds this build has nothing to do
# with.
provider="$(jq -r '.box.provider // empty' "${box_dir}/.box.json")"
status_out="$(cd "$box_dir" && "$g_path" bashaform "$provider" status 2>&1 || true)"
if echo "$status_out" | grep -q "$host"; then
    echo "info: a server named '$host' already exists — using it" >&2
    echo "      (run '"$g_path" box release $host' to destroy it)" >&2
    exit 0
fi

cd "$box_dir" || exit 1

# The confirmation has to be passed on, not inherited.
#
# The framework consumes --confirm and turns it into $CONFIRM, and
# g_declare_options resets that variable to false in every process —
# so a nested hb does not see the confirmation, and the launch would
# be a dry run.
#
# So it is passed as an argument, which is what the nested command
# parses.
launch_args=()
$CONFIRM && launch_args+=(--confirm)
$DRYRUN && launch_args+=(--dry-run)

# The launch, with a retry.
#
# A provider that has no capacity for the shape right now says so
# with "resource_unavailable", and it is a transient condition: the
# same request a minute later succeeds. A build host is disposable
# and the shape is fixed, so there is nothing to change but the
# moment — so it is asked again.
#
# Only those failures are retried. A missing ssh key or a bad
# request will fail the same way every time, and repeating it just
# delays the error.
attempts="${HYDRABOX_LAUNCH_ATTEMPTS:-5}"
launch_rc=1
for attempt in $(seq 1 "$attempts"); do
    [[ $attempt -gt 1 ]] && echo "retrying the launch (attempt $attempt of $attempts)" >&2
    # The output is captured rather than streamed, so that the
    # failure can be read and judged before it is shown. A command
    # substitution in an assignment would trip set -e on failure,
    # so the status is taken with it.
    launch_rc=0
    launch_out="$("$g_path" bashaform launch "${launch_args[@]}" 2>&1)" || launch_rc=$?
    printf '%s\n' "$launch_out"
    [[ $launch_rc -eq 0 ]] && break
    # A capacity or transport failure is worth another try; anything
    # else is the answer.
    #
    # The ssh key is in the list of things worth another try, because
    # the list comes from the API and the API fails sometimes: a
    # failed call returns nothing, and nothing looks exactly like a
    # key that is not there. The key is not going to appear on its
    # own, but it will be found on the next attempt.
    if [[ "$launch_out" != *"resource_unavailable"* \
       && "$launch_out" != *"EOF"* \
       && "$launch_out" != *"not found in Hetzner"* ]]; then
        break
    fi
    sleep $(( attempt * 5 ))
done

# The address, once there is one.
#
# A build host is disposable and is not in the estate's ~/.ssh/config,
# so ssh has nothing to resolve its name against. The address is what
# it is reached by, and the provider is what knows it — the instance
# has just been created, and the address is asked of the provider
# rather than written into the box by hand.
#
# A fresh instance takes a moment to be given a public IP, so this is
# asked for a few times before giving up. It is not fatal: the build
# waits for the host to answer ssh anyway, and the address can be
# asked for again then.
if [[ $launch_rc -eq 0 ]] && ! $DRYRUN; then
    echo
    echo "address: waiting for the instance to get one"
    address=""
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
        # The action command reads the box, so it runs in the box's
        # directory — not the directory hb happens to be in.
        #
        # The answer is two lines — the instance id and the address —
        # and the address is not there yet on a fresh instance. The
        # provider says so with "NOTFOUND", which is not an address,
        # so it is not taken for one. A transient API error prints a
        # third line, and that is not an address either.
        # The provider's address, and the last word of it.
        #
        # The Hetzner provider prints the address on its own. The AWS
        # provider prints the box's name and the address — "hydra
        # 18.135.6.44" — because that is what it does elsewhere. So
        # the whole line is taken and the address is the last word of
        # it, which is the address in both cases.
        #
        # Taking the whole line would put "hydra 18.135.6.44" in the
        # ssh config's Hostname, and ssh would read that as a
        # hostname with a space in it.
        address="$(cd "$box_dir" && "$g_path" bashaform action --ip 2>/dev/null | tail -1 | awk '{print $NF}')"
        [[ "$address" == "NOTFOUND" || "$address" == "None" ]] && address=""
        [[ "$address" == hcloud:* || "$address" == Error:* ]] && address=""
        [[ -n "$address" ]] && break
        sleep 5
    done

    if [[ -n "$address" ]]; then
        echo "address: $address"
        # The box's ssh_config gets the address, so that ssh reaches
        # the host by its name and the address is where it belongs —
        # with the machine, not in the model.
        # The publish is a write, and so it needs the confirm that the
        # framework was given.
        publish_args=()
        $CONFIRM && publish_args+=(--confirm)

        hydrabox_host_write_ssh_config "${box_dir}/.box.json" "$address" >/dev/null
        # And the name is published, so that a client can find the
        # box the way the model says it is published.
        hydrabox_host_publish_ssh "${box_dir}/.box.json" "${publish_args[@]}" || true
        # The remote configuration is rewritten with the address in
        # it, so that the remote commands reach the host.
        hydrabox_host_write_config "${box_dir}/.box.json" "${HB_PROJECT:-$PWD}" "$address" >/dev/null
    else
        echo "address: not yet — the build will wait for the host to answer" >&2
    fi
fi

exit $launch_rc
