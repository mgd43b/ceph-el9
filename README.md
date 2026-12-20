# ceph-el9

Ceph container images for x86-64 CPUs that lack x86-64-v3 (no AVX2), such as Intel Ivy Bridge Xeons.
They are built from upstream's own el9 RPMs on Rocky Linux 9.

```
ghcr.io/mgd43b/ceph-el9:v21.2.1-2  # linux/amd64 only
```

This is an unofficial build. It is not affiliated with or supported by the Ceph project.

## Why

Starting with Umbrella (v21), the official `quay.io/ceph/ceph` image is built on Rocky Linux 10, which requires
the x86-64-v3 microarchitecture level. On older CPUs every daemon dies at start with
`Fatal glibc error: CPU does not support x86-64-v3`, whatever distribution the host runs.

Upstream still publishes el9 RPMs for Umbrella (`download.ceph.com/rpm-<version>/el9`), and EL9 targets x86-64-v2.
This image installs those RPMs on `rockylinux:9`, so the Ceph binaries are upstream's own builds.

## What is in it

The daemons and tools that Rook uses: `ceph-common`, `ceph-mon`, `ceph-mgr` (with the core, standard, dashboard
and rook modules), `ceph-osd`, `ceph-volume`, `ceph-mds`, `ceph-radosgw`, `ceph-exporter`, `cephfs-mirror`,
`rbd-mirror`, plus `lvm2`, `gdisk`, `nvme-cli`, `smartmontools` and friends. LVM's udev integration is turned off,
as in the upstream image.

Left out compared with the upstream image: NFS-Ganesha, ceph-iscsi and the mgr modules that need scikit-learn.

The cephadm mgr module is included although Rook leaves it disabled: the 21.x dashboard reads its settings after every
login and shows an HTTP 500 error if it is missing. `python3-bcrypt` is also listed directly. The dashboard needs it to
hash and verify passwords, but only the cephadm package declares it.

## Use with Rook

```yaml
spec:
  cephVersion:
    image: ghcr.io/mgd43b/ceph-el9:v21.2.1-2
    allowUnsupported: false
```

Use Rook 1.21.5 or later. Earlier releases cannot parse Umbrella's `ceph status` while a standby mgr exists
([rook/rook#19073](https://github.com/rook/rook/issues/19073)), so they stop reconciling the MDS and RGW daemons. The
package is public, so no pull secret is needed. It has not been tried with cephadm.

Use `v21.2.1-2`. The two earlier builds break the dashboard:
- `v21.2.1` lacks `python3-bcrypt`, so login returns HTTP 500.
- `v21.2.1-1` lacks the cephadm module, so the dashboard shows an HTTP 500 error after every login.

With Rook, the dashboard also shows "503 Orchestrator is unavailable" after login. The 21.x dashboard asks for available
upgrades, which needs an orchestrator backend, and a Rook cluster has none. Upstream's image behaves the same.

## Checks

The `verify` build stage fails if any shipped binary carries an x86-64-v3 ISA note. el9 binaries carry no note at
all, so this only catches a wrong base image. The real check is starting every daemon (`ceph-mon --version`,
`ceph-osd --version`, and so on) on a CPU without AVX2, which is done before a version is used.

The same stage also hashes a password and verifies it (right and wrong) through `ceph.cryptotools`, as the dashboard
does at login. That fails the build if a crypto module the RPMs do not declare is missing. It also fails the build if a
mgr module the dashboard asks for by name (cephadm, dashboard, prometheus, rook) is missing.

## Building

```
docker buildx build --platform linux/amd64 --build-arg CEPH_VERSION=21.2.1 --target verify .
docker buildx build --platform linux/amd64 --build-arg CEPH_VERSION=21.2.1 -t ceph-el9:v21.2.1-2 .
```

CI (`.github/workflows/build.yml`) builds every change on GitHub-hosted runners. On `main` it pushes the tag named by
the `Containerfile`: `v<CEPH_VERSION>` when `IMAGE_REVISION` is 0, and `v<CEPH_VERSION>-<IMAGE_REVISION>` otherwise. It
pushes only when that tag does not exist yet, so a published tag is never replaced. To publish a recipe change for the
same Ceph version, bump `ARG IMAGE_REVISION`. For a new upstream point release, bump `ARG CEPH_VERSION`, reset
`IMAGE_REVISION` to 0, and merge.

## How long this works

Ceph's [OS recommendations](https://docs.ceph.com/en/latest/start/os-recommendations/) say that no new Umbrella
RPMs are built for EL9 once CentOS Stream 9 reaches end of life (May 2027), although Umbrella itself is supported
until June 2028. Vampire (v22) has no EL9 packages at all. After May 2027 this image can only stay on the last el9
point release, unless it moves to another base (for example Ubuntu packages, which target the plain x86-64
baseline) or to self-built RPMs.
