#!/system/bin/sh

# KernelSU runs this script once the metamodule has mounted all modules, still
# before zygote is started.

exec >> /data/local/tmp/adguardcert.log
exec 2>&1

MODDIR=${0%/*}

AG_CERT_HASH=0f4ed297
SYSTEM_CERT_DIR=/system/etc/security/cacerts
SYSTEM_CERT_FILE=${MODDIR}/system/etc/security/cacerts/${AG_CERT_HASH}.0
SYSTEM_MIRROR_DIR=${MODDIR}/system-cacerts

# post-fs-data.sh stages the certificate under ${MODDIR}/system, which reaches
# the system store only if the metamodule mounts the module directory itself.
# Some metamodules (e.g. meta-overlayfs) mount a copy of the module files taken
# at install time instead, so a certificate staged at boot never shows up. In
# that case, mount the system store the same way as the APEX one.
[ -f "${SYSTEM_CERT_FILE}" ] || exit 0
cmp -s "${SYSTEM_CERT_FILE}" "${SYSTEM_CERT_DIR}/${AG_CERT_HASH}.0" && exit 0

rm -rf "${SYSTEM_MIRROR_DIR}"
mkdir -p -m 755 "${SYSTEM_MIRROR_DIR}"
cp -f "${SYSTEM_CERT_DIR}"/* "${SYSTEM_MIRROR_DIR}/"
cp -f "${SYSTEM_CERT_FILE}" "${SYSTEM_MIRROR_DIR}/${AG_CERT_HASH}.0"
chown -R 0:0 "${SYSTEM_MIRROR_DIR}"

# post-fs-data.sh labeled the staged certificate after the stock store.
selinux_context=$(ls -Zd "${SYSTEM_CERT_FILE}" | awk '{print $1}')
if [ -n "$selinux_context" ] && [ "$selinux_context" != "?" ]; then
    chcon -R "$selinux_context" "${SYSTEM_MIRROR_DIR}"
fi

if [ "$(ls -1 "${SYSTEM_MIRROR_DIR}" | wc -l)" -gt 10 ]; then
    /system/bin/sh "${MODDIR}/mount-cacerts.sh" "${SYSTEM_CERT_DIR}" "${SYSTEM_MIRROR_DIR}" 1 $(pidof zygote zygote64)
else
    echo "Cancelling replacing system CA storage due to safety"
    rm -rf "${SYSTEM_MIRROR_DIR}"
fi
