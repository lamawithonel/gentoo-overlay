# Radiance on Gentoo

Nobody has started this package's service or run a model with it yet.
The steps below come from the source of Radiance 2.13.0 and are untested
unless they say otherwise.

The source comes from
<https://git.radiance.stilldeadco.de/radiance/radiance-ro>, a read-only
copy of upstream's Codeberg repository that was made once, on
2026-12-24.  The Codeberg repository is gone.

One `radiance.service` serves every model, on one port.  It runs as the
`radiance` user and logs to the journal.

| Path | Content |
| --- | --- |
| `/etc/radiance/radiance.yaml` | The configuration, readable by the `radiance` group |
| `/etc/radiance/radiance.env` | Secrets for the service, readable by root only |
| `/var/lib/radiance` | Everything the service writes |
| `/usr/share/radiance` | Recipes, tables, and chat templates for `rad-convert` |
| `/usr/share/doc/radiance-<version>/examples` | The drop-ins named below |

## First start

1. Name a model under `models:` in `/etc/radiance/radiance.yaml`.  The
   file has two examples.  The service does not start without a model.
2. Check the file.  This loads and downloads nothing:

       radiance --config /etc/radiance/radiance.yaml --check

3. Start the service:

       systemctl enable --now radiance.service

An active unit is not always a ready server: some models load before
the server opens its port.  These are every model with `pin: true` or
`preload: true`, and the only model of a one-model file unless it has
`preload: false`.  Follow `journalctl -fu radiance.service`.

With more than one model, the server then loads the others in the
background, one at a time, without a request for them.  It does so while
no request waits for a model and no model is loading, and it stops once
such a load makes another model unload.  It leaves out models with
`preload: false`, which load when a request first names them.  To turn
these background loads off, set `warm-up: false` under `scheduler:`.

If none of the models that load first can start, the server exits, and
systemd starts it again, at most ten times in two hours.  After that, or
after ten starts by hand, run `systemctl reset-failed radiance.service`
before the next start.

## Changing the configuration

`systemctl reload radiance.service` makes the server read the file
again.  Changes to `cards:`, to the address, the port, the key, and most
other keys under `server:`, and to the host memory limits need a restart
instead.  Do not reload while the server is starting: until it is ready
for the signal, a reload ends it.

## Serving other machines

The server listens on 127.0.0.1 unless `host:` says otherwise.  This
package changes that default; upstream's is 0.0.0.0.  Set a key before
you open the port:

1. Put `RADIANCE_API_KEY=<key>` in `/etc/radiance/radiance.env`.
2. Uncomment `api-key-env: RADIANCE_API_KEY` in `radiance.yaml`, and set
   `host:`.
3. Restart the service.

From then on `--check` needs the variable too, and refuses the file
without it.

## Downloads

A model that names a Hugging Face repository is downloaded from
`huggingface.co` when it loads, into `/var/lib/radiance/huggingface`.
That can be at startup or in the background, before any request names the
model (see "First start").  Each later load asks for changes and
downloads them.  Control vectors are downloaded too, when a model asks
for one and none is on disk.  For a gated or private repository, set
`HF_TOKEN` in `/etc/radiance/radiance.env`.

`RADIANCE_OFFLINE`, which a patch in this package adds, stops both.  The
server then serves local files and complete earlier downloads, and
refuses any other model.  It also refuses a download whose later update
was interrupted, because old and new files may be mixed there; load the
model once with downloads on to finish the update.  The downloader script
was tested this way with a stand-in for `curl`.

`USE=default-offline` turns it on in the unit.  To switch it by hand,
copy `offline.conf` or `online.conf` to
`/etc/systemd/system/radiance.service.d/network.conf`, then run
`systemctl daemon-reload` and restart the service.  This is a setting of
the downloader, not a firewall.

Radiance has its own download layout, so it cannot use a Hugging Face
cache that other programs filled.

## Models and data elsewhere

The service can read a model from any directory that the `radiance` user
can read, except under `/home`, `/root`, and `/run/user`, which the unit
hides.  To use models from there, create `/var/lib/radiance/models`,
which the package does not, and bind-mount their directory on it in
`/etc/fstab`:

    /home/alice/models  /var/lib/radiance/models  none  bind,ro  0 0

The `radiance` user needs read access to the files.  Keep the mount
read-only: systemd can change the owner of everything under
`/var/lib/radiance` when the directory has the wrong owner, and that
could reach into a writable mount.

To download to another disk, for example to `/srv/radiance`:

1. Create the directory:

       install -d -o radiance -g radiance -m 0750 /srv/radiance

2. Copy `data-dir.conf` to `/etc/systemd/system/radiance.service.d/`,
   and set your path in it.
3. Set `download-dir:` in `radiance.yaml`.
4. Run `systemctl daemon-reload`, and restart the service.

