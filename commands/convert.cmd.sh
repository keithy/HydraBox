#!/usr/bin/env bash
# `hb convert` — turn the build host into a Hydra host.
#
# The conversion is the estate's own: **nixos ramboot-installer**, then
# **nixos-anywhere** from inside the installer.
#
#   1. **ramboot-installer** streams a prebuilt NixOS installer image
#      to the box and kexecs into it. The image runs entirely in RAM,
#      so every disk can be reformatted. It reuses the box's ssh host
#      keys and imports its authorised keys, so the box stays
#      reachable.
#
#   2. **nixos-anywhere** runs *inside* the installer — which is where
#      nix is, because a plain Ubuntu box has none. It partitions the
#      disk with **disko**, installs the configuration, and reboots.
#
# The disk is *declared*, not inherited: disko writes a GPT with an
# ESP and a root filesystem, from the layout in the box's own disko.nix. The
# configuration is the *host's*, not the project's — it says what the
# host is, a Hydra CI server, and not what it builds.
#
# The whole host is a flake: etc/nixos/flake.nix in the box's tree,
# with the disk in disko.nix and the system in its two layers:
# configuration.box.nix and configuration.hydra.nix.
#
# Usage:
#   hb convert                 ; convert the host
#   hb convert --confirm       ; do it for real
#
# This is destructive: it replaces the host's operating system, and
# everything on its disk.

me "$BASH_SOURCE" #tradition

s_description="convert the build host into a Hydra host — NixOS, with Hydra on it"
s_usage=\
"
$breadcrumbs              ; convert the host
$breadcrumbs --confirm    ; do it for real
"

$METADATAONLY && return

if ! command -v jq &>/dev/null; then
    echo "error: jq not found on PATH" >&2
    exit 1
fi

# shellcheck source=../remote-tool/lib/host.sh
source "${HYDRABOX_LIB:-${g_dir}/remote-tool/lib}/host.sh"
# shellcheck source=../remote-tool/lib/cook.sh
source "${HYDRABOX_LIB:-${g_dir}/remote-tool/lib}/cook.sh"

boxes_dir="${HYDRABOX_BOXES:-${g_dir}/boxes}"
boxes_dir="${boxes_dir/#\~/$HOME}"

default_host="${HB_HOST:-hydra.hcloud}"

want=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --confirm|-Y) ;;
        --dry-run|-N) ;;
        --help|-H|-?) ;;
        -*) ;;
        *) want="$1" ;;
    esac
    shift
done

host="${want:-$default_host}"
box_dir="${boxes_dir}/${host}"

if [[ ! -d "$box_dir" ]]; then
    echo "error: no such box: $host" >&2
    echo "  the boxes are in $boxes_dir" >&2
    exit 1
fi

cd "$box_dir" || exit 1

# The box's json is refreshed before it is read, so the path, the
# output name and the facts the templates read are the current ones.
# A stale json would carry a stale path, and the conversion would
# look for the flake in the wrong place.
hydrabox_cook_refresh "$box_dir" || exit 1

target="$(hydrabox_host_ssh_target "${box_dir}/.box.json")"
address="$(hydrabox_host_address "${box_dir}/.box.json")"

if [[ -z "$address" ]]; then
    echo "error: the box has no address yet — rent it first" >&2
    exit 1
fi

key="$(jq -r '.ssh.keyFile // empty' "${box_dir}/.box.json" 2>/dev/null)"
ssh_user="$(jq -r '.ssh.user // "root"' "${box_dir}/.box.json" 2>/dev/null)"

# Where the box's user keeps its home.
#
# The conversion works in the user's home: the installer is unpacked
# there, the tree is copied there, and the install log is written
# there. So the path is the user's own rather than /root, which only
# root can write to.
if [[ "$ssh_user" == "root" ]]; then
    remote_home="/root"
    remote_sudo=""
else
    remote_home="/home/${ssh_user}"
    # The user is not root, so the work that needs root is done with
    # sudo.
    #
    # The conversion needs root for the kexec, for the disk, and for
    # the install. Where the user is root, this is empty.
    remote_sudo="sudo -n"
fi
key="${key/#\~/$HOME}"

if [[ ! -f "$key" ]]; then
    echo "error: no such key: $key" >&2
    exit 1
