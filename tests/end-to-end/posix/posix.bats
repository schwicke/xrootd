#!/usr/bin/env bash

# The preload library of XrdPosix, which makes POSIX calls of a program work
# with root:// URLs, through the helpers xrdposix-cat, xrdposix-statx,
# xrdposix-unlink and xrdposix-writev. Each test has its own server.

load ../setup/server.bash

# A library in LD_PRELOAD comes before the libraries of a program, thus its
# functions hide the ones of XrdPosixPreload, which the helpers link. For
# example, libsandbox.so of the Portage sandbox sends open() directly to libc.
# Thus XrdPosixPreload must then come first in LD_PRELOAD too.
if [[ -n "${LD_PRELOAD:-}" ]]; then
    xrdposix-cat() {
        LD_PRELOAD="libXrdPosixPreload.so:$LD_PRELOAD" command xrdposix-cat "$@"
    }
    xrdposix-statx() {
        LD_PRELOAD="libXrdPosixPreload.so:$LD_PRELOAD" command xrdposix-statx "$@"
    }
    xrdposix-unlink() {
        LD_PRELOAD="libXrdPosixPreload.so:$LD_PRELOAD" command xrdposix-unlink "$@"
    }
    xrdposix-writev() {
        LD_PRELOAD="libXrdPosixPreload.so:$LD_PRELOAD" command xrdposix-writev "$@"
    }
fi

setup_file() {
    # XrdPosix does not support musl libc yet
    ! { cc -dumpmachine 2>/dev/null | grep -q musl; } || skip 'XrdPosix does not support musl'
}

setup() {
    start_server
    echo 'This is a remote text file.' > "$SERVER_DATA/remote.txt"

    cd "$BATS_TEST_TMPDIR"
    echo 'This is a local text file.' > local.txt
    ln -s "$SERVER_URL//remote.txt" local-to-remote.txt
    ln -s "$SERVER_URL//does/not/exist" local-to-stale.txt
}

teardown() {
    stop_servers
}

require_statx() {
    [[ "$(uname)" == Linux ]] || skip 'statx is only on Linux'
}

@test "the preload library resolves all its symbols" {
    run env XRDPOSIX_REPORT=1 xrdposix-cat /dev/null
    refute_output --partial 'Unable to resolve'
}

@test "cat of a local file prints it" {
    run -0 xrdposix-cat local.txt
    assert_output 'This is a local text file.'
}

@test "cat of the local path of a file of the server prints it" {
    run -0 xrdposix-cat "$SERVER_DATA/remote.txt"
    assert_output 'This is a remote text file.'
}

@test "cat of a local file which does not exist fails" {
    run ! xrdposix-cat /this/does/not/exist.txt
}

@test "cat of a root URL prints the file" {
    run -0 xrdposix-cat "$SERVER_URL//remote.txt"
    assert_output 'This is a remote text file.'
}

@test "cat of a root URL which does not exist fails" {
    run ! xrdposix-cat "$SERVER_URL//does/not/exist.txt"
}

@test "cat of a link to a root URL prints the file" {
    run -0 xrdposix-cat local-to-remote.txt
    assert_output 'This is a remote text file.'
}

@test "cat of a link to a root URL which does not exist fails" {
    run ! xrdposix-cat local-to-stale.txt
}

@test "cat of a path below a virtual mount point prints the file" {
    XROOTD_VMP="localhost:$SERVER_PORT:/xrootd/=/" run -0 xrdposix-cat /xrootd/remote.txt
    assert_output 'This is a remote text file.'
}

@test "statx of a local directory succeeds" {
    require_statx
    run -0 xrdposix-statx .
}

@test "statx of the root URL of the server succeeds" {
    require_statx
    run -0 xrdposix-statx "$SERVER_URL//"
}

@test "statx of a local file succeeds" {
    require_statx
    run -0 xrdposix-statx local.txt
}

@test "statx of a root URL of a file succeeds" {
    require_statx
    run -0 xrdposix-statx "$SERVER_URL//remote.txt"
}

@test "statx of a local file which does not exist fails" {
    require_statx
    run ! xrdposix-statx /this/does/not/exist.txt
}

@test "statx of a root URL which does not exist fails" {
    require_statx
    run ! xrdposix-statx "$SERVER_URL//this/does/not/exist.txt"
}

@test "statx of a path below a virtual mount point succeeds" {
    require_statx
    XROOTD_VMP="localhost:$SERVER_PORT:/xrootd/=/" run -0 xrdposix-statx /xrootd/remote.txt
}

@test "statx of a link to a root URL succeeds" {
    require_statx
    run -0 xrdposix-statx local-to-remote.txt
}

@test "statx of a stale link succeeds, as it does not follow it" {
    require_statx
    run -0 xrdposix-statx local-to-stale.txt
}

@test "statx -L of a stale link fails" {
    require_statx
    run ! xrdposix-statx -L local-to-stale.txt
}

@test "statx -L of a link to a root URL succeeds" {
    require_statx
    run -0 xrdposix-statx -L local-to-remote.txt
}

@test "unlink of a local file removes it" {
    run -0 xrdposix-unlink local.txt
    [ ! -e local.txt ]
}

@test "unlink of a root URL removes the file of the server" {
    run -0 xrdposix-unlink "$SERVER_URL//remote.txt"
    [ ! -e "$SERVER_DATA/remote.txt" ]
}

