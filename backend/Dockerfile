# aws-ecs-fargate-cicd backend image
# Node.js 24 LTS on Alpine Linux (small). Pinned to an exact version so every
# build (laptop, Jenkins, GitHub Actions) starts from the same base.
FROM node:24.22.3-alpine

# Apply the latest Alpine security patches (e.g. openssl, zlib) on top of the
# pinned base image. Must run as root, so it comes before "USER node".
# Every pushed image is scanned in ECR to confirm the result.
# APK_REFRESH changes once a day (Jenkins passes the UTC date). Using it here
# makes Docker rebuild this layer daily instead of reusing it from its cache,
# so new Alpine security patches really arrive.
ARG APK_REFRESH=local
RUN echo "Alpine package refresh: ${APK_REFRESH}" && apk upgrade --no-cache

# Production mode: some libraries skip dev-only behaviour when this is set.
ENV NODE_ENV=production

# All following commands run inside /app in the image.
WORKDIR /app

# 1) Copy only the dependency files first. Docker caches each step (layer);
#    as long as these two files do not change, the npm ci layer is reused and
#    rebuilds after a code change take seconds.
COPY package.json package-lock.json ./

# 2) Install exact versions from package-lock.json, without dev dependencies,
#    then delete npm's download cache to keep the image small.
RUN npm ci --omit=dev && npm cache clean --force

# 3) Copy the application code last (it changes most often).
COPY server.js ./

# 4) Run as the unprivileged "node" user that the official image provides,
#    not as root.
USER node

# 5) The commit this image was built from, passed in at build time with
#    --build-arg APP_VERSION=<short git sha> (Jenkins does this on every build).
#    Without it, the version is "dev" (local development, docker compose).
#    Declared last, so a new value only changes this tiny layer and every
#    layer above stays cached.
ARG APP_VERSION=dev
ENV APP_VERSION=$APP_VERSION

# Documentation: the app listens on 8080 (matches the ECS task definition).
EXPOSE 8080

# Exec form (JSON array): node runs as process 1 and receives SIGTERM
# directly from "docker stop" and from ECS, so graceful shutdown works.
CMD ["node", "server.js"]