fi

# The flake: the whole host, disk and system.
#
# The box says where its own configuration is, in its meta, and the
# path is relative to the box directory. So a second box brings its
# own configuration with it, and the conversion does not assume where
# any of them keep it.
config_path="$(jq -r '.meta.nixosConfig // empty' "${box_dir}/.box.json" 2>/dev/null)"
[[ -z "$config_path" ]] && config_path="nixos"

flake_dir="${box_dir}/${config_path}"

if [[ ! -f "${flake_dir}/flake.nix" ]]; then
    echo "error: no host flake: ${flake_dir}/flake.nix" >&2
    exit 1
fi

# The path of the flake within the tree, so the box's tree can be
# unpacked and the flake found in it.
flake_path="${config_path#ROOT/}"

# Which host in the flake this box is. The flake may declare more
# than one, and the box says which one it is.
output="$(jq -r '.meta.nixosOutput // empty' "${box_dir}/.box.json" 2>/dev/null)"
[[ -z "$output" ]] && output="hydra"

echo "host:    $host"
echo "address: $address"
echo "flake:   ${flake_dir}#${output}"

if ! $CONFIRM; then
    echo
    echo "would convert $host into a Hydra host:"
    echo "  1. stream the NixOS installer image, and kexec into it"
    echo "  2. nixos-anywhere, from inside the installer:"
    echo "       disko writes the disk from ${flake_dir}/disko.nix"
    echo "       nixos-install installs ${flake_dir}/configuration.box.nix"
    echo "                          and ${flake_dir}/configuration.hydra.nix"
    echo "       the box's tree is installed at /, so the configuration"
    echo "       lands at /etc/nixos"
    echo "  3. the box reboots into it, and Hydra is running"
    exit 0
fi

# --- 1. the installer image ---------------------------------------------

# The box has to be up before anything can be done to it. The rent
# returns the address as soon as the provider has one, and the
# operating system is still booting: ssh refuses the connection.
echo
echo "── 0. the box ─────────────────────────────────────────────"
echo "  waiting for the box to answer ssh"

waited=0
answering=false
while [[ $waited -lt 180 ]]; do
    if "$g_path" remote exec -- "true" 2>/dev/null; then
        answering=true
        break
    fi
    sleep 5
    waited=$(( waited + 5 ))
done

if [[ $answering != true ]]; then
    echo "error: the box is not answering ssh" >&2
    exit 1
fi

echo "  the box is answering"

# The box may already be the installer — a conversion that failed
# half way through leaves it there, and the conversion is then
# resumed from the install rather than started again. The marker is
# the root filesystem: the installer runs from RAM.
already_installer=false
if "$g_path" remote exec -- 'test "$(findmnt -no FSTYPE / 2>/dev/null)" = tmpfs' 2>/dev/null; then
    already_installer=true
fi

echo
echo "── 1. the installer image ──────────────────────────────────"

if [[ $already_installer == true ]]; then
    echo "  the box is already the installer — going straight to the install"
else
echo "  streaming the prebuilt NixOS installer, and kexecing into it"

# The installer is streamed *to the box*, and unpacked *there*. It
# cannot be built here: a plain Ubuntu box has no nix, and building
# the image would need one. That is why there is a prebuilt one — the
# community's, from nixos-images.
#
# The URL is the estate's own: the nixbox's ramboot-installer verb
# names the same image. It runs on the box it is pointed at, over
# ssh, so the download and the unpack are run on the box.
installer_url="https://github.com/nix-community/nixos-images/releases/latest/download/nixos-kexec-installer-noninteractive-x86_64-linux.tar.gz"

# The architecture is the BOX's, not this machine's.
#
# The local machine is often not the box's architecture — an arm64
# laptop renting an x86_64 host is the ordinary case — and the
# installer image has to be the box's, or the box will not boot it.
#
# The box says which it is, in its meta. The instance's shape says it
# too, and the two are the same thing said twice; the meta is what
# the resolver matches on, so it is the one to read.
box_arch="$(jq -r '.meta.arch // empty' "${box_dir}/.box.json" 2>/dev/null)"

