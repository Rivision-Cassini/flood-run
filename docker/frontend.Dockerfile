# Frontend: Vite production build served by nginx, which forwards /api to the backend
# (BACKEND_URL, default: the native backend on the Docker host).
FROM node:22-alpine AS build
WORKDIR /src
COPY frontend/package.json frontend/package-lock.json ./
RUN npm ci || npm install --no-save
COPY frontend/ ./
RUN npm run build

FROM nginx:1.27-alpine
ENV BACKEND_URL=http://host.docker.internal:8000 \
    ORS_URL=http://ors:8082 \
    API_TIMEOUT=300s
COPY docker/nginx.conf.template /etc/nginx/templates/default.conf.template
COPY --from=build /src/dist/ /usr/share/nginx/html/
EXPOSE 80
