# SPDX-License-Identifier: MIT OR Apache-2.0
# pkgs/cpge/image.nix
#
# The OCI image that brings a prebuilt cpge binary into a pgEdge job pod as an init container
# (`cp /bin/cpge /shared/cpge`). This recipe compiles nothing: the caller supplies the cpge
# package, and busybox provides `/bin/sh` and `/bin/cp` so the init container can copy the
# binary to a shared volume. It runs non-root (`65534:65534`). Import it on the nodes
# (k3s: `services.k3s.images`) and set `imagePullPolicy: Never`.
{
  dockerTools,
  busybox,
  cpge,
  name ? "corbet/cpge",
  tag ? cpge.version,
}:
dockerTools.buildLayeredImage {
  inherit name tag;
  contents = [
    cpge
    busybox
  ];
  config = {
    Entrypoint = [ "${cpge}/bin/cpge" ];
    User = "65534:65534";
  };
}
