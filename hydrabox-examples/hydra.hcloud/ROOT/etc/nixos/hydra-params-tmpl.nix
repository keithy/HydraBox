# The Hydra layer's parameters.
#
# This is what the host *does*: a Hydra CI server. The evaluator, the
# queue runner, the build agent and the web interface.
#
# It is a module of the flake beside it, and the flake is what
# nixos-anywhere installs onto the box. The box layer is the machine
# underneath it, and the disk is the flake's third module:
# disko.nix says what the disk is.
#
# The services here are the host's own — they are not the project's.
# The project's flake is what Hydra builds, and the two must not be
# confused: this file is HydraBox's, and it never goes near the
# project.
#
# ## Why this is a template
#
# The two values here are this box's own facts: the address the
# interface answers on, and the address its notification emails come
# from. They are in the box's model — box.pkl, in meta — and the
# model is the one place a box's facts are declared.
#
# Nix cannot read the model: pure evaluation reads only what is in
# the store, and the model is not in it. So the values are read here,
# at cook time, from the model's resolved form — .box.json, which the
# cook step puts at the root of the tree while it renders.
#
# That is the estate's own way of doing it. The dashboard's
# application-tmpl.nix reads .box.name and .box.app the same way, and
# so does every other nix template in the estate.
#
# So the template is the source and this file is the artefact: the
# cook renders hydra-params-tmpl.nix into hydra-params.nix, beside
# it, and the rendered file is a build artefact and is not tracked.
#
# The cook step is the estate's own — it renders every "*-tmpl.*" file
# in place, with bash-tpl — and the box's cook orthogonal declares it.

{ config, pkgs, lib, ... }:

{
  # The address the web interface answers on.
  #
  # It is what goes into the links in the notification emails, so it
  # has to be the address the outside world can reach — the name
  # behind the tunnel — and not this machine's own.
  services.hydra.hydraURL = "<%% jq -r '.meta.hydraURL // ""' .box.json %>";

  # The address the notification emails come from.
  #
  # It is the From: field, and it has to be an address.
  services.hydra.notificationSender = "<%% jq -r '.meta.hydraNotificationSender // ""' .box.json %>";
}
