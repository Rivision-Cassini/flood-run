# flood-run: one entry point for the four CASSINI flood repos (git submodules).
#   make init     clone/update the submodules
#   make setup    Python venv (model + data acquisition + backend) and frontend node_modules
#   make dev      backend (native, MLX GPU on Apple Silicon) on :8000 + frontend (Vite) on :5173
#   make test     backend API tests + flood model test suite
# Override on the command line, e.g. `make dev BACKEND_PORT=8001`, or put values in .env.

-include .env
export

PYTHON        ?= python3
VENV          ?= .venv
BACKEND_PORT  ?= 8000
FRONTEND_PORT ?= 5173
# 0.0.0.0 makes the frontend reachable from other devices in the network
FRONTEND_HOST ?= 127.0.0.1
PY            := $(abspath $(VENV))/bin/python
# Run the backend from another checkout (e.g. your working copy before pushing):
#   make dev BACKEND_DIR=~/PycharmProjects/flood-backend
# Python imports flood_backend from that folder (it is the working directory); the rest comes from the venv.
BACKEND_DIR   ?= backend
BACKEND_ABS   := $(abspath $(patsubst ~/%,$(HOME)/%,$(BACKEND_DIR)))
# Same for the flood model (its src/ goes first on PYTHONPATH):
#   make dev BACKEND_DIR=~/PycharmProjects/flood-backend MODEL_DIR=~/PycharmProjects/flood-modeling
MODEL_DIR     ?=
MODEL_ABS     := $(if $(MODEL_DIR),$(abspath $(patsubst ~/%,$(HOME)/%,$(MODEL_DIR))))

# flood_data (used by the backend) lives in flood-modeling/handover/flood_data; data-acquisition/ is a
# separate script pipeline. Should data-acquisition/ get a pyproject.toml, it is installed instead.
FLOOD_DATA_DIR := $(if $(wildcard data-acquisition/pyproject.toml),data-acquisition,flood-modeling/handover/flood_data)

.DEFAULT_GOAL := help
.PHONY: help init update status setup setup-python setup-frontend dev backend frontend \
        test test-backend test-model ors-data ors docker-up docker-cpu docker-down \
        server-up server-update server-logs server-down clean

help:  ## list the targets
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  make %-16s %s\n", $$1, $$2}'

# --- repositories ---------------------------------------------------------------------------------

init:  ## clone the four submodules at the commits pinned in flood-run
	git submodule update --init --recursive

update:  ## move every submodule to the newest commit of its main branch (then commit flood-run to pin it)
	git submodule update --remote --merge

status:  ## pinned commit and working-tree state of each submodule
	@git submodule status
	@git submodule foreach --quiet 'echo "--- $$sm_path"; git status -sb | head -5'

# --- installation ---------------------------------------------------------------------------------

setup: setup-python setup-frontend  ## everything: Python venv + frontend packages

setup-python: $(VENV)/bin/python  ## one venv for flood_modeling, flood_data and flood_backend
	$(PY) -m pip install --upgrade pip
	$(PY) -m pip install -e "flood-modeling[dev]"      # MLX is pulled in only on Apple Silicon (env marker)
	$(PY) -m pip install -e "$(FLOOD_DATA_DIR)"
	$(PY) -m pip install -e "backend[test]"

$(VENV)/bin/python:
	$(PYTHON) -m venv $(VENV)

setup-frontend:  ## npm install in frontend/ (falls back to a non-saving install if the lock file is stale)
	cd frontend && (npm ci || (echo "package-lock.json out of sync - installing without touching it"; npm install --no-save))

# --- running --------------------------------------------------------------------------------------

dev:  ## backend + frontend together (Ctrl+C stops both)
	BACKEND_PORT=$(BACKEND_PORT) FRONTEND_PORT=$(FRONTEND_PORT) FRONTEND_HOST=$(FRONTEND_HOST) PY=$(PY) BACKEND_DIR=$(BACKEND_ABS) MODEL_DIR=$(MODEL_ABS) ./scripts/dev.sh

backend:  ## only the backend (native, GPU if available)
	cd $(BACKEND_ABS) && $(PY) -m uvicorn flood_backend.app:app --port $(BACKEND_PORT)

frontend:  ## only the frontend dev server, /api proxied to the backend
	cd frontend && FLOOD_API_URL=http://127.0.0.1:$(BACKEND_PORT) npx vite --config ../config/vite.dev.config.mjs --host $(FRONTEND_HOST) --port $(FRONTEND_PORT)

# --- tests ----------------------------------------------------------------------------------------

test: test-backend test-model  ## all tests

test-backend:  ## backend API tests (offline, seconds)
	cd backend && $(PY) -m pytest -q

test-model:  ## flood model test suite (about 5 minutes, runs with nice)
	cd flood-modeling && nice -n 10 $(PY) tests/run_tests.py

# --- docker (no Metal GPU inside containers, see README) ------------------------------------------

ORS_PBF     ?= rheinland-pfalz-latest.osm.pbf
ORS_PBF_URL ?= https://download.geofabrik.de/europe/germany/$(ORS_PBF)

ors-data:  ## download the OSM extract for routing (Geofabrik, Rhineland-Palatinate ~250 MB, once)
	mkdir -p ors-docker/files
	curl -fL --progress-bar -o ors-docker/files/$(ORS_PBF).part "$(ORS_PBF_URL)" && mv ors-docker/files/$(ORS_PBF).part ors-docker/files/$(ORS_PBF)

ors:  ## only openrouteservice in Docker on :8080 (for `make dev`); first start builds graphs for minutes
	@test -f ors-docker/files/$(ORS_PBF) || { echo "no OSM extract - run 'make ors-data' first"; exit 1; }
	docker compose up -d ors

docker-up:  ## openrouteservice + frontend (:3000) in Docker, talking to the native backend on the host
	@test -f ors-docker/files/$(ORS_PBF) || { echo "no OSM extract - run 'make ors-data' first"; exit 1; }
	docker compose up --build frontend ors

docker-cpu:  ## openrouteservice + frontend + CPU backend, all in Docker (portable, slower simulations)
	@test -f ors-docker/files/$(ORS_PBF) || { echo "no OSM extract - run 'make ors-data' first"; exit 1; }
	BACKEND_URL=http://backend:8000 docker compose --profile cpu up --build

docker-down:  ## stop the containers
	docker compose --profile cpu down

# --- server (behind Nginx Proxy Manager, see README "Hosting on a server") -------------------------

SERVER_COMPOSE := docker compose -f compose.server.yaml

server-up:  ## build and start the server stack (frontend joins NPM's network PROXY_NETWORK)
	@test -f ors-docker/files/$(ORS_PBF) || { echo "no OSM extract - run 'make ors-data' first"; exit 1; }
	git submodule update --init --recursive
	$(SERVER_COMPOSE) up -d --build

server-update:  ## pull flood-run and the pinned parts, rebuild and restart
	git pull --ff-only
	git submodule update --init --recursive
	$(SERVER_COMPOSE) up -d --build

server-logs:  ## follow the logs of the server stack
	$(SERVER_COMPOSE) logs -f --tail 100

server-down:  ## stop the server stack (data volumes stay)
	$(SERVER_COMPOSE) down

clean:  ## remove the venv
	rm -rf $(VENV)
