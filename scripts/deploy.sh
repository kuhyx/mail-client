#!/bin/bash

# ============================================================================
# Install mail-client for real on this PC (app, command line, launcher entry)
# and on the phone, then check that both start.
#
#   scripts/deploy.sh [pc|phone]      both when nothing is given
#
# Builds the checkout in MAIL_CLIENT_REPO (default ~/src/mail-client); the
# deploy line in CLAUDE.md pulls it first. Idempotent. Accounts live in the
# keyring and the Android keystore and are never touched: nothing here
# uninstalls or clears data. Exits non-zero unless every check passes.
# ============================================================================

set -euo pipefail

readonly REPO="${MAIL_CLIENT_REPO:-$HOME/src/mail-client}"
readonly PKG="com.kuhy.mail_client"
readonly SERIAL="${ADB_SERIAL:-23181JEGR08034}"
readonly DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
readonly APP_DIR="$DATA/mail-client"
readonly BIN_DIR="$HOME/.local/bin"
readonly CHECK_SECS=6
readonly SHARED_KEY="${SHARED_KEY_PROPS:-$HOME/.android/release/key.properties}"
export PHONE_LEASE_OWNER="${PHONE_LEASE_OWNER:-deploy:mail-client}"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/sdk/foss-android-sdk}"

die() {
    echo "deploy: $1" >&2
    exit 1
}

build_pc() {
    flutter build linux --release
    dart build cli -t bin/mail.dart -o build/cli
}

install_pc() {
    local size
    mkdir -p "$APP_DIR" "$BIN_DIR" "$DATA/applications"
    # rsync replaces files by renaming, so a running app keeps its old ones.
    rsync -a --delete build/linux/x64/release/bundle/ "$APP_DIR/app/"
    rsync -a --delete build/cli/bundle/ "$APP_DIR/cli/"
    ln -sfn "$APP_DIR/cli/bin/mail" "$BIN_DIR/mail-client"
    for size in 16 24 32 48 64 128 256 512; do
        install -Dm644 "linux/icons/$size/mail-client.png" \
            "$DATA/icons/hicolor/${size}x${size}/apps/mail-client.png"
    done
    sed "s|@APP@|$APP_DIR/app/mail_client|" linux/mail-client.desktop \
        >"$DATA/applications/mail-client.desktop"
    desktop-file-validate "$DATA/applications/mail-client.desktop"
}

# An empty keyring profile and a screen of its own: the check neither shows
# up on the desktop nor opens a real mailbox.
check_pc() {
    local code=0
    MAIL_CLIENT_PROFILE=deploy-check "$BIN_DIR/mail-client" accounts >/dev/null \
        || die "the command line does not start"
    MAIL_CLIENT_PROFILE=deploy-check GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1 \
        xvfb-run -a timeout "$CHECK_SECS" "$APP_DIR/app/mail_client" \
        >/dev/null 2>&1 || code=$?
    # 124: still running when the time was up.
    [[ $code -eq 124 ]] || die "the app stopped by itself (exit $code)"
    echo "deploy: PC runs $(git rev-parse --short HEAD)"
}

deploy_phone() {
    local stage
    adb -s "$SERIAL" get-state >/dev/null 2>&1 || die "phone $SERIAL is not connected"
    if [[ ! -e android/key.properties ]]; then
        [[ -f $SHARED_KEY ]] || die "no signing key at $SHARED_KEY"
        ln -s "$SHARED_KEY" android/key.properties
    fi
    # Stages, because each one has to end within phone_deploy's 60 s.
    for stage in prep kernel aot dart kotlin assemble install; do
        ADB_SERIAL="$SERIAL" bash "$HOME/.claude/scripts/phone_deploy.sh" \
            "$REPO" --release --stage "$stage"
    done
    [[ -n "$(adb -s "$SERIAL" shell pidof "$PKG" | tr -d '\r' || true)" ]] \
        || die "$PKG is not running on the phone"
    echo "deploy: phone runs $(git rev-parse --short HEAD)"
}

main() {
    local target="${1:-all}"
    [[ $target =~ ^(all|pc|phone)$ ]] || die "usage: deploy.sh [pc|phone]"
    cd "$REPO"
    if [[ $target != phone ]]; then
        build_pc
        install_pc
        check_pc
    fi
    if [[ $target != pc ]]; then deploy_phone; fi
}

main "$@"
