# Strata on Gentoo

The package installs a read-only tree under `/usr/lib/strata` and keeps
everything it writes under `/var/lib/strata`, the home of the `strata`
user.  `strata-setup` runs the upstream installer as that user in
packaged mode (`STRATA_STATE_DIR=/var/lib/strata`): it writes
`/var/lib/strata/strata-<tag>.json`, puts model data in
`/var/lib/strata/data`, and never runs pip, downloads an engine, or
compiles one.  It never starts the server either: a run that ends with
exit code 0 prints `systemctl enable --now strata@<tag>.service` for
each config it wrote, and that command starts it.  A run that fails or
writes no config (`--check`, for example) prints none, and so does
`setup.py` run with `STRATA_STATE_DIR` set to any folder other than
`/var/lib/strata`, the only one the unit reads.
`strata@<tag>.service` serves that config on the port it records (8095
for a new install) and logs to the journal.  The tag goes into the
unit name as it is, without `systemd-escape`.  Setup's own tags hold
only lower-case letters, digits, `.`, `_`, and `-`.  For a config whose
tag a unit name cannot hold, setup prints a note to rename the file
instead.

The example drop-ins named below are installed uncompressed in
`/usr/share/doc/strata-<version>/examples/`.  Copy one to
`/etc/systemd/system/strata@.service.d/` (all tags) or
`/etc/systemd/system/strata@<tag>.service.d/` (one tag), edit it, and
run `systemctl daemon-reload`.

## Serving models from your own Hugging Face cache

The default is a separate cache in `/var/lib/strata/huggingface`.  To
reuse the models you already downloaded as your own user (`alice`
below), bind-mount your cache's `hub` folder into it instead.

1. Let `strata` read the hub cache, now and for future downloads.
   Share only `hub`: the cache root also holds your Hugging Face
   token, and `hf auth login` resets the root's mode, which masks off
   any ACL there.

       setfacl -R -m u:strata:rX ~alice/.cache/huggingface/hub
       setfacl -R -d -m u:strata:rX ~alice/.cache/huggingface/hub

2. Mount it read-only in `/etc/fstab`:

       /home/alice/.cache/huggingface/hub  /var/lib/strata/huggingface/hub  none  bind,ro  0 0

   Create the mount point first if it is missing:
   `install -d -o strata -g strata -m 0750 /var/lib/strata/huggingface /var/lib/strata/huggingface/hub`.

3. Install the `hf-cache-bind-mount.conf` drop-in.  It orders the
   service after the mount (`RequiresMountsFor=`), so the server never
   starts on the empty directory beneath it.

4. With SELinux, the policy's `strata.fc` marks
   `/var/lib/strata/huggingface` as `<<none>>`, so `restorecon` never
   relabels it and the bind-mounted cache keeps its own home-directory
   labels.  `strata_t` may not read those by default; the
   `strata_read_user_cache` boolean grants it:

       setsebool -P strata_read_user_cache on

5. Download as yourself (`hf download <repo> --revision <rev>`), then
   point setup at the snapshot folder that holds the `.gguf` shards
   (some repositories keep each quant in a subfolder) through the mount:

       strata-setup ... --gguf-dir /var/lib/strata/huggingface/hub/models--<org>--<name>/snapshots/<rev>[/<quant>]

Keep the mount read-only.  `StateDirectory=strata` makes systemd chown
`/var/lib/strata` recursively whenever its owner does not match the
`strata` user (a changed UID, or a manual `chown`), and that recursion
can reach into a writable bind mount and hand your own files to
`strata`.  On a read-only mount the chown fails instead.  Never
`chown -R` `/var/lib/strata` by hand while the cache is mounted.

## A data directory elsewhere

Model data and packs need 70 to 120 GB per model, and the packs are read
on every token, so a fast local disk can beat `/var/lib`.  For
`/srv/strata-data`:

    install -d -o strata -g strata -m 0750 /srv/strata-data
    semanage fcontext -a -t strata_var_lib_t '/srv/strata-data(/.*)?'
    restorecon -Rv /srv/strata-data
    strata-setup ... --data-dir /srv/strata-data

Skip the `semanage` and `restorecon` lines without SELinux.  The unit
can write only to `/var/lib/strata`, so also install the
`data-dir.conf` drop-in with your path in `ReadWritePaths=`.

## Allowed host names

The server checks each request's `Host` header against the names it
knows, a guard against DNS rebinding.  Clients that reach it under
another name (a reverse proxy, `my-server.lan`) need that name allowed.
Install the
`allowed-hosts.conf` drop-in and set `STRATA_ALLOWED_HOSTS` to a
comma-separated list of names (ports are ignored).  The same list can
go in the config as `"allowed_hosts": ["my-server.lan"]`, or set an
API key (`"api_key"`) instead.