`/var/lib/radiance/disk-tier` and `/var/lib/radiance/prefix-cache` are
there for the `disk-tier` and `prefix-cache-save` settings, which are
off by default.  The server does not create their directories itself.

## Models behind a USE flag

Two families of decision models need code that is not under a free
license.  Both flags are off by default, and that code is then neither
built nor installed.

| USE flag | Adds | License |
| --- | --- | --- |
| `liquid-d1` | Liquid AI's d1-2B and d1-3B | `LFM-1.0` |
| `glide` | fastino's GLiDE | `Fastino-Community` |

Read the license in the overlay's `licenses/` directory, then accept it
and set the flag.  For d1:

    # /etc/portage/package.license/radiance
    sci-ml/radiance LFM-1.0

    # /etc/portage/package.use/radiance
    sci-ml/radiance liquid-d1

For GLiDE, use `Fastino-Community` and `glide`.

Without the flag, the server refuses to load such a model or to answer
its decision requests, and `rad-convert` refuses to convert one.  The
message names the flag.  LFM2 and LFM3 chat models, and the other
decision models, need neither flag.

Upstream's `NOTICE` says that `core/server/adapters/systemone.cpp`
carries Liquid AI's text under the LFM Open License.  That applies only
with `USE=liquid-d1`, which alone builds that file and installs the
license that the entry points to.

## Without FFmpeg

`USE=ffmpeg` is on by default.  With `USE=-ffmpeg`, the server cannot
decode or encode media:

- An image request runs the whole generation, and then fails with
  HTTP 500.
- A video job fails.
- `/v1/models` still lists both capabilities.

This comes from reading the source.  It was not run.

## Converting and tuning

Recipes name other files relative to `/usr/share/radiance`, so run
`rad-convert` from there, with full paths for your own files:

    env -C /usr/share/radiance rad-convert /srv/hf/model \
        -o /srv/models/model.rad --recipe data/recipes/<name>.recipe

The comment at the top of a recipe gives its steps.  Some of them run
Python scripts that this package does not install.  Take these from the
source archive:

| Script | Recipes that name it |
| --- | --- |
| `tools/vhead.py` | twelve of `q38-27b-iq*-v4`, `q38-27b-native-mtp-u2`, `ornith-1.5-9b-iq4r-l-v4` |
| `tools/gptoss_prep.py` | `gpt-oss-20b-iq4r-v4`, `gpt-oss-120b-iq4r-v4` |
| `tools/pad_tp.py`, `tools/pad_verify.py` | `raon-1-mini-df2-i8`, `raon-1-mini-df2-iq4r-v4` |
| `scripts/calib_st2gram.py` | `ernie55-iq8r`, `ornith-1.5-9b-iq4r-l-v4` |
| `scripts/experiments/ernie55_iq8r_hybrid.py` | `ernie55-iq8r` |
| `scripts/engram_tables.py`, `scripts/imatrix_merge.py` | `deepseek41-ud-iq1s` |
| `scripts/convert_bfl_flux2_klein.py` | `flux2-klein-bf16`, `flux2-klein-iq8r`, for single-file finetunes |

The `docs/` files that recipes name are in
`/usr/share/doc/radiance-<version>`.  A few recipes mention recipes that
upstream does not ship.  Upstream's documents also name
files of the source tree that are not installed, such as
`deploy/compose`.

`rad-tune` measures kernel variants on your card and saves the fastest.
Its results go to `/var/lib/radiance/tune`, through a symlink beside the
plugins, so run it as the service's user while the service is stopped:

    runuser -u radiance -- env HOME=/var/lib/radiance \
        rad-tune -m /var/lib/radiance/models/model.rad

`rad-export` is not installed.  It needs PyTorch and `peft`, and
`::gentoo` has no `peft`.

## Cards

`gfx1100`, `gfx1101`, `gfx1200`, and `gfx1201` are on by default.
`gfx1102`, `gfx1103`, and `gfx1150` to `gfx1152` are off; set their
`AMDGPU_TARGETS` to build them.  2.13.0 has built with Clang 23 for
`gfx1100` alone, for `gfx1201` alone, and for all nine targets together.
No kernel has run on a card.  Upstream has kernels for more cards.

## SELinux

With `USE=selinux`, `sec-policy/selinux-radiance` runs the server in
`radiance_t`.  The domain is permissive for now: SELinux logs what the
policy would deny, and blocks nothing.  It needs base policy 2.20260922
or later.

- Once the domain enforces, downloads need
  `setsebool -P radiance_download on`.
- Port 8000 carries the base policy's `soundd_port_t` label, which the
  server may bind.  The policy lets it bind no other port.
- A data directory outside `/var/lib/radiance` needs the label of that
  one:

      semanage fcontext -a -t radiance_var_lib_t '/srv/radiance(/.*)?'
      restorecon -Rv /srv/radiance

- A bind mount keeps the labels of the files it shows, and the policy
  does not cover those of a home directory.
