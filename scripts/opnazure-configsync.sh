#!/bin/sh

# opnazure-configsync.sh - keep the OPNsense config of every scale-set instance
# in step through one blob in Azure Storage.
#
# Installed by configureopnsense.sh (role VMSS) as
# /usr/local/opnazure/configsync.sh and run as a daemon(8) loop from the start
# hook 90-opnazure-configsync. Settings: /usr/local/etc/opnazure/configsync.conf
# (root only) with CONFIG_CONTAINER_URL = container URL with a SAS token
# (read, create, write), e.g. https://<account>.blob.core.windows.net/opnsense-config?sv=...
#
# Every INTERVAL seconds:
#   - Not synced yet (first boot): blob missing -> upload this instance's config
#     (If-None-Match: *, so only one instance seeds it); blob present -> pull it.
#   - Local config changed since the last sync (a save in the WebGUI or API on
#     this instance) -> upload it (If-Match: the ETag this instance last saw).
#     If another instance uploaded in between (HTTP 412), the local change is
#     dropped and the newer blob is pulled: edit on one instance at a time.
#   - Blob changed (new ETag) -> download, check it parses, keep this instance's
#     hostname, install it as /conf/config.xml and apply it (apply_config).
# Changes are compared without the <revision> block and the system hostname,
# which differ between instances. Blob versioning on the storage account keeps
# every uploaded config for rollback.
#
# Usage: configsync.sh loop | once | status

CONF=/usr/local/etc/opnazure/configsync.conf
STATE=/var/db/opnazure
CONFIG=/conf/config.xml
INTERVAL=60
API_VERSION=2021-08-06
BLOB_NAME=config.xml

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1"
}

[ -r "$CONF" ] || { log "ERROR: ${CONF} missing"; exit 1; }
. "$CONF"
[ -n "$CONFIG_CONTAINER_URL" ] || { log "ERROR: CONFIG_CONTAINER_URL not set in ${CONF}"; exit 1; }
mkdir -p "$STATE"
chmod 700 "$STATE"

CONTAINER_BASE="${CONFIG_CONTAINER_URL%%\?*}"
SAS="${CONFIG_CONTAINER_URL#*\?}"
BLOB_URL="${CONTAINER_BASE}/${BLOB_NAME}?${SAS}"

# Hash of a config without the parts that differ between instances.
norm_hash() {
    awk '
        /<revision>/ { skip = 1 }
        skip { if (/<\/revision>/) skip = 0; next }
        !host_done && /<hostname>/ { host_done = 1; next }
        { print }
    ' "$1" | sha256 -q
}

# Replace the first <hostname> (the system hostname, under <system>).
set_hostname() {
    awk -v h="$2" '
        !done && /<hostname>/ { sub(/<hostname>[^<]*<\/hostname>/, "<hostname>" h "</hostname>"); done = 1 }
        { print }
    ' "$1" > "$1.tmp" && mv "$1.tmp" "$1"
}

# Apply /conf/config.xml: the core and plugin reloads of rc.reload_all, without
# its last step (rc.freebsd stop/start). That step restarts every FreeBSD rc
# service, the Azure VM agent included, which leaves a Run Command or extension
# operation in flight hanging (the VM stays "Updating"). Those services
# (waagent, static ARP, Linux ABI) don't depend on config.xml.
apply_config() {
    /usr/local/bin/php <<'PHP'
<?php
require_once("config.inc");
require_once("interfaces.inc");
require_once("filter.inc");
require_once("auth.inc");
require_once("util.inc");
require_once("system.inc");
system_firmware_configure(true);
system_trust_configure(true);
system_login_configure(true);
system_cron_configure(true);
system_timezone_configure(true);
system_hostname_configure(true);
system_resolver_configure(true);
interfaces_configure(true);
system_routing_configure(true);
filter_configure_sync(true);
plugins_configure('local', true);
plugins_configure('vpn', true);
PHP
}

valid_config() {
    grep -q '<opnsense>' "$1" && \
        /usr/local/bin/php -r 'exit(@simplexml_load_file($argv[1]) === false ? 1 : 0);' "$1"
}

# curl wrapper: prints the HTTP status (000 = no answer); headers to $STATE/headers.
# HEAD must use -I: with -X HEAD curl waits for a body that never comes.
blob_request() {
    _method="$1"; shift
    if [ "$_method" = HEAD ]; then
        set -- -I "$@"
    else
        set -- -X "$_method" "$@"
    fi
    : > "${STATE}/body"
    _status=$(curl -sS -m 60 -o "${STATE}/body" -D "${STATE}/headers" -w '%{http_code}' \
        -H "x-ms-version: ${API_VERSION}" "$@" "$BLOB_URL" 2>>"${STATE}/curl.err")
    echo "${_status:-000}"
}