## Network access

The server itself reaches out only for MCP tool servers and for images
given by URL.  `--offline` blocks both, and it stops the server at
start when the config declares MCP servers, a `before_load` command, or
remote image sources (`images` or `vision` with `remote_sources`,
`allowed_hosts`, or `url`): remove those from the config first.  With
`USE=default-offline` every instance starts with it; without the flag
none does.  Either way, the `offline.conf` and `online.conf` drop-ins
switch an instance (or all of them) to the other behaviour.  Install
either one as `network.conf`: systemd applies drop-ins of different
names in name order across directories, so an instance's `offline.conf`
would lose to a template-wide `online.conf`, while an instance's
`network.conf` replaces the template's.  Downloads and setup never go
through the service.

## Images

With `USE=vision` the package installs two image readers next to the
engine: `strata-vision-hip` on the GPU and `strata-vision` on the CPU.
`strata-setup` finds them in the engine's `BUILD.json` and records the
reader in the config, so a model with a picture encoder reads images.
By default setup picks the GPU reader on a card with about 24 GB of
video memory or more, and the CPU reader on a smaller card; the CPU
reader is also the GPU reader's fallback.  Without the flag those
models answer text only.

## hipBLASLt tuning

With `USE=hipblaslt` the engine uses hipBLASLt for the dense matrix
products of the prompt and installs upstream's tuning tables in
`/usr/lib/strata/engine/tuning`.  It loads the table for its GPU and
the running hipBLASLt version by itself on RDNA 3 cards (gfx11, Strix
Halo included) and on a Radeon AI PRO R9700.  The engine takes a card
for an R9700 when it is a discrete gfx1201 with at least 30 GiB and 64
or 32 compute units, and loads the table there in its default R9700
fast mode: `STRATA_R9700_Q4` and `STRATA_R9700_Q4_EXACT` unset, and
`STRATA_R9700_Q4_PF_LT` not `0`.  Upstream measured a 128K-token prompt
82% faster with it on an RX 7900 XTX.  Set
`Environment=STRATA_HIPBLASLT_TABLE=off` in a drop-in to turn that off.
Other RDNA 4 cards (gfx12) load no table by default;
`Environment=STRATA_HIPBLASLT_TABLE=on` turns it on.  Upstream ships no
gfx12 table for hipBLASLt 1.4 (ROCm 10.1), so with it every gfx12 card,
the R9700 included, runs without one.  A card or hipBLASLt version
without a table falls back to plain hipBLAS.

## Models with their own engine

DeepSeek-V4.1-Flash, Hy4-Flash, Inkling-2-Mini, Ling-3.2-Air,
NemoChonk, Qwen4-35B-A3B, Muse-Glimmer, and any model in upstream's
model feed with a shape of its own run on separate engine programs.
The source of the named families' engines is in the release, under
`engine/src/`, and upstream's setup gets a ready-made engine through
its signed update feed (or, for
Hy4-Flash, Inkling-2-Mini, and Ling-3.2-Air, compiles one with
`--build`).  This package never fetches an engine.  It builds six of
them from the release, each behind a USE flag that is off by default:

| USE flag | Program | Models |
| --- | --- | --- |
| `dsv41` | `strata-dsv41` | DeepSeek-V4.1-Flash-1214 |
| `glimmer` | `strata-glimmer` | Meta Muse-Glimmer 1.5 30B |
| `hy4` | `strata-hy4` | Tencent Hy4-Flash (`.strata` form) |
| `inkling` | `strata-inkling` | Inkling-2-Mini |
| `ling32` | `strata-ling32` | inclusionAI Ling-3.2-Air |
| `nemochonk` | `strata-nemochonk` | Mistral 5 Nano NemoChonk-Nano-95B-A7B |

Each program goes into `/usr/lib/strata/engine/`, and
`engine/BUILD.json` lists the ones built in `"engines"`.  For those
models `strata-setup` runs the listed program as installed and writes
its path into the config.  For a model whose flag is off, or for
Qwen4-35B-A3B and feed models of their own shape, it stops.

Qwen4-35B-A3B is left out.  Upstream runs it on the main `strata`
engine built a second time with the `q4_lite` geometry, and its setup
flow reads the engine's component manifests, which would take more
than one more patch to setup.

