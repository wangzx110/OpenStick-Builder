#!/bin/sh -e

CHROOT=${CHROOT=$(pwd)/rootfs}
RELEASE=${RELEASE=stable}
HOST_NAME=${HOST_NAME=openstick-debian}

say() { echo "[stage] $(date -u +%H:%M:%S) $*"; }

export DEBIAN_FRONTEND=noninteractive
export DEBCONF_NONINTERACTIVE_SEEN=true

rm -rf ${CHROOT}

update-binfmts --enable qemu-aarch64 2>/dev/null || true
if [ -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]; then
    say "binfmt qemu-aarch64 registered ($(head -2 /proc/sys/fs/binfmt_misc/qemu-aarch64 | tr '\n' ' '))"
else
    say "WARNING: binfmt qemu-aarch64 NOT registered"
fi
qemu-aarch64-static --version || true

say "1/6 mmdebstrap arm64 rootfs: start"
mmdebstrap --verbose \
    --variant=minbase \
    --architectures=arm64 \
    --keyring=/usr/share/keyrings/debian-archive-keyring.gpg \
    "${RELEASE}" ${CHROOT} http://deb.debian.org/debian
say "1/6 mmdebstrap arm64 rootfs: done"

cat << EOF > ${CHROOT}/etc/apt/sources.list
deb http://deb.debian.org/debian ${RELEASE} main contrib non-free-firmware
deb http://deb.debian.org/debian-security/ ${RELEASE}-security main contrib non-free-firmware
deb http://deb.debian.org/debian ${RELEASE}-updates main contrib non-free-firmware
EOF

cp scripts/setup.sh ${CHROOT}/setup.sh

say "2/6 setup.sh in chroot: start"
mount -t proc none ${CHROOT}/proc
mount --rbind /sys ${CHROOT}/sys
mount --rbind /dev ${CHROOT}/dev
cp /etc/resolv.conf ${CHROOT}/etc/resolv.conf
chroot ${CHROOT} /bin/sh -c /setup.sh < /dev/null
umount -l ${CHROOT}/dev ${CHROOT}/sys ${CHROOT}/proc || true
say "2/6 setup.sh in chroot: done"

rm -f ${CHROOT}/setup.sh
echo -n > ${CHROOT}/root/.bash_history

echo ${HOST_NAME} > ${CHROOT}/etc/hostname
sed -i "/localhost/ s/$/ ${HOST_NAME}/" ${CHROOT}/etc/hosts

mkdir -p ${CHROOT}/etc/systemd/system
if ls configs/system/* > /dev/null 2>&1; then
    cp -a configs/system/* ${CHROOT}/etc/systemd/system
fi

cp -a scripts/msm-firmware-loader.sh ${CHROOT}/usr/sbin

mkdir -p ${CHROOT}/etc/NetworkManager/system-connections
if ls configs/*.nmconnection > /dev/null 2>&1; then
    cp configs/*.nmconnection ${CHROOT}/etc/NetworkManager/system-connections
    chmod 0600 ${CHROOT}/etc/NetworkManager/system-connections/*
fi
sed -i '/\[main\]/a dns=dnsmasq' ${CHROOT}/etc/NetworkManager/NetworkManager.conf

mkdir -p ${CHROOT}/etc/udev/rules.d
cat << EOF > ${CHROOT}/etc/udev/rules.d/99-nm-usb0.rules
SUBSYSTEM=="net", ACTION=="add|change|move", ENV{DEVTYPE}=="gadget", ENV{NM_UNMANAGED}="0"
EOF

say "3/6 installing kernel package: start"
wget -O - http://mirror.postmarketos.org/postmarketos/v24.06/aarch64/linux-postmarketos-qcom-msm8916-6.6-r5.apk \
    | tar xkzf - -C ${CHROOT} --exclude=.PKGINFO --exclude=.SIGN* 2>/dev/null
say "3/6 installing kernel package: done"

mkdir -p ${CHROOT}/boot/extlinux
cp configs/extlinux.conf ${CHROOT}/boot/extlinux

mkdir -p ${CHROOT}/boot/dtbs/qcom
if ls dtbs/* > /dev/null 2>&1; then
    cp dtbs/* ${CHROOT}/boot/dtbs/qcom
fi

mkdir -p ${CHROOT}/lib/firmware/msm-firmware-loader

cp /usr/bin/qemu-aarch64-static ${CHROOT}/usr/bin/

echo "PARTUUID=80780b1d-0fe1-27d3-23e4-9244e62f8c46\t/boot\text2\tdefaults\t0 2" > ${CHROOT}/etc/fstab

say "4/6 rootfs tarball: start"
tar cpzf rootfs.tgz --exclude=./usr/bin/qemu-aarch64-static -C ${CHROOT} .
say "4/6 rootfs tarball: done"
