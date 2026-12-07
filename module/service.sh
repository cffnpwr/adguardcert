#!/system/bin/sh

exec >> /data/local/tmp/adguardcert.log
exec 2>&1

MODDIR=${0%/*}

AG_CERT_HASH=0f4ed297
APEX_CERT_DIR=/apex/com.android.conscrypt/cacerts
APEX_MIRROR_DIR=${MODDIR}/apex-cacerts
SYSTEM_CERT_DIR=/system/etc/security/cacerts
SYSTEM_CERT_FILE=${MODDIR}/system/etc/security/cacerts/${AG_CERT_HASH}.0
SYSTEM_MIRROR_DIR=${MODDIR}/system-cacerts

# Lists PIDs whose parent is $1.
child_pids() {
    children="$(ps -o pid,ppid 2>/dev/null | awk -v parent="$1" '$1 ~ /^[0-9]+$/ && $2 == parent { print $1 }')"
    if [ -z "$children" ]; then
        # Fallback for the old ps (columns: USER PID PPID ...).
        children="$(ps 2>/dev/null | awk -v parent="$1" '$2 ~ /^[0-9]+$/ && $3 == parent { print $2 }')"
    fi
    echo "$children"
}

# Mounts the store staged in $2 over $1 for init, zygote and zygote's children.
inject_store() {
    # Check for pid 1
    /system/bin/sh "${MODDIR}/mount-cacerts.sh" "$1" "$2" 1

    # late_start service runs in parallel with the boot, so zygote may not be started yet.
    while [ -z "$(pidof zygote zygote64)" ]; do
        sleep 1
    done

    targets=""
    for pid in $(pidof zygote zygote64); do
        # Children that unshared their mount namespace before the store was
        # injected miss it, even if zygote has it by now (e.g. post-fs-data.sh was
        # late). mount-cacerts.sh skips the processes that already have it.
        targets="${targets} ${pid} $(child_pids $pid)"
    done

    /system/bin/sh "${MODDIR}/mount-cacerts.sh" "$1" "$2" ${targets}
}

# The monitor only makes sense if post-fs-data.sh staged a valid certificate
# store. If it did not (e.g. AdGuard's certificate is not installed, or the
# safety check failed), there is nothing to inject.
if [ -d "${APEX_CERT_DIR}" ] \
    && [ -f "${APEX_MIRROR_DIR}/${AG_CERT_HASH}.0" ] \
    && [ "$(ls -1 "${APEX_MIRROR_DIR}" | wc -l)" -gt 10 ]; then
    inject_store "${APEX_CERT_DIR}" "${APEX_MIRROR_DIR}"
fi

# The certificate staged under ${MODDIR}/system reaches the system store only
# if the root solution mounts the module directory itself. Some implementations
# (e.g. KernelSU's meta-overlayfs) mount a copy of the module files taken at
# install time instead, so a certificate staged at boot never shows up. In that
# case, mount the system store the same way as the APEX one.
if [ -f "${SYSTEM_CERT_FILE}" ] \
    && ! cmp -s "${SYSTEM_CERT_FILE}" "${SYSTEM_CERT_DIR}/${AG_CERT_HASH}.0"; then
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

    if [ -f "${SYSTEM_MIRROR_DIR}/${AG_CERT_HASH}.0" ] \
        && [ "$(ls -1 "${SYSTEM_MIRROR_DIR}" | wc -l)" -gt 10 ]; then
        inject_store "${SYSTEM_CERT_DIR}" "${SYSTEM_MIRROR_DIR}"
    else
        echo "Cancelling replacing system CA storage due to safety"
        rm -rf "${SYSTEM_MIRROR_DIR}"
    fi
fi