The `hy4` and `ling32` builds carry a patch each that drops the
`-mavx2 -mfma -mf16c` upstream forces on a few of their files when the
package builds for a CPU without all of AVX2, FMA3, F16C, and BMI2.
Hy4-Flash then picks its AVX2 kernels at run time, and Ling-3.2-Air
falls back to scalar code.  The other four need no patch:
Inkling-2-Mini follows the main engine's CPU floor, and DeepSeek-V4.1,
Muse-Glimmer, and NemoChonk choose their AVX2 and AVX-512 code at run
time.

Some engine sources cite notice files that the release does not hold:
the DFlash 2 code in Inkling-2-Mini cites `notices/BASALT-MIT.txt`, and
the DeepSeek-V4.1 code cites `third_party/project-maya/NOTICE.md`.
Neither file is installed.

What is tested: the package built through Portage, with its specs
(`src_test`), for gfx1100 only: once with all six flags, `hipblaslt`,
and `vision`, and once with `dsv41` alone and neither of the other two.
Each installed engine program's `--version` ran on a CPU with AVX and
no AVX2.  What is not: any GPU target other than gfx1100, a build with
one of the other five engine flags alone, and the SELinux labels of the
programs on a live system.  No engine program has loaded a model here,
so their GPU kernels, and their CPU code paths under load, are
untested.

AngelSlim's Hy4-Flash GGUF builds use no engine program, with or
without `hy4`, so this package's check does not stop them: upstream
runs them on a Strata engine built with its Hy4-Flash GGUF code.  That
code exists only in upstream's NVIDIA CUDA engine, so on an AMD card
upstream's own check stops setup for them too.

## Huge pages

The engine asks for its CPU expert arena in 2 MiB huge pages, all or
nothing.  With the pool short by even one page, it logs
`MAP_HUGETLB unavailable (needed N 2 MiB pages, vm.nr_hugepages=M)`
and falls back to normal pages, plus transparent huge pages where the
kernel gives them.  It still runs, just with more TLB misses.

The reliable way to get the pages is to reserve them at boot, before
memory fragments.  Add `hugepages=N` to the kernel command line, or
put `vm.nr_hugepages = N` in `/etc/sysctl.d/strata.conf`.  Those pages
are gone for everything else until you lower the number again.

To hold them only while the instance runs, install the
`hugepages.conf` drop-in under `strata@<tag>.service.d/` and set
`STRATA_HUGEPAGES=N`.  Before each start, `/usr/libexec/strata-hugepages`
adds N pages to the pool; after each stop it takes back what it added.
On a long-running machine the kernel may find fewer than N free 2 MiB
blocks.  The helper then gives back what it got, logs how many it
found, and lets the instance start on normal pages.  If that keeps
happening, reserve the pages at boot instead.

## SELinux

`sec-policy/selinux-strata` runs the server and its engine in
`strata_t`, for now as a permissive domain: denials are logged, not
enforced.  Base policy 2.20260922 and later label `/dev/kfd`, the ROCm
compute node, as `xserver_misc_device_t`, which `strata_t` may open.
Older base policies leave it `device_t`, so `selinux-strata` versions
for them label it `hsa_device_t` (the type Fedora uses) themselves.
There `unconfined_t` reaches `/dev/kfd`, but no rule in the base policy
or `selinux-strata` lets a confined user domain such as `staff_t` or
`user_t` open `hsa_device_t` or `device_t`.  On 2.20260922 those
domains may open `/dev/kfd` as `xserver_misc_device_t` through the
xserver module (`sec-policy/selinux-xserver`), which the base policy
does not include.  That module also gives them `/dev/dri`, but only
with its `xserver_allow_dri` boolean, which is off by default.  Two
labels for one path fail the policy load, so the `selinux-strata`
versions for the older bases block newer base policies.  Upgrade
`selinux-base-policy` and `selinux-strata` in one `emerge`.  The new
base merges first and its load fails while the older strata module
still labels `/dev/kfd`; the newer `selinux-strata` then reloads every
module of each store, which brings in the new base.  If that reload
fails it warns; run the `semodule -s <store> -i
/usr/share/selinux/<store>/*.pp` it names.

The package labels tcp 8095 as `strata_port_t`.  Label any other port
an instance listens on, and delete that label before you uninstall the
policy, because a local label that names `strata_port_t` makes the
module removal fail:

    semanage port -a -t strata_port_t -p tcp 8096
    semanage port -d -p tcp 8096

A plain `/var/lib/strata/huggingface` (not a bind mount) created before
the policy was loaded keeps `var_lib_t`: `strata.fc` marks that path
`<<none>>`, so `restorecon` skips it.  Label it once:

    chcon -R -t strata_var_lib_t /var/lib/strata/huggingface