case "$box_arch" in
    amd64|x86_64) arch_suffix="x86_64-linux" ;;
    arm64|aarch64) arch_suffix="aarch64-linux" ;;
    *)
        echo "error: the box does not say what architecture it is" >&2
        echo "  meta.arch is amd64 or arm64" >&2
        exit 1
        ;;
esac
installer_url="https://github.com/nix-community/nixos-images/releases/latest/download/nixos-kexec-installer-noninteractive-${arch_suffix}.tar.gz"

# The remote command is one line, because the framework's IFS splits
# a command on newlines — so a multi-line command arrives as one
# argument per line, and the second line is run on its own.
if ! "$g_path" remote exec -- "set -e; mkdir -p ${remote_home}/kexec; curl -fsSL '$installer_url' | tar -xzf - -C ${remote_home}/kexec --strip-components=1; ls -l ${remote_home}/kexec/run ${remote_home}/kexec/bzImage ${remote_home}/kexec/initrd"; then
    echo "error: could not stream the installer image" >&2
    exit 1
fi

# The kexec: the box's kernel is replaced with the installer's.
#
# The connection is expected to die — that is what kexec does, and it
# is what happens: the kernel is replaced under the ssh that is running
# it. So the ssh is given a timeout, and it is given a short one,
# because the kexec happens in six seconds and the ssh has nothing
# left to say after that.
#
# Without it the ssh waits for the connection to close, and the
# connection never closes: the machine it was talking to has been
# replaced underneath it. The conversion sat there for seventy-eight
# minutes once, waiting for a download that had already finished.
echo
echo "  kexecing into the installer"
timeout 60 "$g_path" remote exec -- "${remote_sudo} ${remote_home}/kexec/run" >/dev/null 2>&1
# The connection is expected to die as the kernel is replaced, so
# there is nothing to say about how it ended.
echo "  the connection dropped, which is what kexec does"
fi

# --- 2. wait for the installer ------------------------------------------

echo
echo "── 2. the installer ────────────────────────────────────────"
echo "  waiting for the box to come back as the installer"

# The installer keeps the box's ssh host keys, so the known_hosts entry
# still matches. The wait is for the box to answer at all, and for it
# to be the installer rather than the system it was.
#
# The marker is the root filesystem: the installer runs entirely in
# RAM, so its root is a tmpfs. The Ubuntu box it replaces has its
# root on the disk. Nothing else distinguishes them — the installer is
# itself a NixOS system, and it has /etc/NIXOS and a system profile
# of its own.
if [[ $already_installer != true ]]; then
    waited=0
    up=false
    while [[ $waited -lt 300 ]]; do
        if "$g_path" remote exec -- 'test "$(findmnt -no FSTYPE / 2>/dev/null)" = tmpfs' 2>/dev/null; then
            up=true
            break
        fi
        sleep 5
        waited=$(( waited + 5 ))
    done

    if [[ $up != true ]]; then
        echo "error: the box did not come back as the installer" >&2
        exit 1
    fi

    echo "  the box is the installer"
fi

# --- 3. nixos-anywhere, from inside -------------------------------------

echo
echo "── 3. the install ──────────────────────────────────────────"
echo "  nixos-anywhere, from inside the installer"

# The configuration is copied to the box first: nixos-anywhere reads
# it there, and it cannot reach this machine.
#
# It is copied as a tarball over scp, rather than as a tar stream piped
# into ssh. The stream works — but only if the remote command is one
# quoted argument, and the framework's IFS splits on newlines, so a
# multi-line command given as separate words becomes several remote
# commands and the second one is run on its own.
#
# A tarball is a file, and a file crosses an ssh connection in one
# piece, with no such subtlety.
#
# And it fails loudly. A stream that goes nowhere extracts nothing,
# and nothing says so — the install would then fail on a missing
# flake, which looks like a broken configuration rather than a
# transfer that did not happen. The tarball is either there or it is
# not, and the conversion checks which.
remote_flake="${remote_home}/hydrabox"
tarball="$(mktemp -t hydrabox-flake.XXXXXX).tar"
trap 'rm -f "$tarball" "$tarball.gz"' EXIT

