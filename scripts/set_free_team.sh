#!/bin/sh
# Writes the Team ID of your free Personal Team into Config/Secrets.xcconfig,
# so the "WearIt Free" scheme can sign without a paid Apple Developer membership.
# Run from the repository folder after adding your Apple ID in
# Xcode > Settings > Accounts:   sh scripts/set_free_team.sh
set -e
cd "$(dirname "$0")/.."
SECRETS=Config/Secrets.xcconfig
[ -f "$SECRETS" ] || cp Config/Secrets.example.xcconfig "$SECRETS"

TEAM=$(defaults export com.apple.dt.Xcode - | /usr/bin/python3 -c '
import plistlib, sys
found = []
def walk(node):
    if isinstance(node, dict):
        free = node.get("isFreeProvisioningTeam")
        kind = str(node.get("teamType", ""))
        if node.get("teamID") and (free in (True, 1, "1") or "Personal" in kind):
            found.append(node["teamID"])
        for value in node.values():
            walk(value)
    elif isinstance(node, list):
        for value in node:
            walk(value)
walk(plistlib.loads(sys.stdin.buffer.read()))
print(found[0] if found else "")
')

if [ -z "$TEAM" ]; then
  echo "No Personal Team found. In Xcode open Settings > Accounts, add your Apple ID, then run this again."
  exit 1
fi

if grep -q '^WEARIT_FREE_TEAM' "$SECRETS"; then
  /usr/bin/sed -i '' "s/^WEARIT_FREE_TEAM.*/WEARIT_FREE_TEAM = $TEAM/" "$SECRETS"
else
  printf '\nWEARIT_FREE_TEAM = %s\n' "$TEAM" >> "$SECRETS"
fi
echo "Personal Team $TEAM saved in $SECRETS. Quit and reopen Xcode, then pick the \"WearIt Free\" scheme."
