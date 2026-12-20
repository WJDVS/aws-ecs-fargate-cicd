# aws-ecs-fargate-cicd frontend image (multi-stage build)

# ---------- Stage 1: build the React app with Node ----------
FROM node:24.22.3-alpine AS build
WORKDIR /app

# Dependency files first, so this layer is cached between builds.
COPY package.json package-lock.json ./
# Full install (including Vite, a dev dependency) because we need to build.
RUN npm ci

# Source code, then the production build. Output goes to /app/dist.
COPY index.html vite.config.js ./
COPY src ./src
RUN npm run build

# ---------- Stage 2: serve the built files with nginx ----------
# Only this stage ends up in the final image: no Node, no source, no node_modules.
# 1.30.9: 1.30.7 had 7 MEDIUM CVEs. The base image pins the nginx package,
# so the daily "apk upgrade" below cannot update it: raise this tag instead.
FROM nginx:1.30.9-alpine

# Apply the latest Alpine security patches (e.g. openssl, zlib, libxml2,
# libxslt) on top of the pinned base image. Every pushed image is scanned.
# APK_REFRESH changes once a day (Jenkins passes the UTC date), so this layer
# is rebuilt daily instead of being reused from Docker's cache.
ARG APK_REFRESH=local
RUN echo "Alpine package refresh: ${APK_REFRESH}" && apk upgrade --no-cache

# Our server config replaces nginx's default site.
COPY nginx.conf /etc/nginx/conf.d/default.conf

# Empty folder for optional extra location blocks. Nothing is in it inside
# the image; docker compose mounts a local-only /api proxy file here.
RUN mkdir -p /etc/nginx/api-proxy.d

# The static files produced by Stage 1.
COPY --from=build /app/dist /usr/share/nginx/html

# nginx listens on port 80 (matches the ECS task definition and target group).
EXPOSE 80
# The base image already starts nginx in the foreground and stops it
# gracefully, so no CMD is needed here.