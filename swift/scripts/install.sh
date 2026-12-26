#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SWIFT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SOURCE_APP="$SWIFT_DIR/.build/staging/UsageWidget.app"
USER_APPLICATIONS="${HOME:?HOME is required}/Applications"
TARGET_APP="$USER_APPLICATIONS/UsageWidget.app"
LAUNCH=false

for argument in "$@"; do
    case "$argument" in
        -l|--launch|--run) LAUNCH=true ;;
        *) echo "Unknown option: $argument" >&2; exit 2 ;;
    esac
done

"$SCRIPT_DIR/build-app.sh"
mkdir -p "$USER_APPLICATIONS"

INCOMING_APP="$(mktemp -d "$USER_APPLICATIONS/.UsageWidget.installing.XXXXXX")"
cleanup() {
    if [[ "$INCOMING_APP" == "$USER_APPLICATIONS"/.UsageWidget.installing.* ]]; then
        rm -rf -- "$INCOMING_APP"
    fi
}
trap cleanup EXIT
ditto "$SOURCE_APP" "$INCOMING_APP"
codesign --verify --deep --strict --verbose=2 "$INCOMING_APP"

# Launch Services may route `open` to an already-running process with the same
# bundle identifier. Stop the old binary before replacing the bundle so the
# subsequent launch actually runs this build.
if /usr/bin/pgrep -x UsageWidget >/dev/null 2>&1; then
    echo "Stopping running UsageWidget before install"
    /usr/bin/pkill -TERM -x UsageWidget || true
    for _ in {1..40}; do
        /usr/bin/pgrep -x UsageWidget >/dev/null 2>&1 || break
        sleep 0.25
    done
    if /usr/bin/pgrep -x UsageWidget >/dev/null 2>&1; then
        echo "UsageWidget is still running; refusing to replace its bundle" >&2
        exit 1
    fi
fi

if [[ -e "$TARGET_APP" ]]; then
    BACKUP_APP="$USER_APPLICATIONS/UsageWidget.backup.$(date +%Y%m%d-%H%M%S).app"
    mv "$TARGET_APP" "$BACKUP_APP"
    echo "Previous installation preserved at $BACKUP_APP"
fi
mv "$INCOMING_APP" "$TARGET_APP"

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
"$LSREGISTER" -f "$TARGET_APP"

echo "Installed $TARGET_APP"
if $LAUNCH; then
    open "$TARGET_APP"
fi
