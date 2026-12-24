#!/bin/sh -e

CHROOT=${CHROOT=$(pwd)/rootfs}
RELEASE=${RELEASE=stable}
HOST_NAME=${HOST_NAME=openstick-debian}

say() { echo "[stage] $(date -u +%H:%M:%S) $*"; }

export DEBIAN_FRONTEND=noninteractive
export DEBCONF_NONINTERACTIVE_SEEN=true

rm -rf ${CHROOT}

say "1/6 debootstrap first stage on host: start"
debootstrap --verbose --foreign --arch arm64 \
    --keyring /usr/share/keyrings/debian-archive-keyring.gpg ${RELEASE} ${CHROOT}
say "1/6 debootstrap first stage on host: done"

say "registering arm64 binfmt for docker: start"
docker run --privileged --rm tonistiigi/binfmt --install arm64
say "registering arm64 binfmt for docker: done"

say "2/6 second stage inside arm64 container: start"
docker run --rm --privileged --platform linux/arm64 \
    -v "$(pwd)":/work -w /work \
    debian:trixie sh -eu -c '
      mount --bind /proc /work/rootfs/proc
      mount --bind /sys /work/rootfs/sys
      mount --bind /dev /work/rootfs/dev
      mount --bind /dev/pts /work/rootfs/dev/pts
      mount --bind /etc/resolv.conf /work/rootfs/etc/resolv.conf
      chroot /work/rootfs /bin/bash /debootstrap/debootstrap --second-stage < /dev/null
    '
say "2/6 second stage inside arm64 container: done"

cat << EOF > ${CHROOT}/etc/apt/sources.list
deb http://deb.debian.org/debian ${RELEASE} main contrib non-free-firmware
deb http://deb.debian.org/debian-security/ ${RELEASE}-security main contrib non-free-firmware
deb http://deb.debian.org/debian ${RELEASE}-updates main contrib non-free-firmware
EOF

cp scripts/setup.sh ${CHROOT}/setup.sh

say "3/6 setup.sh inside arm64 container: start"
docker run --rm --privileged --platform linux/arm64 \
    -v "$(pwd)":/work -w /work \
    debian:trixie sh -eu -c '
      mount --bind /proc /work/rootfs/proc
      mount --bind /sys /work/rootfs/sys
      mount --bind /dev /work/rootfs/dev
      mount --bind /dev/pts /work/rootfs/dev/pts
      mount --bind /etc/resolv.conf /work/rootfs/etc/resolv.conf
      chroot /work/rootfs /bin/sh -c /setup.sh < /dev/null
    '
say "3/6 setup.sh inside arm64 container: done"

rm -f ${CHROOT}/setup.sh
echo -n > ${CHROOT}/root/.bash_history

echo ${HOST_NAME} > ${CHROOT}/etc/hostname
sed -i "/localhost/ s/$/ ${HOST_NAME}/" ${CHROOT}/etc/hosts

cp -a configs/system/* ${CHROOT}/etc/systemd/system

cp -a scripts/msm-firmware-loader.sh ${CHROOT}/usr/sbin

cp configs/*.nmconnection ${CHROOT}/etc/NetworkManager/system-connections
chmod 0600 ${CHROOT}/etc/NetworkManager/system-connections/*
sed -i '/\[main\]/a dns=dnsmasq' ${CHROOT}/etc/NetworkManager/NetworkManager.conf

cat << EOF > ${CHROOT}/etc/udev/rules.d/99-nm-usb0.rules
SUBSYSTEM=="net", ACTION=="add|change|move", ENV{DEVTYPE}=="gadget", ENV{NM_UNMANAGED}="0"
EOF

say "4/6 installing kernel package: start"
wget -O - http://mirror.postmarketos.org/postmarketos/v24.06/aarch64/linux-postmarketos-qcom-msm8916-6.6-r5.apk \
    | tar xkzf - -C ${CHROOT} --exclude=.PKGINFO --exclude=.SIGN* 2>/dev/null
say "4/6 installing kernel package: done"

mkdir -p ${CHROOT}/boot/extlinux
cp configs/extlinux.conf ${CHROOT}/boot/extlinux

cp dtbs/* ${CHROOT}/boot/dtbs/qcom

mkdir -p ${CHROOT}/lib/firmware/msm-firmware-loader

echo "PARTUUID=80780b1d-0fe1-27d3-23e4-9244e62f8c46\t/boot\text2\tdefaults\t0 2" > ${CHROOT}/etc/fstab

say "5/6 rootfs tarball: start"
tar cpzf rootfs.tgz --exclude="usr/bin/qemu-aarch64-static" -C rootfs .
say "5/6 rootfs tarball: done"
