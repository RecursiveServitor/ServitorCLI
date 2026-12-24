#!/bin/sh
# Invoked only by the trusted adapter, never directly from model arguments.
# All paths and the script name have been validated by the adapter.
set -eu
snapshot=$1
jail=$2
node=$3
entry=$4
exec /usr/bin/timeout --kill-after=3s 30s /usr/bin/unshare --user --map-root-user --mount --pid --fork --kill-child --net --ipc --uts /bin/sh -ceu '
  snapshot=$1; jail=$2; node=$3; entry=$4
  mount --make-rprivate /
  mount -t tmpfs -o size=128m,nodev,nosuid tmpfs "$jail"
  mkdir "$jail/usr" "$jail/work" "$jail/runtime" "$jail/tmp" "$jail/dev" "$jail/proc" "$jail/etc"
  mount --bind /usr "$jail/usr"
  mount -o remount,bind,ro,nodev,nosuid "$jail/usr"
  ln -s usr/lib "$jail/lib"
  ln -s usr/lib64 "$jail/lib64"
  ln -s usr/bin "$jail/bin"
  mount --bind "$snapshot" "$jail/work"
  mount -o remount,bind,ro,nodev,nosuid "$jail/work"
  touch "$jail/runtime/node"
  mount --bind "$node" "$jail/runtime/node"
  mount -o remount,bind,ro,nodev,nosuid "$jail/runtime/node"
  for dev in null zero random urandom; do
    touch "$jail/dev/$dev"
    mount --bind "/dev/$dev" "$jail/dev/$dev"
  done
  mount -t proc -o ro,nosuid,nodev,noexec proc "$jail/proc"
  cd "$jail"
  exec /usr/sbin/chroot "$jail" /usr/bin/setpriv --no-new-privs --bounding-set=-all --inh-caps=-all --ambient-caps=-all /usr/bin/env -i HOME=/tmp TMPDIR=/tmp PATH=/usr/bin:/runtime LANG=C.UTF-8 /usr/bin/prlimit --cpu=20 --as=17179869184 --fsize=16777216 --nofile=128 --nproc=256 -- /bin/sh -ceu '"'"'
    cd /work
    exec /runtime/node --permission --allow-fs-read=/work --allow-fs-read=/tmp --allow-fs-write=/tmp "$1"
  '"'"' sh "$entry"
' sh "$snapshot" "$jail" "$node" "$entry"
