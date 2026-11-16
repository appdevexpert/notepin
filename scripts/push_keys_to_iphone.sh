#!/bin/zsh
# Hand the NotePin key bundle to the iOS app over the Xcode device link (USB or Wi-Fi).
# The file lands in the app's private container (not visible in Files), and the app moves it
# into the Keychain and deletes it the next time it opens.
#
#   scripts/push_keys_to_iphone.sh [device-name-or-udid]
set -euo pipefail
cd "$(dirname "$0")/.."

BUNDLE=com.appeneure.notepinsync
KEYS=secrets/notepin-keys.json
[[ -f $KEYS ]] || { echo "missing $KEYS: run .venv/bin/python scripts/export_keys.py first"; exit 1; }

DEVICE=${1:-$(xcrun devicectl list devices 2>/dev/null | awk '/physical/ && /iPhone/ && /(available|connected)/' \
  | grep -oE '[0-9A-F]{8}-[0-9A-F]{16}' | head -1)}
[[ -n $DEVICE ]] || { echo "no available iPhone: unlock it and keep it on the same Wi-Fi as this Mac"; exit 1; }

echo "copying keys to $BUNDLE on $DEVICE …"
xcrun devicectl device copy to --device "$DEVICE" \
  --domain-type appDataContainer --domain-identifier "$BUNDLE" \
  --source "$KEYS" --destination Documents/notepin-keys.json >/dev/null

echo "relaunching the app so it picks them up …"
xcrun devicectl device process launch --device "$DEVICE" --terminate-existing "$BUNDLE" >/dev/null
echo "done: the app shows 'Keys received from Mac' and the file is already deleted on the phone."
