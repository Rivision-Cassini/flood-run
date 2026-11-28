# Backend + flood model + data acquisition in one image. CPU only: Docker on macOS has no access to
# the Metal GPU, so MLX is not installed and the model runs with numpy/numba ("backend": "auto").
# Build context: the flood-run root (see compose.yaml).
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1
WORKDIR /app

COPY flood-modeling/ flood-modeling/
COPY data-acquisition/ data-acquisition/
COPY backend/ backend/

# flood_data: data-acquisition/ once it is a package there, else the copy inside flood-modeling/
RUN pip install -e "flood-modeling[fast,emulator]" \
 && if [ -f data-acquisition/pyproject.toml ]; then pip install -e data-acquisition; \
    else pip install -e flood-modeling/handover/flood_data; fi \
 && pip install -e backend

WORKDIR /app/backend
EXPOSE 8000
CMD ["uvicorn", "flood_backend.app:app", "--host", "0.0.0.0", "--port", "8000"]
