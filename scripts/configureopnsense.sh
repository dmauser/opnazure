#!/bin/sh

# configureopnsense.sh
# Improvements over v1:
#   - Named variables for all positional parameters (readability)
#   - Input validation with usage message and role check
#   - Timestamp-based logging via log() helper
#   - Dynamic Python binary detection (no hardcoded python3.11)
#   - Trusted gateway IP computed in Bicep (cidrHost); no get_nic_gw.py download
#   - Downloads, config placeholders and role arguments are checked; failures
#     exit non-zero so the Custom Script extension (and deployment) fails
#   - All variables properly quoted to prevent word-splitting
#   - Heredocs use quoted delimiter ('EOL') to prevent unintended expansion
#   - Removed stale commented-out dead code
#   - tar without -v flag to reduce cloud-init log noise
#   - WebGUI hook written via heredoc instead of fragile echo chains
#   - Static ARP rc.conf entries written as a single block
#   - Upstream downloads (opnsense-bootstrap, WALinuxAgent) pinned and SHA-256 checked

# ── Parameters ────────────────────────────────────────────────────────────────
# $1 = OPNScriptURI      Base URI for fetching config/scripts
# $2 = OpnVersion        OPNsense version to install
# $3 = WALinuxVersion    WALinuxAgent version to install
# $4 = Role              VM role: Primary | Secondary | TwoNics | GLB-Primary | GLB-Secondary | VMSS
# $5 = TrustedGateway    Trusted subnet gateway IP (first host, computed in Bicep with cidrHost)
# $6 = WindowsVMSubnet   Windows Management VM subnet prefix (for routing)
# $7 = ELBVip            External Load Balancer VIP (Primary only)
# $8 = SecondaryIP       Private IP of Secondary OPNsense server (Primary only)
# $9 = PasswordB64       Base64-encoded OPNsense admin password (optional, default: opnsense)
# $10 = LocalIP          GLB roles only: this NVA's trusted NIC IP = local VXLAN endpoint
# $11 = GLBIP            GLB roles only: Gateway Load Balancer frontend IP = VXLAN remote endpoint
# $12 = GLBTestApp       GLB roles only: 1 = keep the test app pass rules (TCP 80 in on glbext,
#                        any in on glbint), anything else = remove them (default deny)
# $13 = ConfigURI        Optional base URI for the config XML templates (default:
#                        OPNScriptURI). Arguments 10-12 are passed, empty for
#                        non-GLB roles, whenever this one is.
# $14 = RunCommand       1 (default) = set up Azure Run Command support (Linux binary
#                        compatibility for the RunCommandLinux extension), 0 = skip it.
#                        The template only passes it (and empty 10-13 before it) for 0.
# $15 = InboundDNATTarget Primary/Secondary/VMSS only: private IP the example inbound DNAT
#                        sends the external LB's TCP 3389 to, SNATed to the LAN address
#                        so the reply returns to the same firewall. Empty (default) =
#                        the example rules are removed. Passed with 10-14 before it.
# $16 = ConfigSyncURL    VMSS only: Azure Storage container URL with a SAS token
#                        (read, create, write). Every instance keeps its config in
#                        step through a blob there (opnazure-configsync.sh). Empty =
#                        no sync. Passed with 10-15 before it.
# For GLB-Primary, $8 is the GLB-Secondary's trusted IP (HA sync peer). New
# arguments are only ever appended, so older templates keep working.

OPN_SCRIPT_URI="$1"
OPN_VERSION="$2"
WA_LINUX_VERSION="$3"
ROLE="$4"
TRUSTED_GW="${5:-}"
WINDOWS_VM_SUBNET="${6:-}"
ELB_VIP="${7:-}"
SECONDARY_IP="${8:-}"
OPN_PASSWORD_B64="${9:-}"
LOCAL_IP="${10:-}"
GLB_IP="${11:-}"
GLB_TESTAPP="${12:-0}"
OPN_CONFIG_URI="${13:-$OPN_SCRIPT_URI}"
case "$OPN_CONFIG_URI" in
    */) ;;
    *) OPN_CONFIG_URI="${OPN_CONFIG_URI}/" ;;
esac
RUN_COMMAND="${14:-1}"
INBOUND_DNAT_TARGET="${15:-}"
CONFIG_SYNC_URL="${16:-}"

# ── Logging ───────────────────────────────────────────────────────────────────
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1"
}