# The tree is cooked before it is copied.
#
# The cook step is the estate's own: it renders every "*-tmpl.*" file
# in place, with bash-tpl, from the environment. The tunnel's
# credentials are one of those templates — the token comes from the
# estate's secrets file, and it must not be in the flake, because a
# secret in a flake is a secret in the nix store.
#
# It is cooked here and not in the box's own directory, so the
# rendered file is a build artefact of the conversion rather than
# something lying about in the tree.
cook_dir="$(mktemp -d -t hydrabox-cook.XXXXXX)"
trap 'rm -f "$tarball" "$tarball.gz"; rm -rf "$cook_dir"' EXIT

# The ROOT tree is the box's whole tree, and it is what becomes the
# installed system's root: the host's configuration at /etc/nixos, and
# the files Nix does not manage beside it.
#
# So it is one tree, and the flake is inside it. The conversion cooks
# it, and the cooked tree is what crosses to the box.
cp -R "${box_dir}/ROOT/." "$cook_dir/"

# The box's own json is copied in too, because a template reads the
# box's facts from it by relative path — the estate's own templates
# do the same.
cp "${box_dir}/.box.json" "$cook_dir/.box.json"

# The tree is cooked with the estate's cooker, so the cook command
# and the conversion do the same thing.
hydrabox_cook_render "$cook_dir" "${box_dir}/.box.json" || exit 1

# The templates are excluded from what crosses.
#
# A "*-tmpl.*" file is the SOURCE of a cooked file, not a module —
# it holds bash-tpl syntax that Nix cannot parse. The estate excludes
# them from mutagen, for the same reason and with the same rule:
# a box whose configuration directory carries a template would
# otherwise get it, and the layer crawler imports every .nix file it
# finds, and the build fails on the template's syntax before it
# ever reaches the module the template produced.
#
# So the tree keeps them and the transport leaves them behind. That
# is the estate's shape: the tree holds the source and the artefact,
# and what reaches the box is the artefact.
cook_infix="$(jq -r '.cook.infix // "-tmpl."' "${box_dir}/.box.json" 2>/dev/null)"
find "$cook_dir" -name "*${cook_infix}*" -delete

tar -C "$cook_dir" -cf "$tarball" . 2>/dev/null
gzip -f "$tarball"

if ! scp -q -i "$key" \
        -o StrictHostKeyChecking=no \
        -o UserKnownHostsFile=/dev/null \
        "${tarball}.gz" "${ssh_user}@${address}:${remote_home}/"; then
    echo "error: could not copy the configuration to the box" >&2
    exit 1
fi

# The tree is unpacked, and it is the whole of it: the box's
# configuration at /etc/nixos, and the files that become the root.
#
# It is unpacked on the installer, because nixos-anywhere reads the
# flake from there, and it is the same tree that nixos-anywhere copies
# into the installed system.
"$g_path" remote exec -- "rm -rf $remote_flake && mkdir -p $remote_flake && tar -C $remote_flake -xzf ${remote_home}/$(basename "$tarball").gz" >/dev/null 2>&1

# The flake is at the path it has in the tree, because the tree's
# paths are the system's paths. So it is not at the root of the
# unpacked tree — it is at etc/nixos, where the box's configuration
# lives.
if ! "$g_path" remote exec -- "test -e $remote_flake/$flake_path/flake.nix" 2>/dev/null; then
    echo "error: the configuration did not arrive on the box" >&2
    exit 1
fi

echo "  the configuration is on the box at $remote_flake"

# The install. The installer has nix, and the disko module comes from
# the flake's own inputs, so the whole install is one command.
#
# The hardware configuration is generated during the install, but it is
# not imported: the qemu-guest profile carries the hardware instead,
# because the generated file declares the filesystems and disko
# declares them too, and two declarations of the same thing is a
# conflict.
#
# The ROOT tree is copied into the installed system by nixos-anywhere's
# --extra-files, which tars its contents into the mounted target
# filesystem. So the files land at the root of the system — and they
# land after disko has written the disk, so they survive it.
#
# It is the installer's own filesystem that the tree is in, so the
# path is the one on the box.
# The whole tree becomes the system's root. The credentials and the
# configuration land where they belong: /etc/cloudflared and
# /etc/nixos.
extra_files="--extra-files ${remote_flake}"

