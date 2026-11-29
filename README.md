# flood-run

Umbrella repository for the CASSINI hackathon flood project: draw a rectangle on a map, and the system fetches
terrain, river and land cover for it from European open data, simulates the flood on the GPU and returns the
flooded area as GeoJSON.

The four parts keep living in their own repositories. This repository only ties them together:
it pins one commit of each as a **git submodule** and adds a single setup, a single start command, Docker files
and the overview below.

| Folder | Repository | What it is | Built with |
|---|---|---|---|
| [`frontend/`](frontend) | [Rivision-Cassini/Frontend](https://github.com/Rivision-Cassini/Frontend) | web map: draw the area, show the flood | Vite, Leaflet, georaster |
| [`backend/`](backend) | [Rivision-Cassini/flood-backend](https://github.com/Rivision-Cassini/flood-backend) | HTTP API: jobs, emulator maps, result files | FastAPI, uvicorn |
| [`flood-modeling/`](flood-modeling) | [Rivision-Cassini/flood-modeling](https://github.com/Rivision-Cassini/flood-modeling) | 2D flood model (local inertial) + ML emulator, prepared Ahr data | numpy, MLX (Apple GPU), numba |
| [`data-acquisition/`](data-acquisition) | [Rivision-Cassini/Data-Aquisition](https://github.com/Rivision-Cassini/Data-Aquisition) | stand-alone pipeline: DGM1 tiles (RLP) → 10 m DEM, CLMS land cover → Manning n raster | geopandas, rasterio, sentinelhub |

> The backend fetches its data for a rectangle with the `flood_data` package, which currently lives in
> `flood-modeling/handover/flood_data` (DGM1 or Copernicus GLO-30, OSM river and roads, ESA WorldCover).
> `data-acquisition/` is a separate script pipeline (see its README): it turns a polygon into a 10 m DGM1 terrain
> model and a Manning roughness raster from Copernicus CLMS (needs Copernicus Data Space credentials in
> `data-acquisition/API/Python_CLMS.txt`). It is not wired into the backend yet. If `data-acquisition/` ever ships a
> `pyproject.toml`, `make setup` and the Docker image install it as `flood_data` instead.

## Architecture

```
 ┌───────────────┐  POST /api/simulations {bbox, inflow}   ┌──────────────────────┐
 │   frontend    │ ──────────────────────────────────────► │      backend         │
 │ (Leaflet map) │ ◄────────────────────────────────────── │  FastAPI, job queue  │
 └───────────────┘  GET /api/simulations/{id}  → status,   └──────────┬───────────┘
        ▲           progress, frames, extent_url (GeoJSON)            │ 1. acquire(bbox)
        │                                                             ▼
        │                                              ┌──────────────────────────────┐
        │                                              │ data acquisition (flood_data)│
        │                                              │ DGM1 (RLP) or Copernicus     │
        │                                              │ GLO-30, OSM river, ESA       │
        │                                              │ WorldCover → rasters         │
        │                                              └──────────────┬───────────────┘
        │                                                             │ 2. scenario
        │                                                             ▼
        │                                              ┌──────────────────────────────┐
        └──────── GeoJSON flood extent, PNG frames ─── │ flood model (flood_modeling) │
                                                       │ GPU simulation, ~2 min (Ahr) │
                                                       └──────────────────────────────┘
```

1. The user draws a rectangle in the **frontend**, which sends it with an inflow hydrograph to the **backend**.
2. The backend validates the request (HTTP 422 on errors) and queues a job (one at a time, so the GPU is not
   shared).
3. **Data acquisition** fetches the river course (OpenStreetMap), terrain (DGM1 1 m inside Rhineland-Palatinate,
   otherwise Copernicus GLO-30) and land cover (ESA WorldCover, converted into Manning roughness), all cached.
4. The **flood model** runs the 2D simulation on the Apple Silicon GPU (MLX), or on the CPU elsewhere.
5. The backend exports PNG frames and the maximum flood extent as GeoJSON polygons. The frontend polls the job
   and draws them.
6. For evacuation routes, the frontend asks **openrouteservice** for a route that avoids the flood polygons.

Prepared regions (`ahr`, `floodplain_test`) skip step 3. The **emulator** gives an instant map for them
(about 1 ms, for sliders).

## Setup

Requirements: git, Python ≥ 3.10 (3.14 tested), Node.js ≥ 20 (22 tested). Optional: Docker.

```bash
git clone --recurse-submodules <flood-run URL>   # or: git clone … && make init
cd flood-run
make setup
```

`make setup` creates **one** virtual environment `.venv` and installs the three Python packages in editable mode:
`flood-modeling[dev]`, `flood_data` and `backend[test]`. MLX (GPU) is installed only on Apple Silicon, because an
environment marker in `flood-modeling/pyproject.toml` restricts it. The frontend gets its own `node_modules` via npm.
Change the Python interpreter with `make setup PYTHON=python3.14`, or set defaults in `.env` (see `.env.example`).

## Run the demo

```bash
make dev
```

- Backend: <http://localhost:8000> (interactive API docs at `/docs`)
- Frontend: <http://localhost:5173>. Vite forwards `/api` to the backend
  ([`config/vite.dev.config.mjs`](config/vite.dev.config.mjs) wraps the frontend's own Vite config, so the
  frontend repo needs no knowledge of the backend address).

Ctrl+C stops both. `make backend` and `make frontend` start one part each.

To try a backend that is not pushed yet, point flood-run at your working copy (the venv stays the same):

```bash
make dev BACKEND_DIR=~/PycharmProjects/flood-backend
# backend and flood model from your working copies:
make dev BACKEND_DIR=~/PycharmProjects/flood-backend MODEL_DIR=~/PycharmProjects/flood-modeling
```

### Routing (openrouteservice)

The frontend routes around flooded areas with [openrouteservice](https://openrouteservice.org) (ORS). It sends
the flood polygons as `avoid_polygons` to `/ors/v2/directions/{driving-car|foot-walking}`. ORS runs in Docker
(image `openrouteservice/openrouteservice:v10.1.1`) and needs an OpenStreetMap extract once:

```bash
make ors-data   # Geofabrik extract of Rhineland-Palatinate (~250 MB) -> ors-docker/files/
make ors        # ORS on :8080; the first start builds the routing graphs (several minutes), later starts reuse them
```

Use another region with `make ors-data ORS_PBF=hessen-latest.osm.pbf` and the same `ORS_PBF` for the other targets
(or put it in `.env`). Delete `ors-docker/graphs` after changing the extract, so the graphs are rebuilt. Without
ORS the map and the simulations still work; only route calculation fails.

Flood polygons follow whole valleys, so `compose.yaml` raises the ORS limits for avoid polygons from 20 km extent /
200 km² to 100 km / 2000 km² (`ors.endpoints.routing.maximum_avoid_polygon_*`); with the defaults, the Ahr flood
extent is rejected with error 2003. Start or destination inside a polygon are moved to the nearest dry road.

### Docker

The flood model uses the GPU through Apple's Metal (MLX). Docker on macOS runs Linux in a VM **without Metal
access**, so a containerised backend computes on the CPU and is much slower. Therefore:

| Command | Frontend | Backend | Routing (ORS) | Use for |
|---|---|---|---|---|
| `make dev` (+ `make ors`) | Vite, :5173 | native, GPU, :8000 | Docker, :8080 | development, the live demo on a Mac |
| `make docker-up` | nginx, :3000 | native on the host (`make backend`) | Docker, :8080 | production frontend build against the fast backend |
| `make docker-cpu` | nginx, :3000 | container, CPU, :8000 | Docker, :8080 | machines without Apple Silicon, hosting |

`make docker-down` stops the containers. nginx forwards `/api` to `BACKEND_URL` (default
`http://host.docker.internal:8000`) and `/ors` to `ORS_URL` (default: the `ors` container). The backend image
leaves out generated results and the raw DGM1 tiles. The ORS data (`ors-docker/`) stays outside git.

## Hosting on a server (Nginx Proxy Manager)

`compose.server.yaml` runs the whole demo on a Linux server behind [Nginx Proxy Manager](https://nginxproxymanager.com)
(NPM), e.g. at `https://rivision.comae.dev`. No ports are published: only the frontend joins NPM's Docker network,
and its nginx passes `/api` to the backend and `/ors` to openrouteservice inside the stack.

```
Internet ──https──► NPM ──http──► rivision-frontend:80 ──/api──► backend:8000  (CPU, emulator + simulation)
                     (TLS)         (nginx + built UI)   ──/ors──► ors:8082      (routing, Rhineland-Palatinate)
```

A server has no Apple GPU, so the backend computes on the CPU: the emulator (Ahr valley, live sliders) answers in
about a second, a full simulation takes several minutes. The timeouts are raised accordingly (`SYNC_TIMEOUT_S` 900 s
in the backend, `API_TIMEOUT` 960 s in the frontend's nginx). Memory: about 4 GB for openrouteservice, 1–2 GB for
the backend.

**1. DNS:** an `A` record `rivision.comae.dev` → the server's IP (or a wildcard `*.comae.dev`).

**2. Code and data on the server** (the repositories are private: log in first, e.g. `gh auth login`, so the
submodules can be cloned over HTTPS):

```bash
git clone --recurse-submodules https://github.com/Rivision-Cassini/flood-run.git
cd flood-run
make ors-data                                  # OSM extract for routing (~280 MB, once)
docker network ls                              # find NPM's network, e.g. npm_default
echo "PROXY_NETWORK=npm_default" > .env        # put the name from the line above here
make server-up                                 # builds the images and starts frontend, backend, ors
```

The first start of openrouteservice builds its routing graphs (about 5 minutes, `make server-logs`); routing works
after that, the rest right away.

**3. Proxy host in NPM** (Hosts → Proxy Hosts → Add Proxy Host):

| Tab | Setting |
|---|---|
| Details | Domain `rivision.comae.dev`, scheme `http`, forward hostname `rivision-frontend`, port `80`, *Block Common Exploits* on |
| SSL | *Request a new SSL Certificate* (Let's Encrypt), *Force SSL*, *HTTP/2 Support* |
| Advanced | `proxy_read_timeout 960s;` and `proxy_send_timeout 960s;` (simulations wait for their result) |

The API has no login of its own. For a closed demo add an *Access List* (user and password) to the proxy host.

**Updates:** `make server-update` pulls flood-run and the pinned parts and rebuilds. Only pushed and pinned commits
reach the server, so push the parts and bump the submodules in flood-run first. `make server-down` stops the stack;
results and the download cache stay in Docker volumes.

If NPM does not run in Docker, publish the frontend on the host instead (`ports: ["127.0.0.1:3000:80"]` under
`frontend`) and forward NPM to `127.0.0.1:3000`.

## Tests

```bash
make test-backend   # API tests, offline, seconds
make test-model     # flood model test suite, about 5 minutes, runs with nice
make test           # both
```

## Working with the submodules

Each folder is a normal clone of its repository: commit and push there as usual. flood-run records which commit
of each part belongs together:

```bash
make status         # pinned commit and local changes per part
make update         # move every part to the newest commit on its main branch
git add frontend backend flood-modeling data-acquisition && git commit -m "Bump parts"
```

## API overview

Full reference: [`backend/README.md`](backend/README.md), the scenario format:
[`flood-modeling/docs/scenario_format.md`](flood-modeling/docs/scenario_format.md), example requests:
`flood-modeling/examples/frontend/`.

| Method | Path | Description |
|---|---|---|
| GET | `/api/health` | liveness |
| GET | `/api/regions` | prepared regions: availability, bounds, defaults, emulator ranges |
| POST | `/api/simulations` | start a job for a `region` or a `bbox` `[W, S, E, N]` (+ `inflow`, optional `river`, `modifications`, `simulation`, `polygons`), returns `{"id", "status", "url"}` (HTTP 202) |
| GET | `/api/simulations/{id}` | `status` (`queued`, `acquiring`, `running`, `done`, `failed`), `stage`, `progress`, `frames`, `bounds`, `extent_url`, `region_url` |
| GET | `/api/simulations/{id}/files/{path}` | result files: PNG frames, `ui/flood_extent.geojson`, GeoTIFFs |
| GET | `/api/emulator/{region}?q_peak=…&width_h=…` | instant maximum-depth map (prepared regions only) |
| GET | `/api/emulator/{region}/extent.geojson` | emulator flood extent as GeoJSON |

```bash
curl -X POST localhost:8000/api/simulations -H 'Content-Type: application/json' -d '{
  "bbox": [7.00, 50.50, 7.25, 50.57],
  "inflow": {"hydrograph": {"q_peak_m3s": 950, "q_base_m3s": 20, "t_peak_h": 8, "width_h": 3}},
  "river": {"name": "Ahr"}
}'
```

## Data sources and licences

| Data | Source | Licence |
|---|---|---|
| Terrain 1 m (Rhineland-Palatinate) | DGM1, © GeoBasis-DE / LVermGeoRP | [dl-de/by-2-0](https://www.govdata.de/dl-de/by-2-0) |
| Terrain 30 m (elsewhere) | Copernicus DEM GLO-30, © DLR e.V. / Airbus, provided under COPERNICUS by the European Union and ESA | Copernicus DEM licence (free, attribution) |
| Land cover | ESA WorldCover 10 m 2021, © ESA WorldCover project / Copernicus Sentinel data | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| Land cover → Manning roughness (data-acquisition) | Copernicus Land Monitoring Service (CLMS: grassland, crop types, tree cover density) via Copernicus Data Space | Copernicus licence (free, attribution) |
| River course, road network for routing | © OpenStreetMap contributors (extracts: Geofabrik) | [ODbL](https://opendatacommons.org/licenses/odbl/) |
| Observed flood extent (validation, Ahr 2021) | Copernicus Emergency Management Service, EMSR517 | Copernicus EMS terms (free, attribution) |
| Discharge / inflow | Copernicus EMS – European Flood Awareness System (EFAS) | Copernicus licence (free, attribution) |

Large inputs (raw DGM1 tiles, simulation results, training data, backend cache, ORS extract and graphs) are not stored in git. The
part repositories ignore them, and the backend downloads or rebuilds them on demand.