# unlink() acts on the link itself, never on its target: a job which links an
# input file and unlinks the link after reading must not remove the input.
@test "unlink of a link to a root URL removes only the link" {
    run -0 xrdposix-unlink local-to-remote.txt
    [ ! -L local-to-remote.txt ]
    [ -f "$SERVER_DATA/remote.txt" ]
}

@test "unlink of a link to a path below a virtual mount point removes only the link" {
    ln -s /xrootd/remote.txt local-to-vmp.txt
    XROOTD_VMP="localhost:$SERVER_PORT:/xrootd/=/" run -0 xrdposix-unlink local-to-vmp.txt
    [ ! -L local-to-vmp.txt ]
    [ -f "$SERVER_DATA/remote.txt" ]
}

@test "unlink of a stale link removes the link" {
    run -0 xrdposix-unlink local-to-stale.txt
    [ ! -L local-to-stale.txt ]
}

# The final component is not followed, but the rest of the path is resolved as
# before: a relative path, or one through a linked directory, below a virtual
# mount point still names the file of the server, as it does for open().
@test "unlink of a relative path below a virtual mount point removes the file of the server" {
    mkdir vmp
    echo 'This is a local text file.' > vmp/remote.txt
    local vmp="$(cd vmp && pwd -P)"
    cd vmp
    XROOTD_VMP="localhost:$SERVER_PORT:$vmp/=/" run -0 xrdposix-unlink remote.txt
    [ ! -e "$SERVER_DATA/remote.txt" ]
    [ -f remote.txt ]
}

@test "unlink through a linked directory below a virtual mount point removes the file of the server" {
    mkdir vmp
    local vmp="$(cd vmp && pwd -P)"
    ln -s "$vmp" linkdir
    XROOTD_VMP="localhost:$SERVER_PORT:$vmp/=/" run -0 xrdposix-unlink linkdir/remote.txt
    [ ! -e "$SERVER_DATA/remote.txt" ]
    [ -L linkdir ]
}

@test "unlink through a link to a remote directory removes the file of the server" {
    ln -s /xrootd linkdir
    XROOTD_VMP="localhost:$SERVER_PORT:/xrootd/=/" run -0 xrdposix-unlink linkdir/remote.txt
    [ ! -e "$SERVER_DATA/remote.txt" ]
    [ -L linkdir ]
}

# A trailing slash requires a directory, and unlink() never removes one: it
# fails, and must not fall back to the file itself.
@test "unlink of a local file with a trailing slash fails and keeps the file" {
    run ! xrdposix-unlink local.txt/
    assert_output --partial 'Not a directory'
    [ -f local.txt ]
}

@test "unlink of a local directory with a trailing slash fails and keeps it" {
    mkdir dir
    run ! xrdposix-unlink dir/
    # EISDIR on Linux, EPERM on macOS
    assert_output --regexp 'Is a directory|Operation not permitted'
    [ -d dir ]
}

@test "unlink with a trailing slash below a virtual mount point keeps both files" {
    mkdir vmp
    echo 'This is a local text file.' > vmp/remote.txt
    local vmp="$(cd vmp && pwd -P)"
    XROOTD_VMP="localhost:$SERVER_PORT:$vmp/=/" run ! xrdposix-unlink "$vmp/remote.txt/"
    [ -f "$SERVER_DATA/remote.txt" ]
    [ -f vmp/remote.txt ]
}

@test "unlink with a trailing slash of a remote file keeps it" {
    XROOTD_VMP="localhost:$SERVER_PORT:/xrootd/=/" run ! xrdposix-unlink /xrootd/remote.txt/
    [ -f "$SERVER_DATA/remote.txt" ]
}

# The parent of the final component is resolved as for open(): a failure to
# resolve it fails unlink(), and it must be a directory where it is local.
@test "unlink below a local link loop below a virtual mount point fails and keeps the file of the server" {
    mkdir vmp "$SERVER_DATA/loop"
    echo 'This is a remote text file.' > "$SERVER_DATA/loop/remote.txt"
    local vmp="$(cd vmp && pwd -P)"
    ln -s "$vmp/loop" vmp/loop
    XROOTD_VMP="localhost:$SERVER_PORT:$vmp/=/" run ! xrdposix-unlink "$vmp/loop/remote.txt"
    assert_output --partial 'Too many levels of symbolic links'
    [ -f "$SERVER_DATA/loop/remote.txt" ]
}

@test "unlink below a local file below a virtual mount point fails and keeps the file of the server" {
    mkdir vmp "$SERVER_DATA/sub"
    echo 'This is a remote text file.' > "$SERVER_DATA/sub/remote.txt"
    local vmp="$(cd vmp && pwd -P)"
    echo 'This is a local text file.' > vmp/sub
    XROOTD_VMP="localhost:$SERVER_PORT:$vmp/=/" run ! xrdposix-unlink "$vmp/sub/remote.txt"
    assert_output --partial 'Not a directory'
    [ -f "$SERVER_DATA/sub/remote.txt" ]
    [ -f vmp/sub ]
}

@test "writev to a root URL writes all segments, also empty ones" {
    run -0 xrdposix-writev "$SERVER_URL//new.txt"
    assert_output 14
    [ "$(cat "$SERVER_DATA/new.txt")" = 'Hello, world.' ]
}

@test "writev to a root URL which is open for reading fails" {
    run ! xrdposix-writev -r "$SERVER_URL//remote.txt"
    [ "$(cat "$SERVER_DATA/remote.txt")" = 'This is a remote text file.' ]
}
