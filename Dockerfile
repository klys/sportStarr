# syntax=docker/dockerfile:1

########################
# Stage 1: UI (Node 10)
########################
# Build the legacy Gulp 3 UI on Node 10 to avoid "primordials" errors.
FROM node:10-buster AS ui
ARG REPO_URL=https://github.com/Maveth/Sportstarr.git
ARG REF=develop

# Debian Buster is EOL → switch APT sources to the archive and disable Valid-Until checks.
RUN sed -i 's|deb.debian.org|archive.debian.org|g' /etc/apt/sources.list \
 && sed -i 's|security.debian.org|archive.debian.org|g' /etc/apt/sources.list \
 && printf 'Acquire::Check-Valid-Until "false";\n' > /etc/apt/apt.conf.d/99no-check-valid-until

RUN apt-get update && apt-get install -y --no-install-recommends git ca-certificates \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /src
RUN git clone --depth=1 --recursive --branch "$REF" "$REPO_URL" . \
 && git submodule update --init --recursive

# Install Node deps and build UI
RUN npm ci || npm install \
 && npx gulp build


#################################
# Stage 2: Build (Mono/MSBuild) #
#################################
FROM mono:6.12 AS build
WORKDIR /src

# Debian Buster is EOL in this image too → archive mirrors
RUN sed -i 's|deb.debian.org|archive.debian.org|g' /etc/apt/sources.list \
 && sed -i 's|security.debian.org|archive.debian.org|g' /etc/apt/sources.list \
 && printf 'Acquire::Check-Valid-Until "false";\n' > /etc/apt/apt.conf.d/99no-check-valid-until

# Tools needed for packaging script / restore
RUN apt-get update && apt-get install -y --no-install-recommends \
      nuget ca-certificates bash \
 && rm -rf /var/lib/apt/lists/*

COPY --from=ui /src /src

# Fix common casing issue; build via repo script if present, else msbuild.
RUN find . -type f -name "*.csproj" -print0 | xargs -0 sed -i 's/System\.configuration/System.Configuration/g'
RUN set -eux; \
    if [ -f ./build.sh ]; then \
      chmod +x ./build.sh; \
      ./build.sh || echo "build.sh failed, will fallback to msbuild"; \
    fi; \
    if [ ! -d ./_output ]; then \
      SLN=""; \
      if   [ -f NzbDrone.sln ];      then SLN="NzbDrone.sln"; \
      elif [ -f Sonarr.sln ];        then SLN="Sonarr.sln"; \
      elif [ -f src/NzbDrone.sln ];  then SLN="src/NzbDrone.sln"; \
      elif [ -f src/Sonarr.sln ];    then SLN="src/Sonarr.sln"; \
      else echo "Could not find solution file" && ls -la && ls -la src || true; exit 1; fi; \
      nuget restore "$SLN"; \
      msbuild /p:Configuration=Release /m /verbosity:minimal "$SLN"; \
      mkdir -p _output; \
      LOC="$(find /src -type f -name NzbDrone.Console.exe | head -n1 || true)"; \
      [ -n "$LOC" ] || LOC="$(find /src -type f -name NzbDrone.exe | head -n1 || true)"; \
      [ -n "$LOC" ] || (echo "NzbDrone(.Console).exe not found after build" && exit 1); \
      cp -a "$(dirname "$LOC")/." _output/; \
    fi

# Stash packaged app
RUN mkdir -p /artifacts && cp -a _output/. /artifacts/


#########################
# Stage 3: Runtime Mono #
#########################
FROM mono:6.12-slim

# Debian Buster is EOL in this image too → archive mirrors
RUN sed -i 's|deb.debian.org|archive.debian.org|g' /etc/apt/sources.list \
 && sed -i 's|security.debian.org|archive.debian.org|g' /etc/apt/sources.list \
 && printf 'Acquire::Check-Valid-Until "false";\n' > /etc/apt/apt.conf.d/99no-check-valid-until

# Runtime libs + virtual X server to satisfy WinForms when the Windows app host is used
RUN apt-get update && apt-get install -y --no-install-recommends \
      gosu \
      libmono-system-servicemodel4.0-cil \
      libmono-system-runtime-serialization4.0-cil \
      libmono-system-windows-forms4.0-cil \
      libgdiplus \
      fonts-dejavu \
      ca-certificates ca-certificates-mono \
      xvfb xauth procps \
 && rm -rf /var/lib/apt/lists/*

# App wiring
EXPOSE 8989
VOLUME ["/config", "/downloads", "/tv"]

# Non-root user
RUN useradd -u 1000 -m -d /home/sportstarr -s /bin/bash sportstarr

# Copy packaged app
WORKDIR /app
COPY --from=build /artifacts/ /app/

# Prefer Windows app host under a headless X server to avoid Console stdin issues
ENV MONO_THREADS_PER_CPU=50
RUN printf '%s\n' \
  '#!/bin/sh' \
  'set -e' \
  'mkdir -p /config' \
  'chown -R sportstarr:sportstarr /config' \
  'APP="/app/NzbDrone.exe"' \
  'if [ ! -f "$APP" ] && [ -f "/app/NzbDrone.Console.exe" ]; then' \
  '  # Fallback to console host if Windows app is absent' \
  '  exec gosu sportstarr mono /app/NzbDrone.Console.exe -nobrowser -data=/config' \
  'fi' \
  'if [ ! -f "$APP" ]; then echo "NzbDrone(.Console).exe not found under /app"; ls -R /app || true; exit 1; fi' \
  'echo "Starting (headless X): $APP"' \
  'exec gosu sportstarr xvfb-run -a -s "-screen 0 1024x768x24 -nolisten tcp -dpi 96" mono "$APP" -nobrowser -data=/config' \
  > /entrypoint.sh && chmod +x /entrypoint.sh

ENTRYPOINT ["/entrypoint.sh"]