# ── Input Validation ──────────────────────────────────────────────────────────
if [ -z "$OPN_SCRIPT_URI" ] || [ -z "$OPN_VERSION" ] || [ -z "$WA_LINUX_VERSION" ] || [ -z "$ROLE" ]; then
    echo "ERROR: Missing required parameters."
    echo "Usage: $0 <OPNScriptURI> <OpnVersion> <WALinuxVersion> <Primary|Secondary|TwoNics|GLB-Primary|GLB-Secondary|VMSS> <TrustedGateway> <WindowsVMSubnet> [ELBVip] [SecondaryIP] [PasswordB64] [LocalIP] [GLBIP] [GLBTestApp 1|0] [ConfigURI] [RunCommand 1|0] [InboundDNATTarget] [ConfigSyncURL]"
    exit 1
fi

# Abort (non-zero exit fails the Custom Script extension and the deployment)
die() {
    log "ERROR: $1"
    exit 1
}

# Download a file or abort
fetch_or_die() {
    fetch -q "$1" || die "Failed to download $1"
}

# ── Pinned upstream downloads ─────────────────────────────────────────────────
# Files from other projects are pinned to an exact commit or release and checked
# against a SHA-256, so an upstream change (or a tampered download) fails the
# deployment instead of silently changing what runs as root. Files from
# OPN_SCRIPT_URI come from the same place as this script and are not hashed.
# To update: see .claude/skills/new-opnsense-release/SKILL.md ("Pinned downloads").
BOOTSTRAP_COMMIT="68f95e9a4e00b3660d24255ad67ebe76bf2228ae"   # opnsense/update, 2026-12-15
BOOTSTRAP_SHA256="4084c4e03e82c22045ea6ef45088116eb4eda83192131a3f136e9c3dadf38f9e"
BOOTSTRAP_URL="https://raw.githubusercontent.com/opnsense/update/${BOOTSTRAP_COMMIT}/src/bootstrap/opnsense-bootstrap.sh.in"

# SHA-256 of the GitHub source archive per WALinuxAgent release tag.
walinux_sha256() {
    case "$1" in
        2.15.0.1) echo "f405cb90179dbe582a1c71a36af8016072c0defeb969aeee7861d5aab10499d8" ;;
        *) echo "" ;;
    esac
}

# Abort unless file $1 has SHA-256 $2
verify_sha256() {
    _actual=$(sha256 -q "$1" 2>/dev/null) || die "Cannot compute the SHA-256 of $1"
    [ "$_actual" = "$2" ] || die "Checksum mismatch for $1: expected $2, got ${_actual}"
    log "Checksum OK: $1"
}