# The install writes the disk and installs the system, so it is run
# as root. Where the box's user is root this is empty; where it is
# not, the sudo is the user's own.
# The install.
#
# The install is long — it fetches the whole closure and builds the
# system — and it is detached, because the ssh that starts it will not
# last: an install is quiet for minutes at a stretch, and ssh's
# keepalive gives up. When it does, the install dies with it, the log
# stops mid-fetch with no error anywhere, and the box is left
# half-way.
#
# But nixos-anywhere cannot simply be detached: it keeps the key it
# uses to reach the box in a temporary directory and removes it on
# exit, and the trap fires when the shell exits — which is what
# detaching causes:
#
#   Warning: Identity file /tmp/tmp.XXXX/nixos-anywhere not accessible
#   Received disconnect from 127.0.0.1 port 22:2: Too many authentication failures
#
# So it is detached with setsid, which puts it in a new session with
# no controlling terminal: the ssh dies, and nixos-anywhere's shell
# does not, so the trap does not fire and the key stays.
#
# And it is given the box's own key with -i, so it does not generate
# one at all — the key it uses is then the key the box already
# accepts.
#
# The exit status is written by the wrapper, because that is the only
# thing that survives to write it.
install_log="${remote_home}/hydrabox-install.log"
install_rc_file="${remote_home}/hydrabox-install.rc"

# The key, on the box.
#
# nixos-anywhere is given the box's own key, so it does not generate
# one — and so the key it uses is one the box already accepts. The
# key is copied here because nixos-anywhere's -i names a file on the
# machine it runs on, and it runs on the box.
# The key is copied with scp, because nixos-anywhere's -i names a
# file on the machine it runs on, and it runs on the box.
scp -q -i "$key" \
    -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null \
    "$key" "${ssh_user}@${address}:${remote_home}/hydrabox-key" 2>/dev/null || true
"$g_path" remote exec -- "chmod 600 ${remote_home}/hydrabox-key" 2>/dev/null || true

# The wrapper is written here, and copied, rather than being written
# by a heredoc inside a remote command.
#
# A heredoc inside a double-quoted remote command collapses: the
# local shell eats the backslashes, and the box's shell then sees a
# line continuation and puts the whole command on one line.
#
# So the script is built here, with the values already in it, and
# copied over.
install_script="$(mktemp -t hydrabox-install.XXXXXX)"
# The exit status is the script's own, and the script runs on the
# box — so "$?" must be expanded by the box's shell, not here. The
# heredoc is quoted so that nothing is expanded here, and the values
# that must be are put in afterwards by the box's own shell, which
# reads them from the arguments.
cat > "$install_script" <<'INSTALLER'
#!/bin/sh
# The values come in as arguments, so the script carries no
# substitutions of its own.
install_log="$1"
install_rc_file="$2"
shift 2

# The command comes in the environment, as one quoted string. It is
# split here, on the box, by the shell that will run it — the flake's
# URI carries a "#", and bare that would start a comment, which is
# why it is quoted.
eval "set -- $HYDRABOX_INSTALL_CMD"

"$@" > "$install_log" 2>&1
echo $? > "$install_rc_file"
INSTALLER
chmod +x "$install_script"

scp -q -i "$key" \
    -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null \
    "$install_script" "${ssh_user}@${address}:${remote_home}/hydrabox-install.sh" || {
        echo "error: could not copy the install script to the box" >&2
        exit 1
    }
rm -f "$install_script"

# The command the script runs, as arguments — the nix invocation
# with every option, and the two paths.
install_cmd=(
    ${remote_sudo} nix run -- github:nix-community/nixos-anywhere
    --flake "${remote_flake}/${flake_path}#${output}"
    --target-host "${ssh_user}@127.0.0.1"
    --phases disko,install
    ${extra_files}
    --generate-hardware-config nixos-generate-config ./hardware-configuration.nix
    -i "${remote_home}/hydrabox-key"
)

# Each argument is quoted on its own, because they are passed through
# a shell on the box and the flake's URI carries a "#" — which, bare,
# would start a comment and lose the rest of the line.
#
# The quoting is done by hand rather than with printf %q, which bash
# 3.2 on macOS does not have.
# The remote command is one line.
#
# The framework splits a command on newlines — its IFS is newline and
# tab — so a multi-line command arrives as one argument per line. The
# install's arguments would then arrive as separate words, each
# losing its quoting, and the "#" in the flake's URI would start a
# comment.
#
# So it is one line, and the arguments are quoted inside it.
#
# The quoting is the shell's, and it is done with single quotes
# because the arguments carry a "#" — a "#" inside double quotes is
# still a "#", but a "#" that is bare starts a comment, and that is
# what happened.
#
# The whole argument list is passed in the environment instead, which
# is one value and needs no quoting at all: it is read by the script
# with eval, on the box, by the shell that will run it.
install_args="$(printf "'%s' " "${install_cmd[@]}")"

