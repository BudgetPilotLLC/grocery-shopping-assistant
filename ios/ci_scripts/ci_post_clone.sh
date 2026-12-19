#!/bin/sh
set -eu
umask 077
cd "$(dirname "$0")/.."
if [ "${CI_BRANCH:-}" != codex/pantrycents-production ] || [ -n "${CI_PULL_REQUEST_NUMBER:-}" ]; then
    echo "Choose the PantryCents production branch without a pull request trigger." >&2
    exit 1
fi
test -s ../data/catalog.csv
test -s ../data/grocery-list.txt
test -s PantryCents.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
python3 -B - <<'PY'
import os, re, sys
sys.path.insert(0, "Tools")
from check_archive import check_key
key = os.environ.get("PANTRYCENTS_SUPABASE_ANON_KEY", "")
if not re.fullmatch(r"[A-Za-z0-9_.-]{32,1024}", key):
    sys.exit("Set the public PantryCents client key in the workflow environment.")
check_key(key, "lrrzzznsdgclfdmdrsxp")
with open("Config/LocalAuth.xcconfig", "x") as output:
    output.write("PANTRYCENTS_SUPABASE_ANON_KEY = " + key + "\n")
print("PantryCents client configuration ready.")
PY
