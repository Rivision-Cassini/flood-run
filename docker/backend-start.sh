#!/bin/sh
# Start the backend. With SYNC_TIMEOUT_S set (e.g. on a CPU server, where simulations take minutes), a copy of
# regions.json with that sync_timeout_s is written next to it and used instead - relative data paths stay valid.
set -e
cd /app/backend
if [ -n "$SYNC_TIMEOUT_S" ]; then
    python - <<'EOF'
import json, os
d = json.load(open("regions.json"))
d["sync_timeout_s"] = float(os.environ["SYNC_TIMEOUT_S"])
json.dump(d, open("regions.server.json", "w"), indent=1)
EOF
    export FLOOD_BACKEND_CONFIG=/app/backend/regions.server.json
    echo "sync_timeout_s = $SYNC_TIMEOUT_S (regions.server.json)"
fi
exec uvicorn flood_backend.app:app --host 0.0.0.0 --port 8000