# The install is started, and the status file is cleared first — for
# the wait below to mean anything. A status file left over from a
# previous run would say the install had finished when it had not.
"$g_path" remote exec -- "set -e; rm -f ${install_log} ${install_rc_file}; chmod +x ${remote_home}/hydrabox-install.sh; HYDRABOX_INSTALL_CMD='${install_args}' setsid ${remote_home}/hydrabox-install.sh ${install_log} ${install_rc_file} >/dev/null 2>&1 < /dev/null &" >/dev/null 2>&1

# And then wait for it.
#
# The wait is by the exit status file: the install writes it when it
# has finished, and the log says how it went. The timeout is an hour
# — an install that fetches a closure and builds a system takes a
# while, and the box is not in a hurry.
install_waited=0
install_done=false
while [[ $install_waited -lt 3600 ]]; do
    if "$g_path" remote exec -- "test -f ${install_rc_file}" 2>/dev/null; then
        install_done=true
        break
    fi
    sleep 15
    install_waited=$(( install_waited + 15 ))
done

if [[ $install_done != true ]]; then
    echo
    echo "error: the install did not finish in an hour" >&2
    echo "  the box is the installer: ssh in and look at ${install_log}" >&2
    exit 1
fi

install_rc="$( "$g_path" remote exec -- "cat ${install_rc_file}" 2>/dev/null | tr -d '[:space:]' )"
[[ -z "$install_rc" ]] && install_rc=1

# The tail of the log, either way — it is where the answer is.
"$g_path" remote exec -- "tail -25 ${install_log}" 2>/dev/null | tail -25

if [[ $install_rc -ne 0 ]]; then
    echo
    echo "error: the install failed" >&2
    echo "  the box is the installer: ssh in and look at ${install_log}" >&2
    exit 1
fi

# --- 4. the box, rebooted ------------------------------------------------

echo
echo "── 4. the box, rebooted ────────────────────────────────────"

# The installer runs from RAM. The system that was just installed is
# on the disk, and the box only boots it after a reboot — so the
# reboot is part of the conversion, not an afterthought.
#
# The connection dies as the box goes down, which is expected.
"$g_path" remote exec -- "sync; (sleep 2 && reboot) >/dev/null 2>&1 &" >/dev/null 2>&1 || true

echo "  rebooting into the installed system"

# The installed system has /etc/NIXOS, and the installer does not —
# the installer's own /etc/NIXOS is empty, and its root is a tmpfs.
waited=0
installed=false
while [[ $waited -lt 300 ]]; do
    if "$g_path" remote exec -- 'test -e /etc/NIXOS && test "$(findmnt -no FSTYPE / 2>/dev/null)" != tmpfs' 2>/dev/null; then
        installed=true
        break
    fi
    sleep 5
    waited=$(( waited + 5 ))
done

if [[ $installed != true ]]; then
    echo "error: the box did not come back as NixOS" >&2
    exit 1
fi

echo "  the box is back, and it is NixOS"

# --- 5. the Hydra services ------------------------------------------------

echo
echo "── 5. the Hydra services ───────────────────────────────────"
echo "  waiting for Hydra to come up"

waited=0
while [[ $waited -lt 120 ]]; do
    if "$g_path" remote exec -- "systemctl is-active --quiet hydra-builder.service" 2>/dev/null; then
        echo "  hydra is running: the evaluator, the builder, the web interface"
        break
    fi
    sleep 5
    waited=$(( waited + 5 ))
done

if [[ $waited -ge 120 ]]; then
    echo "  hydra is not up yet — look at the journal on the box" >&2
    exit 1
fi

echo
echo "converted: the host is NixOS, and Hydra is on it."
echo "           the interface is on port 3000."
echo "           'hb build' puts a project's derivations through it."
exit 0