# Backward compatibility: older templates pass the trusted subnet prefix
# (e.g. 10.0.1.0/24). Azure's gateway is the first host: network address + 1.
case "$TRUSTED_GW" in
    */*)
        _net="${TRUSTED_GW%/*}"
        TRUSTED_GW="${_net%.*}.$(( ${_net##*.} + 1 ))"
        ;;
esac
echo "$TRUSTED_GW" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$' || die "Invalid trusted gateway IP '${TRUSTED_GW}'."

case "$ROLE" in
    Primary|Secondary|TwoNics) ;;
    VMSS)
        case "$CONFIG_SYNC_URL" in
            ''|https://*\?*) ;;
            *) die "Invalid ConfigSyncURL (argument 16): must be an https container URL with a SAS token." ;;
        esac
        ;;
    GLB-Primary|GLB-Secondary)
        for _ip in "$LOCAL_IP" "$GLB_IP"; do
            echo "$_ip" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$' || die "${ROLE} requires LocalIP and GLBIP (got '${_ip}')."
        done
        ;;
    *)
        echo "ERROR: Invalid role '${ROLE}'. Must be Primary, Secondary, TwoNics, GLB-Primary, GLB-Secondary or VMSS."
        exit 1
        ;;
esac

case "$RUN_COMMAND" in
    0|1) ;;
    *) die "Invalid RunCommand '${RUN_COMMAND}' (argument 14): must be 1 or 0." ;;
esac

if [ -n "$INBOUND_DNAT_TARGET" ]; then
    echo "$INBOUND_DNAT_TARGET" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$' || die "Invalid InboundDNATTarget '${INBOUND_DNAT_TARGET}' (argument 15): must be an IPv4 address."
fi

# ── Password Handling ─────────────────────────────────────────────────────────
# Decode base64-encoded password (passed securely via protectedSettings)
if [ -n "$OPN_PASSWORD_B64" ]; then
    OPN_PASSWORD=$(echo "$OPN_PASSWORD_B64" | b64decode -r 2>/dev/null || echo "$OPN_PASSWORD_B64" | base64 -d 2>/dev/null || echo "opnsense")
else
    OPN_PASSWORD="opnsense"
fi

# Default bcrypt hash for "opnsense" — the value baked into the config XML templates
DEFAULT_HASH='$2b$10$YRVoF4SgskIsrXOvOQjGieB9XqHPRra9R7d80B3BZdbY/j21TwBfS'

# Generate a bcrypt ($2b$, cost 10) hash of the plaintext password.
# Prints ONLY the hash on stdout (callers capture it with $(...)) and returns
# non-zero on failure; diagnostics go to stderr.
# Uses Python's crypt module when present (removed in Python 3.13), otherwise
# calls FreeBSD libc crypt(3) through ctypes. The salt is built explicitly
# because crypt.mksalt(METHOD_BLOWFISH, rounds=N) requires N to be a power of 2.
generate_bcrypt_hash() {
    PYTHON_BIN=$(command -v python3 2>/dev/null || command -v python 2>/dev/null || echo "")
    if [ -z "$PYTHON_BIN" ]; then
        log "WARNING: No Python interpreter found; cannot hash password." >&2
        return 1
    fi
    "$PYTHON_BIN" - "$1" <<'PYEOF'
import random, sys, warnings
pw = sys.argv[1]
chars = "./ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
salt = "$2b$10$" + "".join(random.SystemRandom().choice(chars) for _ in range(22))
h = None
try:
    warnings.simplefilter("ignore")
    import crypt
    h = crypt.crypt(pw, salt)
except Exception:
    h = None
if not h or not h.startswith("$2b$10$"):
    try:
        import ctypes, ctypes.util
        lib = ctypes.CDLL(ctypes.util.find_library("crypt") or "libcrypt.so")
        lib.crypt.restype = ctypes.c_char_p
        lib.crypt.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
        r = lib.crypt(pw.encode(), salt.encode())
        h = r.decode() if r else None
    except Exception:
        h = None
if not h or not h.startswith("$2b$10$") or len(h) != 60:
    sys.exit(1)
print(h)
PYEOF
}

# XML-escape a string for safe insertion into XML elements
xml_escape() {
    printf '%s\n' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'
}

# Escape a string for use as the replacement part of a sed s|||  command
sed_replacement_escape() {
    printf '%s\n' "$1" | sed -e 's/[\\&|]/\\&/g'
}

# Replace the default bcrypt hash in config.xml with the user-specified password hash
replace_password_hash() {
    _config_file="$1"
    _new_hash="$2"
    if [ "$_new_hash" = "$DEFAULT_HASH" ]; then
        log "Using default OPNsense password (no replacement needed)."
        return
    fi
    # bcrypt hashes only contain [./A-Za-z0-9$], so with '|' as the delimiter
    # neither side needs escaping ('$' mid-pattern is literal in BRE).
    sed -i "" "s|${DEFAULT_HASH}|${_new_hash}|g" "$_config_file"
    if grep -qF "$_new_hash" "$_config_file"; then
        log "OPNsense admin password hash updated in ${_config_file}."
    else
        log "ERROR: failed to update admin password hash in ${_config_file}."
    fi
}

# Replace the HA sync plaintext password (Primary only). It must equal the
# Secondary's root password, so only call this when the hash was applied too.
replace_ha_sync_password() {
    _config_file="$1"
    _raw_password="$2"
    if [ "$_raw_password" = "opnsense" ]; then
        return
    fi
    _repl=$(sed_replacement_escape "$(xml_escape "$_raw_password")")
    sed -i "" "s|<password>opnsense</password>|<password>${_repl}</password>|" "$_config_file"
    log "HA sync password updated in ${_config_file}."
}

# Generate the password hash once (reused for all config operations).
# On failure, fall back to the default password everywhere so the root
# password and the HA sync password stay consistent between Primary/Secondary.
OPN_HASH="$DEFAULT_HASH"
if [ "$OPN_PASSWORD" != "opnsense" ]; then
    log "Generating bcrypt hash for custom OPNsense password..."
    if _h=$(generate_bcrypt_hash "$OPN_PASSWORD"); then
        OPN_HASH="$_h"
    else
        log "WARNING: bcrypt hash generation failed. Falling back to the DEFAULT password 'opnsense' - change it after first login!"
        OPN_PASSWORD="opnsense"
    fi
fi

# Fail if any placeholder was left unreplaced in a config template
check_placeholders() {
    if grep -qE 'yyy\.yyy|zzz\.zzz|www\.www|xxx\.xxx|lll\.lll|rrr\.rrr|ddd\.ddd' "$1"; then
        die "Unreplaced placeholder left in $1."
    fi
}

# Active-Active: keep the example inbound DNAT + LAN SNAT (placeholder ddd = target)
# when a target was given, otherwise delete the INBOUND-DNAT-EXAMPLE blocks.
apply_inbound_dnat() {
    if [ -n "$INBOUND_DNAT_TARGET" ]; then
        sed -i "" "s/ddd\.ddd\.ddd\.ddd/${INBOUND_DNAT_TARGET}/g" "$1"
        log "Inbound DNAT example: external LB TCP 3389 -> ${INBOUND_DNAT_TARGET}:3389 (tagged INBOUND_DNAT: SNAT to the LAN address)."
    else
        sed -i "" '/INBOUND-DNAT-EXAMPLE-BEGIN/,/INBOUND-DNAT-EXAMPLE-END/d' "$1"
    fi
}

# ── Apply OPNsense Configuration XML ─────────────────────────────────────────
log "Configuring OPNsense role: ${ROLE}"
log "Config templates from: ${OPN_CONFIG_URI}"

if [ "$ROLE" = "Primary" ]; then
    [ -n "$ELB_VIP" ] && [ -n "$SECONDARY_IP" ] || die "Primary requires ELBVip and SecondaryIP."
    fetch_or_die "${OPN_CONFIG_URI}config-active-active-primary.xml"
    sed -i "" "s/yyy.yyy.yyy.yyy/${TRUSTED_GW}/" config-active-active-primary.xml
    sed -i "" "s_zzz.zzz.zzz.zzz_${WINDOWS_VM_SUBNET}_" config-active-active-primary.xml
    sed -i "" "s/www.www.www.www/${ELB_VIP}/" config-active-active-primary.xml
    sed -i "" "s/xxx.xxx.xxx.xxx/${SECONDARY_IP}/" config-active-active-primary.xml
    sed -i "" "s/<hostname>OPNsense<\/hostname>/<hostname>OPNsense-Primary<\/hostname>/" config-active-active-primary.xml
    replace_password_hash config-active-active-primary.xml "$OPN_HASH"
    replace_ha_sync_password config-active-active-primary.xml "$OPN_PASSWORD"
    apply_inbound_dnat config-active-active-primary.xml
    check_placeholders config-active-active-primary.xml
    cp config-active-active-primary.xml /usr/local/etc/config.xml || die "Failed to install config.xml"

elif [ "$ROLE" = "Secondary" ]; then
    [ -n "$ELB_VIP" ] || die "Secondary requires ELBVip."
    fetch_or_die "${OPN_CONFIG_URI}config-active-active-secondary.xml"
    sed -i "" "s/yyy.yyy.yyy.yyy/${TRUSTED_GW}/" config-active-active-secondary.xml
    sed -i "" "s_zzz.zzz.zzz.zzz_${WINDOWS_VM_SUBNET}_" config-active-active-secondary.xml
    sed -i "" "s/www.www.www.www/${ELB_VIP}/" config-active-active-secondary.xml
    sed -i "" "s/<hostname>OPNsense<\/hostname>/<hostname>OPNsense-Secondary<\/hostname>/" config-active-active-secondary.xml
    replace_password_hash config-active-active-secondary.xml "$OPN_HASH"
    apply_inbound_dnat config-active-active-secondary.xml
    check_placeholders config-active-active-secondary.xml
    cp config-active-active-secondary.xml /usr/local/etc/config.xml || die "Failed to install config.xml"

elif [ "$ROLE" = "VMSS" ]; then
    # Scale-set instance: the Secondary config, which has no per-VM values (DHCP
    # interfaces, no HA sync), with this instance's computer name as hostname.
    # No CARP/pfsync/XMLRPC: the internal LB and the inbound DNAT + LAN SNAT keep
    # flows symmetric, and opnazure-configsync.sh keeps the configs in step.
    [ -n "$ELB_VIP" ] || die "VMSS requires ELBVip."
    VMSS_XML=config-active-active-secondary.xml
    fetch_or_die "${OPN_CONFIG_URI}${VMSS_XML}"
    sed -i "" "s/yyy.yyy.yyy.yyy/${TRUSTED_GW}/" "$VMSS_XML"
    sed -i "" "s_zzz.zzz.zzz.zzz_${WINDOWS_VM_SUBNET}_" "$VMSS_XML"
    sed -i "" "s/www.www.www.www/${ELB_VIP}/" "$VMSS_XML"
    sed -i "" "s/<hostname>OPNsense<\/hostname>/<hostname>$(hostname -s)<\/hostname>/" "$VMSS_XML"
    replace_password_hash "$VMSS_XML" "$OPN_HASH"
    apply_inbound_dnat "$VMSS_XML"
    check_placeholders "$VMSS_XML"
    cp "$VMSS_XML" /usr/local/etc/config.xml || die "Failed to install config.xml"
    # A new instance of a running scale set boots with the shared config, so it
    # never takes traffic with the template's rules: when the blob already holds
    # a config (every deployment after the first instance's first sync), use it.
    if [ -n "$CONFIG_SYNC_URL" ]; then
        _blob="${CONFIG_SYNC_URL%%\?*}/config.xml?${CONFIG_SYNC_URL#*\?}"
        if fetch -q -T 60 -o shared-config.xml "$_blob" 2>/dev/null \
            && grep -q '<opnsense>' shared-config.xml && grep -q '</opnsense>' shared-config.xml; then
            awk -v h="$(hostname -s)" '
                !done && /<hostname>/ { sub(/<hostname>[^<]*<\/hostname>/, "<hostname>" h "</hostname>"); done = 1 }
                { print }
            ' shared-config.xml > /usr/local/etc/config.xml || die "Failed to install the shared config."
            log "Using the scale set's shared config from the config sync blob."
            USING_SHARED_CONFIG=1
        else
            log "No shared config in the config sync blob yet: using the template; config sync seeds or pulls it after boot."
        fi
        rm -f shared-config.xml
    fi

elif [ "$ROLE" = "TwoNics" ]; then
    fetch_or_die "${OPN_CONFIG_URI}config.xml"
    sed -i "" "s/yyy.yyy.yyy.yyy/${TRUSTED_GW}/" config.xml
    sed -i "" "s_zzz.zzz.zzz.zzz_${WINDOWS_VM_SUBNET}_" config.xml
    replace_password_hash config.xml "$OPN_HASH"
    check_placeholders config.xml
    cp config.xml /usr/local/etc/config.xml || die "Failed to install config.xml"

elif [ "$ROLE" = "GLB-Primary" ] || [ "$ROLE" = "GLB-Secondary" ]; then
    # Gateway Load Balancer NVA. Placeholders: yyy = trusted gateway (LAN_GW),
    # lll = local VXLAN endpoint, rrr = GLB frontend (VXLAN remote),
    # xxx = HA sync peer (GLB-Primary only).
    if [ "$ROLE" = "GLB-Primary" ]; then
        echo "$SECONDARY_IP" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$' || die "GLB-Primary requires SecondaryIP."
        GLB_XML=glb-config-active-active-primary.xml
        GLB_HOST=OPNsense-Primary
    else
        GLB_XML=glb-config-active-active-secondary.xml
        GLB_HOST=OPNsense-Secondary
    fi
    log "GLB: local ${LOCAL_IP}, GLB frontend ${GLB_IP}, gateway ${TRUSTED_GW}, peer ${SECONDARY_IP:-none}"
    fetch_or_die "${OPN_CONFIG_URI}${GLB_XML}"
    sed -i "" \
        -e "s/yyy\.yyy\.yyy\.yyy/${TRUSTED_GW}/g" \
        -e "s/lll\.lll\.lll\.lll/${LOCAL_IP}/g" \
        -e "s/rrr\.rrr\.rrr\.rrr/${GLB_IP}/g" \
        -e "s/<hostname>OPNsense<\/hostname>/<hostname>${GLB_HOST}<\/hostname>/" \
        "$GLB_XML"
    replace_password_hash "$GLB_XML" "$OPN_HASH"
    if [ "$ROLE" = "GLB-Primary" ]; then
        sed -i "" "s/xxx\.xxx\.xxx\.xxx/${SECONDARY_IP}/g" "$GLB_XML"
        replace_ha_sync_password "$GLB_XML" "$OPN_PASSWORD"
    fi
    if [ "$GLB_TESTAPP" = "1" ]; then
        log "GLB: keeping the test app firewall rules (TCP 80 in on glbext, any in on glbint)."
    else
        sed -i "" '/GLB-TESTAPP-RULES-BEGIN/,/GLB-TESTAPP-RULES-END/d' "$GLB_XML"
        log "GLB: no test app, removed its firewall rules (default deny)."
    fi
    check_placeholders "$GLB_XML"
    cp "$GLB_XML" /usr/local/etc/config.xml || die "Failed to install config.xml"
fi

# ── OPNsense Bootstrap ────────────────────────────────────────────────────────
log "Downloading OPNsense bootstrap script..."
fetch_or_die "$BOOTSTRAP_URL"
verify_sha256 opnsense-bootstrap.sh.in "$BOOTSTRAP_SHA256"

log "Enabling root SSH login..."
sed -i "" 's/#PermitRootLogin no/PermitRootLogin yes/' /etc/ssh/sshd_config

# Patch bootstrap:
#   - Disable set -e because pkg commands (unlock -a, delete -fa) return non-zero
#   - Delay reboot by 1 minute so the rest of this script can finish
log "Patching bootstrap script..."
sed -i "" "s/set -e/#set -e/g" opnsense-bootstrap.sh.in
sed -i "" "s/reboot/shutdown -r +1/g" opnsense-bootstrap.sh.in

log "Running OPNsense bootstrap (version: ${OPN_VERSION})..."
sh ./opnsense-bootstrap.sh.in -y -r "$OPN_VERSION"
# The bootstrap's exit code is unreliable (set -e is patched out), so check the
# result: it refuses e.g. a series built on a different FreeBSD major version.
[ -x /usr/local/sbin/opnsense-version ] || die "OPNsense bootstrap failed (is ${OPN_VERSION} built on this FreeBSD major version?)."
log "Installed: $(/usr/local/sbin/opnsense-version)"

# ── Azure WALinuxAgent ────────────────────────────────────────────────────────
log "Installing WALinuxAgent v${WA_LINUX_VERSION}..."
fetch_or_die "https://github.com/Azure/WALinuxAgent/archive/refs/tags/v${WA_LINUX_VERSION}.tar.gz"
WA_SHA256=$(walinux_sha256 "$WA_LINUX_VERSION")
if [ -n "$WA_SHA256" ]; then
    verify_sha256 "v${WA_LINUX_VERSION}.tar.gz" "$WA_SHA256"
else
    log "WARNING: no pinned checksum for WALinuxAgent ${WA_LINUX_VERSION}; installing it unverified."
fi
tar -xzf "v${WA_LINUX_VERSION}.tar.gz" || die "Failed to extract WALinuxAgent."
# The bootstrap removed every FreeBSD package and OPNsense does not ship
# setuptools, which setup.py needs: install it for OPNsense's python3
# (e.g. py313-setuptools). Without it nothing is installed and the VM agent
# never starts under OPNsense ("VM Agent is unresponsive").
# dmidecode: the agent reads the VM ID with it. Without it, after the reboot the
# agent decides the VM ID changed, clears its state and re-runs this Custom
# Script extension, which fails on OPNsense's Python 3.13 and stays
# "transitioning" forever, so every later VM operation (run-command,
# extension set) hangs in "Updating".
PY_FLAVOR=$(python3 -c 'import sys; print("py%d%d" % sys.version_info[:2])') || die "python3 not found after the bootstrap."
pkg install -y "${PY_FLAVOR}-setuptools" dmidecode || die "Failed to install ${PY_FLAVOR}-setuptools and dmidecode."
cd "WALinuxAgent-${WA_LINUX_VERSION}/" || die "WALinuxAgent source folder not found."
python3 setup.py install --register-service --lnx-distro=freebsd --force || die "WALinuxAgent install failed."
cd ..
[ -x /etc/rc.d/waagent ] && [ -f /etc/waagent.conf ] || die "WALinuxAgent rc script or waagent.conf missing after install."
# setup.py writes /etc/waagent.conf, but on FreeBSD the agent reads
# /usr/local/etc/waagent.conf (the image's package, removed by the bootstrap,
# provided it); without it the daemon exits at start ("Missing configuration").
mv /etc/waagent.conf /usr/local/etc/waagent.conf || die "Failed to move waagent.conf."
# setup.py does not enable the service on FreeBSD; the image's rc.conf does.
# Set it explicitly (OPNsense's rc.freebsd reads /etc/rc.conf at every boot).
sysrc waagent_enable=YES

# Create /usr/local/bin/python symlink pointing at the installed python3 binary.
# Detected dynamically so it remains correct if the python3 minor version changes.
log "Configuring python symlink for waagent..."
# Only match the interpreter (python3.13), not python3.13-config, which sorts last.
PYTHON3_BIN=$(ls /usr/local/bin/python3.* 2>/dev/null | grep -E '/python3\.[0-9]+$' | sort -V | tail -1)
if [ -n "$PYTHON3_BIN" ] && [ ! -e /usr/local/bin/python ]; then
    ln -s "$PYTHON3_BIN" /usr/local/bin/python
    log "Symlink created: /usr/local/bin/python -> ${PYTHON3_BIN}"
fi

sed -i "" 's/ResourceDisk.EnableSwap=y/ResourceDisk.EnableSwap=n/' /usr/local/etc/waagent.conf

# ── Azure Run Command (optional, EnableRunCommand / argument 14) ──────────────
# Run Command (az vm run-command) uses the RunCommandLinux extension, a Linux
# binary: enable FreeBSD's Linux ABI (rc.d/linux loads linux64, sets the ELF
# fallback brand and mounts linprocfs). Its bash shim also uses GNU
# 'date --utc --iso-8601=seconds' and 'readlink -f' on a file that does not
# exist yet, so wrappers first in the agent's PATH translate those.
if [ "$RUN_COMMAND" = "1" ]; then
    log "Enabling Linux binary compatibility for Run Command..."
    sysrc linux_enable=YES
    mkdir -p /usr/local/libexec/waagent-compat
    cat > /usr/local/libexec/waagent-compat/date <<'EOL'
#!/bin/sh
# GNU date compatibility for Linux extension scripts started by waagent
case "$*" in
    *--iso-8601=seconds*) exec /bin/date -u +%Y-%m-%dT%H:%M:%S+00:00 ;;
esac
exec /bin/date "$@"
EOL
    cat > /usr/local/libexec/waagent-compat/readlink <<'EOL'
#!/bin/sh
# GNU 'readlink -f': also resolves a path whose last component does not exist
if [ "$1" = "-f" ] && [ $# -eq 2 ]; then
    /bin/realpath "$2" 2>/dev/null && exit 0
    _d=$(/bin/realpath "$(dirname "$2")") || exit 1
    echo "${_d%/}/$(basename "$2")"
    exit 0
fi
exec /usr/bin/readlink "$@"
EOL
    chmod +x /usr/local/libexec/waagent-compat/date /usr/local/libexec/waagent-compat/readlink
    sysrc waagent_env="PATH=/usr/local/libexec/waagent-compat:/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/sbin:/usr/local/bin"
else
    log "Run Command support not requested (EnableRunCommand=false): skipping Linux binary compatibility."
fi

log "Installing waagent actions configuration..."
fetch_or_die "${OPN_SCRIPT_URI}actions_waagent.conf"
cp actions_waagent.conf /usr/local/opnsense/service/conf/actions.d

# ── Additional Packages ───────────────────────────────────────────────────────
# bash  : required for Azure Custom Script Extension
# os-frr: FRRouting for dynamic routing support
log "Installing additional packages (bash, os-frr)..."
pkg install -y bash
pkg install -y os-frr

# ── Azure Route Fix ───────────────────────────────────────────────────────────
# Delete the 168.63.129.16 host route that Azure injects at boot; OPNsense
# uses a static ARP entry instead (see below) so the route is not needed and
# can interfere with traffic.
log "Adding startup hook to remove spurious Azure route..."
cat > /usr/local/etc/rc.syshook.d/start/22-remoteroute <<'EOL'
#!/bin/sh
route delete 168.63.129.16
EOL
chmod +x /usr/local/etc/rc.syshook.d/start/22-remoteroute

# ── Azure Load Balancer Probe / Internal VIP ──────────────────────────────────
# OPNsense must respond to ARP requests for 168.63.129.16 so that:
#   1. Azure health probes from the load balancer reach the VM
#   2. Azure platform services (IMDS, waagent) remain reachable
log "Configuring static ARP entry for Azure Internal VIP (168.63.129.16)..."
{
    echo "# Azure Internal VIP - required for LB health probes and platform services"
    echo 'static_arp_pairs="azvip"'
    echo 'static_arp_azvip="168.63.129.16 12:34:56:78:9a:bc"'
} >> /etc/rc.conf

service static_arp start
echo 'service static_arp start' >> /usr/local/etc/rc.syshook.d/start/20-freebsd

# ── MANA (Microsoft Azure Network Adapter) ───────────────────────────────────
# With accelerated networking on MANA hosts (Intel v6 sizes; other sizes may be
# placed there), devmatch loads if_mana at boot. OPNsense's boot then reads every
# sysctl ("system sysctl gather") before the MANA ports are up, and the driver's
# aggregated TX counters (mana_sysctl_tx_stat_agg_u64) dereference queues that
# don't exist yet: kernel panic at every boot (FreeBSD 15.1, unfixed in main).
# Keep the driver unloaded: traffic stays on the synthetic hn interfaces, which
# Azure serves at near line rate on MANA hosts. Mellanox (mlx4/mlx5) is unaffected.
# Remove this line once the driver is fixed.
log "Blocking automatic loading of the MANA driver (if_mana)..."
sysrc devmatch_blocklist+=" if_mana"

# ── Gateway Load Balancer VXLAN data path (GLB roles only) ──────────────────
#   GLB --VXLAN VNI 800 / UDP 10800 (internal tunnel)--> vxlan0 (glbint) --+
#   GLB --VXLAN VNI 801 / UDP 10801 (external tunnel)--> vxlan1 (glbext) --+-- bridge0
# Both tunnels: local = LocalIP on hn1 (trusted NIC), remote = GLB frontend IP.
# OPNsense builds vxlan0/vxlan1 and bridge0 from config.xml; pf filters on the
# bridge members, so rules on glbint/glbext decide what passes (default deny).
# The VXLAN outer packet of a 1500-byte inner frame is 1550 bytes, so both NICs
# run at MTU 4000 and the vxlan/bridge interfaces at 1500. This hook sets the
# NIC MTU and re-asserts the tunnels at every boot, in case the vxlans were
# skipped because hn1 had no address yet when OPNsense configured them.
if [ "$ROLE" = "GLB-Primary" ] || [ "$ROLE" = "GLB-Secondary" ]; then
    log "Installing the GLB VXLAN boot hook..."
    cat > /usr/local/etc/rc.syshook.d/start/25-glb-vxlan <<EOL
#!/bin/sh
# NIC MTU 4000 on hn0 (untrusted) and hn1 (trusted). GLB VXLAN data path: vxlan0 (VNI 800/10800) + vxlan1 (VNI 801/10801)
# from ${LOCAL_IP} to GLB ${GLB_IP}, both bridged in bridge0 at MTU 1500.
ifconfig hn0 mtu 4000
ifconfig hn1 mtu 4000
for t in "0 800 10800" "1 801 10801"; do
    set -- \$t
    ifconfig vxlan\$1 >/dev/null 2>&1 || ifconfig vxlan create name vxlan\$1
    if ! ifconfig vxlan\$1 | grep -q "vxlan vni \$2 local ${LOCAL_IP}:\$3 remote ${GLB_IP}:\$3"; then
        ifconfig vxlan\$1 down
        ifconfig vxlan\$1 vxlanid \$2 vxlanlocal ${LOCAL_IP} vxlanremote ${GLB_IP} vxlanlocalport \$3 vxlanremoteport \$3
    fi
    ifconfig vxlan\$1 mtu 1500 up
done
ifconfig bridge0 >/dev/null 2>&1 || ifconfig bridge create name bridge0
for m in vxlan0 vxlan1; do
    ifconfig bridge0 | grep -q "member: \$m " || ifconfig bridge0 addm \$m
done
ifconfig bridge0 up
EOL
    chmod +x /usr/local/etc/rc.syshook.d/start/25-glb-vxlan
fi

# ── Scale-set config sync (VMSS role, ConfigSyncURL / argument 16) ───────────
# opnazure-configsync.sh runs as a daemon from a start hook: it seeds the blob
# from the first instance, pulls the shared config on every other one and
# uploads changes saved on any instance (see the script's header).
if [ "$ROLE" = "VMSS" ] && [ -n "$CONFIG_SYNC_URL" ]; then
    log "Installing the scale-set config sync..."
    fetch_or_die "${OPN_SCRIPT_URI}opnazure-configsync.sh"
    command -v curl >/dev/null 2>&1 || pkg install -y curl || die "Failed to install curl."
    mkdir -p /usr/local/opnazure /usr/local/etc/opnazure
    install -m 0755 opnazure-configsync.sh /usr/local/opnazure/configsync.sh
    ( umask 077; printf 'CONFIG_CONTAINER_URL="%s"\n' "$CONFIG_SYNC_URL" > /usr/local/etc/opnazure/configsync.conf )
    cat > /usr/local/etc/rc.syshook.d/start/90-opnazure-configsync <<'EOL'
#!/bin/sh
# Scale-set config sync (opnazure): log in /var/log/opnazure-configsync.log
daemon -r -P /var/run/opnazure-configsync.pid -o /var/log/opnazure-configsync.log \
    /bin/sh /usr/local/opnazure/configsync.sh loop
EOL
    chmod +x /usr/local/etc/rc.syshook.d/start/90-opnazure-configsync
fi

# ── WebGUI Certificate Renewal ────────────────────────────────────────────────
# One-time boot hook: renews the self-signed WebGUI certificate after OPNsense
# first boots, then removes itself so it does not run on subsequent reboots.
# Not for a scale-set instance that installed with the shared config: it keeps
# the shared certificate (a new one would differ from the blob, and config sync
# would reload the whole config at its first check to undo it).
if [ "${USING_SHARED_CONFIG:-0}" = 1 ]; then
    log "Keeping the shared config's WebGUI certificate."
else
    log "Setting up one-time WebGUI certificate renewal hook..."
    cat > /usr/local/etc/rc.syshook.d/start/94-restartwebgui <<'EOL'
#!/bin/sh
configctl webgui restart renew
rm /usr/local/etc/rc.syshook.d/start/94-restartwebgui
EOL
    chmod +x /usr/local/etc/rc.syshook.d/start/94-restartwebgui
fi

log "OPNsense provisioning complete. System will reboot in approximately 1 minute."
