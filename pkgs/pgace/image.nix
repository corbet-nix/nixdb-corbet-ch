# SPDX-License-Identifier: MIT OR Apache-2.0
# pkgs/pgace/image.nix
#
# The OCI image that brings the ACE binary into the pod of an ACE job. The official image
# (ghcr.io/pgedge/ace) is distroless, so it cannot copy its own binary out, and a cluster whose
# Kubernetes ImageVolume feature gate is off cannot mount one; the job therefore runs this image
# as an init container (`cp /bin/ace /shared/ace`) and its main container is the database image,
# which has psql, pg_dump and the interpreter the tool needs. The binary is the release binary,
# byte-identical to the one in the official image (checked in the package). Import it on the
# nodes (k3s: `services.k3s.images`) and set `imagePullPolicy: Never`.
{
  dockerTools,
  busybox,
  pgace,
}:
dockerTools.buildLayeredImage {
  name = "corbet/pgace";
  tag = pgace.version;
  contents = [
    pgace
    busybox
  ];
  config = {
    Entrypoint = [ "${pgace}/bin/ace" ];
    User = "65534:65534";
  };
}
