# Self-hosted loong64 runner

The `Build deb` workflow runs the Wine tests of the `wine-loong64` package on a LoongArch64
host registered as a self-hosted runner, once `build-deb` and `build-winetest` are done. The
`test-loong64-32` and `test-loong64-64` jobs are the counterparts of `test-linux-32` and
`test-linux-64` in `ci.yml`, with the same test lists, and `test-summary` reports both in the
summary of the run, with the failing tests annotated like for a pull request.

## How the package is built

The package is built on amd64 with the image of `tools/gitlab/image-deb.docker`, which is
Debian buster: the guest runtime of LAT is a Debian 10 userland with glibc 2.28, and binaries
linked against a newer glibc, like those of a trixie build, don't start under the translator.
The same goes for the libraries that the drivers load at run time, which come from that
runtime too. The image is built by the `Build image` workflow.

`build-linux-deb` also configures Wine with `--disable-syscall-user-dispatch`: under a binary
translator, syscall user dispatch turns every system call of the translator itself into
SIGSYS, which kills each process as soon as it starts.

## What the test jobs do on the host

1. Unpack the package into the job directory with `dpkg-deb -x`, see below, and run
   `wine --version`: a package that doesn't start on the host fails the job right there, with
   the glibc versions it needs and the one the LAT runtime provides.
2. Start a display, an audio daemon and a Wine prefix, run `winetest`, and stop all three again.

Nothing is written to the home of the runner user except the installer cache of Gecko and
Mono when the package was installed with `dpkg` (see below); the prefix, the sockets and the
files the tests extract live in the job directory, which the runner wipes. The jobs keep the
host busy for a while: the 32-bit suite is the complete one, and it runs through the LAT
translator.

## Host setup

The runner needs a LoongArch64 build of `actions-runner`. Register it with the `loong64` label,
which the workflow selects with `runs-on: [self-hosted, loong64]`, and run it as a service of
the desktop user so that it can reach the session:

    ./config.sh --url https://github.com/mogotech/wine-loong64 --labels loong64
    sudo ./svc.sh install && sudo ./svc.sh start

The host needs the dependencies of the package itself (`lat` and `i386-runtime-extra`) and,
recommended, `xvfb` and `fvwm`:

    sudo apt install xvfb fvwm

With them the tests run on a private Xvfb with the window manager of the hosted runners. Without
them they run on the desktop session of the runner user, which `DISPLAY` in the `.env` file of
the runner has to point to (`:0` by default): windows pop up on the desktop, and the results
depend on its window manager and on the session being logged in.

The audio tests use a PulseAudio daemon started for the job without any sound card, so the tests
never play on the devices of the desktop session.

## Installing the package without sudo

`dpkg -i` needs root, which the runner user doesn't have. The jobs therefore don't install the
package: they unpack it with `dpkg-deb -x` into the job directory and run `bin/wine` from there.
This is enough to test the package as installed, because Wine locates `ntdll.so`, its other
libraries, the data directory and `wineserver` relative to its own location, nothing in the
package refers to `/opt/wine-loong64` itself. The workflow sets `WINEDLLPATH` as well, since
`bin/wine` derives its location from `/proc/self/exe`, which a translator may report differently.

To install the package for real instead, which keeps it on the host after the run and makes
`/usr/bin/wine-loong64` available, set the repository variable `LOONG64_DEB_INSTALL` to `dpkg`
and let the runner user run `dpkg` without a password, with `sudo visudo`:

    uos ALL=(root) NOPASSWD: /usr/bin/dpkg

The dependencies of the package have to be installed already, the job doesn't resolve them. A
passwordless `dpkg -i` is a root shell for the runner user, since any package can be installed
with it, so only grant it on a host dedicated to running the tests.