header_etag() {
    tr -d '\r' < "${STATE}/headers" | awk -F': ' 'tolower($1) == "etag" { print $2 }' | tail -1
}

save_state() {
    echo "$1" > "${STATE}/etag"
    echo "$2" > "${STATE}/hash"
}

push() {
    # $1 = condition header (If-Match: "etag" or If-None-Match: *)
    cp "$CONFIG" "${STATE}/push.xml"
    _code=$(blob_request PUT -H "x-ms-blob-type: BlockBlob" -H "Content-Type: application/xml" \
        -H "$1" --data-binary "@${STATE}/push.xml")
    case "$_code" in
        201)
            save_state "$(header_etag)" "$(norm_hash "${STATE}/push.xml")"
            log "Uploaded this instance's config (ETag $(cat "${STATE}/etag"))."
            return 0 ;;
        409|412)
            log "Upload refused (HTTP ${_code}): another instance uploaded first. Pulling its config."
            return 2 ;;
        *)
            log "WARNING: upload failed (HTTP ${_code})."
            return 1 ;;
    esac
}

pull() {
    _code=$(blob_request GET)
    if [ "$_code" != 200 ]; then
        log "WARNING: download failed (HTTP ${_code})."
        return 1
    fi
    _etag=$(header_etag)
    _new="${STATE}/pull.xml"
    mv "${STATE}/body" "$_new"
    if ! valid_config "$_new"; then
        log "ERROR: downloaded config does not parse; not applied (ETag ${_etag})."
        save_state "$_etag" "$(cat "${STATE}/hash" 2>/dev/null)"
        return 1
    fi
    set_hostname "$_new" "$(hostname -s)"
    # Same content (an instance that installed with the shared config, or its own
    # upload): record it, nothing to apply, so the filter isn't reloaded for nothing.
    if [ "$(norm_hash "$_new")" = "$(norm_hash "$CONFIG")" ]; then
        [ -f "${STATE}/hash" ] || log "Shared config already in place (ETag ${_etag}): nothing to apply."
        save_state "$_etag" "$(norm_hash "$CONFIG")"
        return 0
    fi
    cp "$CONFIG" "${STATE}/previous.xml"
    install -m 0640 -o root -g wheel "$_new" "$CONFIG"
    save_state "$_etag" "$(norm_hash "$CONFIG")"
    log "Applying config from the blob (ETag ${_etag}); previous config saved as ${STATE}/previous.xml."
    apply_config >/dev/null 2>&1 || log "WARNING: applying the config returned an error."
    # The reload may save the config again (migrations); record what it left.
    save_state "$_etag" "$(norm_hash "$CONFIG")"
}

sync_once() {
    if [ ! -f "${STATE}/etag" ]; then
        _code=$(blob_request HEAD)
        case "$_code" in
            404)
                log "No config in the blob yet: seeding it with this instance's config."
                push "If-None-Match: *" || pull ;;
            200)
                log "First sync: pulling the shared config."
                pull ;;
            *)
                log "WARNING: blob check failed (HTTP ${_code})." ;;
        esac
        return
    fi
    if [ "$(norm_hash "$CONFIG")" != "$(cat "${STATE}/hash")" ]; then
        push "If-Match: $(cat "${STATE}/etag")"
        [ $? -eq 2 ] && pull
        return
    fi
    _code=$(blob_request HEAD)
    if [ "$_code" = 200 ] && [ "$(header_etag)" != "$(cat "${STATE}/etag")" ]; then
        pull
    elif [ "$_code" != 200 ]; then
        log "WARNING: blob check failed (HTTP ${_code})."
    fi
}

case "${1:-once}" in
    loop)
        # Let the boot finish before the first reload.
        sleep 30
        while :; do
            sync_once
            sleep "$INTERVAL"
        done ;;
    once)
        sync_once ;;
    status)
        echo "blob:  ${CONTAINER_BASE}/${BLOB_NAME}"
        echo "etag:  $(cat "${STATE}/etag" 2>/dev/null || echo none)"
        echo "local: $(norm_hash "$CONFIG")"
        echo "synced: $(cat "${STATE}/hash" 2>/dev/null || echo none)" ;;
    *)
        echo "Usage: $0 loop | once | status"; exit 1 ;;
esac
