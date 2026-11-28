#!/usr/bin/env bash
# Start the backend (native, so the flood model can use the Apple Silicon GPU via MLX) and the
# frontend dev server, whose /api requests are proxied to the backend. Ctrl+C stops both.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BACKEND_PORT="${BACKEND_PORT:-8000}"
FRONTEND_PORT="${FRONTEND_PORT:-5173}"
# 127.0.0.1 works for http://localhost and http://127.0.0.1 in every browser (Vite's default "localhost"
# may bind to IPv6 ::1 only). FRONTEND_HOST=0.0.0.0 makes it reachable from other devices in the network.
FRONTEND_HOST="${FRONTEND_HOST:-127.0.0.1}"
PY="${PY:-$ROOT/.venv/bin/python}"
BACKEND_DIR="${BACKEND_DIR:-$ROOT/backend}"      # another checkout of flood-backend, e.g. your working copy

[[ -x "$PY" ]] || { echo "no Python venv at $PY - run 'make setup' first" >&2; exit 1; }
[[ -f "$BACKEND_DIR/flood_backend/app.py" ]] || { echo "no flood-backend checkout at $BACKEND_DIR" >&2; exit 1; }
if [[ -n "${MODEL_DIR:-}" ]]; then                  # another checkout of flood-modeling: its packages come first
  [[ -d "$MODEL_DIR/src/flood_modeling" ]] || { echo "no flood-modeling checkout at $MODEL_DIR" >&2; exit 1; }
  export PYTHONPATH="$MODEL_DIR/src${PYTHONPATH:+:$PYTHONPATH}"
  echo "flood model from $MODEL_DIR"
  if [[ -d "$MODEL_DIR/handover/flood_data/flood_data" ]]; then   # flood_data as developed there (e.g. fetch_roads)
    export PYTHONPATH="$MODEL_DIR/handover/flood_data:$PYTHONPATH"
    echo "flood_data from $MODEL_DIR/handover/flood_data"
  fi
fi
[[ -d "$ROOT/frontend/node_modules" ]] || { echo "frontend packages missing - run 'make setup-frontend'" >&2; exit 1; }

trap 'kill 0' EXIT INT TERM

echo "backend  -> http://localhost:$BACKEND_PORT  (API docs: /docs)  from $BACKEND_DIR"
(cd "$BACKEND_DIR" && "$PY" -m uvicorn flood_backend.app:app --port "$BACKEND_PORT") &

echo "frontend -> http://localhost:$FRONTEND_PORT  (bound to $FRONTEND_HOST)"
(cd "$ROOT/frontend" && FLOOD_API_URL="http://127.0.0.1:$BACKEND_PORT" \
   npx vite --config ../config/vite.dev.config.mjs --host "$FRONTEND_HOST" --port "$FRONTEND_PORT" --strictPort) &

wait
