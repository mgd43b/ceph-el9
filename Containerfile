# Ceph on a Rocky Linux 9 base, for x86-64 CPUs without x86-64-v3 (no AVX2), such as Ivy Bridge Xeons.
# Upstream's quay.io/ceph/ceph:v21.* (Umbrella) is built on Rocky Linux 10, whose glibc refuses to run below v3.
# Same upstream RPMs (download.ceph.com/rpm-<ver>/el9), minus ganesha/iSCSI/scikit, which Rook does not use.
# ceph-mgr-cephadm is installed even though Rook leaves the module disabled: the 21.x dashboard asks for its settings
# after every login, and GET /api/mgr/module/cephadm fails with HTTP 500 when the module is missing.
# python3-bcrypt (EPEL) is listed explicitly too: ceph.cryptotools, which the dashboard uses to hash and verify
# passwords, imports it, but only ceph-mgr-cephadm declares the dependency. Without it, login fails with HTTP 500.
ARG FROM_IMAGE=docker.io/rockylinux/rockylinux:9
FROM ${FROM_IMAGE} AS base
ARG CEPH_VERSION=21.2.1
# Image revision for this CEPH_VERSION, read by CI to name the tag: 0 publishes v<ver>, N publishes v<ver>-N.
# Bump it when the recipe changes for the same Ceph version; reset it to 0 with a new CEPH_VERSION.
ARG IMAGE_REVISION=2
ARG FROM_IMAGE
RUN printf '%s\n' \
      '[ceph]' 'name=Ceph packages for $basearch' \
      "baseurl=https://download.ceph.com/rpm-${CEPH_VERSION}/el9/\$basearch" \
      'enabled=1' 'gpgcheck=1' 'gpgkey=https://download.ceph.com/keys/release.asc' \
      '[ceph-noarch]' 'name=Ceph noarch packages' \
      "baseurl=https://download.ceph.com/rpm-${CEPH_VERSION}/el9/noarch" \
      'enabled=1' 'gpgcheck=1' 'gpgkey=https://download.ceph.com/keys/release.asc' \
      > /etc/yum.repos.d/ceph.repo \
 && echo 'tsflags=nodocs' >> /etc/dnf/dnf.conf \
 && dnf install -y --setopt=install_weak_deps=False epel-release \
 && dnf install -y --setopt=install_weak_deps=False --enablerepo=crb \
      ceph-common ceph-exporter ceph-mds ceph-mgr ceph-mgr-modules-core ceph-mgr-modules-standard \
      ceph-mgr-dashboard ceph-mgr-rook ceph-mgr-cephadm ceph-mon ceph-osd ceph-radosgw ceph-volume \
      cephfs-mirror rbd-mirror libradosstriper1 \
      ca-certificates jq kmod lvm2 gdisk hostname less procps-ng sg3_utils e2fsprogs \
      nvme-cli smartmontools systemd-udev \
      python3-bcrypt \
 && sed -i -e 's/udev_rules = 1/udev_rules = 0/' -e 's/udev_sync = 1/udev_sync = 0/' \
      -e 's/obtain_device_list_from_udev = 1/obtain_device_list_from_udev = 0/' /etc/lvm/lvm.conf \
 && grep -q 'udev_sync = 0' /etc/lvm/lvm.conf \
 && dnf clean all && rm -rf /var/cache/dnf/* /etc/selinux /usr/share/selinux /etc/yum.repos.d/ceph.repo \
 && rpm -q ceph-osd ceph-mon ceph-mgr ceph-volume
ENV CEPH_VERSION=${CEPH_VERSION} FROM_IMAGE=${FROM_IMAGE}
# Replace the Rocky base image's labels, which would otherwise describe this image as Rocky Linux.
LABEL org.opencontainers.image.title="ceph-el9" \
      org.opencontainers.image.description="Ceph ${CEPH_VERSION} from upstream el9 RPMs on Rocky Linux 9, for x86-64 CPUs without x86-64-v3" \
      org.opencontainers.image.version="${CEPH_VERSION}" \
      org.opencontainers.image.source="https://github.com/mgd43b/ceph-el9" \
      org.opencontainers.image.url="https://github.com/mgd43b/ceph-el9" \
      org.opencontainers.image.authors="Matthew Dickinson <matt+github@alpha345.com>" \
      org.opencontainers.image.vendor="mgd43b" \
      org.opencontainers.image.licenses="LGPL-2.1-or-later" \
      name="ceph-el9" version="${CEPH_VERSION}" summary="Ceph ${CEPH_VERSION} on Rocky Linux 9 (x86-64-v2)" \
      vendor="mgd43b"

# Fails the build if any shipped ELF needs x86-64-v3 (the whole point of this image).
FROM base AS verify
RUN dnf install -y binutils && \
    bad=$(find /usr/bin /usr/sbin /usr/libexec /usr/lib64 -type f -not -path '*hwcaps*' \( -perm -u+x -o -name '*.so*' \) -print0 \
      | xargs -0 -P4 -n50 sh -c 'for f; do readelf -n "$f" 2>/dev/null | grep -Eq "x86 ISA needed:.*x86-64-v[34]" && echo "$f"; done' _) ; \
    if [ -n "$bad" ]; then echo "x86-64-v3 binaries found:"; echo "$bad"; exit 1; fi; echo "no x86-64-v3 ELF found"
# Fails the build if the dashboard cannot hash or verify a password (a crypto module the RPMs do not pull in).
RUN set -eo pipefail; \
    h=$(printf '{"password":"probe","salt_password":""}' | python3 -m ceph.cryptotools.cryptotools password_hash \
      | python3 -c 'import json,sys; print(json.load(sys.stdin)["hash"])'); \
    printf '{"password":"probe","hashed_password":"%s"}' "$h" | python3 -m ceph.cryptotools.cryptotools verify_password \
      | grep '"ok": true' >/dev/null; \
    printf '{"password":"wrong","hashed_password":"%s"}' "$h" | python3 -m ceph.cryptotools.cryptotools verify_password \
      | grep '"ok": false' >/dev/null; \
    echo "ceph.cryptotools password hash and verify ok"
# Fails the build if a mgr module the dashboard queries by name is missing, or cannot import its dependencies.
RUN for m in cephadm dashboard prometheus rook; do test -f "/usr/share/ceph/mgr/$m/__init__.py" || { echo "mgr module $m missing"; exit 1; }; done && \
    python3 -c 'import asyncssh, bcrypt, jinja2' && echo "mgr modules present"

FROM base
