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
# $4 = Role              VM role: Primary | Secondary | TwoNics
# $5 = TrustedGateway    Trusted subnet gateway IP (first host, computed in Bicep with cidrHost)
# $6 = WindowsVMSubnet   Windows Management VM subnet prefix (for routing)
# $7 = ELBVip            External Load Balancer VIP (Primary only)
# $8 = SecondaryIP       Private IP of Secondary OPNsense server (Primary only)
# $9 = PasswordB64       Base64-encoded OPNsense admin password (optional, default: opnsense)

OPN_SCRIPT_URI="$1"
OPN_VERSION="$2"
WA_LINUX_VERSION="$3"
ROLE="$4"
TRUSTED_GW="${5:-}"
WINDOWS_VM_SUBNET="${6:-}"
ELB_VIP="${7:-}"
SECONDARY_IP="${8:-}"
OPN_PASSWORD_B64="${9:-}"

# ── Logging ───────────────────────────────────────────────────────────────────
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1"
}

# ── Input Validation ──────────────────────────────────────────────────────────
if [ -z "$OPN_SCRIPT_URI" ] || [ -z "$OPN_VERSION" ] || [ -z "$WA_LINUX_VERSION" ] || [ -z "$ROLE" ]; then
    echo "ERROR: Missing required parameters."
    echo "Usage: $0 <OPNScriptURI> <OpnVersion> <WALinuxVersion> <Primary|Secondary|TwoNics> <TrustedGateway> <WindowsVMSubnet> [ELBVip] [SecondaryIP] [PasswordB64]"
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
    *)
        echo "ERROR: Invalid role '${ROLE}'. Must be Primary, Secondary, or TwoNics."
        exit 1
        ;;
esac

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
    if grep -qE 'yyy\.yyy|zzz\.zzz|www\.www|xxx\.xxx' "$1"; then
        die "Unreplaced placeholder left in $1."
    fi
}

# ── Apply OPNsense Configuration XML ─────────────────────────────────────────
log "Configuring OPNsense role: ${ROLE}"

if [ "$ROLE" = "Primary" ]; then
    [ -n "$ELB_VIP" ] && [ -n "$SECONDARY_IP" ] || die "Primary requires ELBVip and SecondaryIP."
    fetch_or_die "${OPN_SCRIPT_URI}config-active-active-primary.xml"
    sed -i "" "s/yyy.yyy.yyy.yyy/${TRUSTED_GW}/" config-active-active-primary.xml
    sed -i "" "s_zzz.zzz.zzz.zzz_${WINDOWS_VM_SUBNET}_" config-active-active-primary.xml
    sed -i "" "s/www.www.www.www/${ELB_VIP}/" config-active-active-primary.xml
    sed -i "" "s/xxx.xxx.xxx.xxx/${SECONDARY_IP}/" config-active-active-primary.xml
    sed -i "" "s/<hostname>OPNsense<\/hostname>/<hostname>OPNsense-Primary<\/hostname>/" config-active-active-primary.xml
    replace_password_hash config-active-active-primary.xml "$OPN_HASH"
    replace_ha_sync_password config-active-active-primary.xml "$OPN_PASSWORD"
    check_placeholders config-active-active-primary.xml
    cp config-active-active-primary.xml /usr/local/etc/config.xml || die "Failed to install config.xml"

elif [ "$ROLE" = "Secondary" ]; then
    [ -n "$ELB_VIP" ] || die "Secondary requires ELBVip."
    fetch_or_die "${OPN_SCRIPT_URI}config-active-active-secondary.xml"
    sed -i "" "s/yyy.yyy.yyy.yyy/${TRUSTED_GW}/" config-active-active-secondary.xml
    sed -i "" "s_zzz.zzz.zzz.zzz_${WINDOWS_VM_SUBNET}_" config-active-active-secondary.xml
    sed -i "" "s/www.www.www.www/${ELB_VIP}/" config-active-active-secondary.xml
    sed -i "" "s/<hostname>OPNsense<\/hostname>/<hostname>OPNsense-Secondary<\/hostname>/" config-active-active-secondary.xml
    replace_password_hash config-active-active-secondary.xml "$OPN_HASH"
    check_placeholders config-active-active-secondary.xml
    cp config-active-active-secondary.xml /usr/local/etc/config.xml || die "Failed to install config.xml"

elif [ "$ROLE" = "TwoNics" ]; then
    fetch_or_die "${OPN_SCRIPT_URI}config.xml"
    sed -i "" "s/yyy.yyy.yyy.yyy/${TRUSTED_GW}/" config.xml
    sed -i "" "s_zzz.zzz.zzz.zzz_${WINDOWS_VM_SUBNET}_" config.xml
    replace_password_hash config.xml "$OPN_HASH"
    check_placeholders config.xml
    cp config.xml /usr/local/etc/config.xml || die "Failed to install config.xml"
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
cd "WALinuxAgent-${WA_LINUX_VERSION}/" || die "WALinuxAgent source folder not found."
python3 setup.py install --register-service --lnx-distro=freebsd --force
cd ..

# Create /usr/local/bin/python symlink pointing at the installed python3 binary.
# Detected dynamically so it remains correct if the python3 minor version changes.
log "Configuring python symlink for waagent..."
PYTHON3_BIN=$(ls /usr/local/bin/python3.* 2>/dev/null | grep -v '\.py$' | sort -V | tail -1)
if [ -n "$PYTHON3_BIN" ] && [ ! -e /usr/local/bin/python ]; then
    ln -s "$PYTHON3_BIN" /usr/local/bin/python
    log "Symlink created: /usr/local/bin/python -> ${PYTHON3_BIN}"
fi

sed -i "" 's/ResourceDisk.EnableSwap=y/ResourceDisk.EnableSwap=n/' /etc/waagent.conf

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

# ── WebGUI Certificate Renewal ────────────────────────────────────────────────
# One-time boot hook: renews the self-signed WebGUI certificate after OPNsense
# first boots, then removes itself so it does not run on subsequent reboots.
log "Setting up one-time WebGUI certificate renewal hook..."
cat > /usr/local/etc/rc.syshook.d/start/94-restartwebgui <<'EOL'
#!/bin/sh
configctl webgui restart renew
rm /usr/local/etc/rc.syshook.d/start/94-restartwebgui
EOL
chmod +x /usr/local/etc/rc.syshook.d/start/94-restartwebgui

log "OPNsense provisioning complete. System will reboot in approximately 1 minute."
