# Slim Forgejo runner image for Flutter -> Android (Sunmi) builds.
# Assumes amd64 nodes (Flutter's Linux SDK + Android build-tools are x64).
FROM ubuntu:noble

# ---- Pin everything; bump deliberately ----
# (Dockerfiles don't allow trailing comments, so notes go above each line.)
# Required, no default. Must be new enough to read server.connections from
# the config (otherwise it looks for a .runner file). Get the latest with:
#   curl -s https://data.forgejo.org/api/v1/repos/forgejo/runner/releases/latest | jq -r .tag_name
ARG RUNNER_VERSION=13.2.2
ARG FLUTTER_VERSION=3.47.9
# Only needed for JS actions (actions/checkout etc.)
ARG NODE_VERSION=24.11.1
# Build number from developer.android.com/studio#command-tools
ARG CMDLINE_TOOLS_BUILD=13114758
# Match compileSdk / build-tools your Gradle build actually uses
ARG ANDROID_API=36
ARG BUILD_TOOLS=36.0.0
# Uncomment (here and in step 3) if your plugins need the NDK
# ARG NDK_VERSION=27.0.12077973

ENV ANDROID_HOME=/opt/android-sdk \
    FLUTTER_HOME=/opt/flutter \
    JAVA_HOME=/usr/lib/jvm/java-21 \
    PUB_CACHE=/data/.pub-cache \
    GRADLE_USER_HOME=/data/.gradle \
    GRADLE_OPTS=-Dorg.gradle.daemon=false \
    FLUTTER_SUPPRESS_ANALYTICS=true \
    CI=true
ENV PATH=/opt/flutter/bin:/opt/node/bin:/opt/android-sdk/cmdline-tools/latest/bin:/opt/android-sdk/platform-tools:$PATH

# 1. One apt layer, no recommends, headless JDK from Ubuntu (no mise needed).
#    jq + openssl are for the Sunmi upload/sign steps in the workflow.
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates curl git unzip xz-utils jq openssl openjdk-21-jdk-headless \
    && ln -s /usr/lib/jvm/java-21-openjdk-amd64 /usr/lib/jvm/java-21 \
    && rm -rf /var/lib/apt/lists/*

# 2. Forgejo runner (pinned) + Node (tarball, no apt repo)
RUN test -n "$RUNNER_VERSION" || { echo "set --build-arg RUNNER_VERSION (without the leading v)"; exit 1; } \
    && curl -fsSLo /usr/local/bin/forgejo-runner \
        "https://code.forgejo.org/forgejo/runner/releases/download/v${RUNNER_VERSION}/forgejo-runner-${RUNNER_VERSION}-linux-amd64" \
    && chmod +x /usr/local/bin/forgejo-runner \
    && curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-x64.tar.xz" | tar -xJ -C /opt \
    && mv "/opt/node-v${NODE_VERSION}-linux-x64" /opt/node

# 3. Android SDK: only cmdline-tools + the exact pieces Gradle needs
RUN mkdir -p "$ANDROID_HOME/cmdline-tools" \
    && curl -fsSLo /tmp/clt.zip "https://dl.google.com/android/repository/commandlinetools-linux-${CMDLINE_TOOLS_BUILD}_latest.zip" \
    && unzip -q /tmp/clt.zip -d "$ANDROID_HOME/cmdline-tools" \
    && mv "$ANDROID_HOME/cmdline-tools/cmdline-tools" "$ANDROID_HOME/cmdline-tools/latest" \
    && rm /tmp/clt.zip \
    && yes | sdkmanager --licenses > /dev/null \
    && sdkmanager --install \
        "platform-tools" \
        "platforms;android-${ANDROID_API}" \
        "build-tools;${BUILD_TOOLS}" \
        # "ndk;${NDK_VERSION}" \
    && rm -rf "$ANDROID_HOME/.temp" /root/.android

# 4. Flutter from the release tarball (no git history to fetch)
RUN curl -fsSL "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
        | tar -xJ -C /opt \
    && git config --system --add safe.directory /opt/flutter

# 5. Unprivileged user owns the SDKs (so Gradle/Flutter can write if they must)
RUN groupadd -g 1001 runnergroup \
    && useradd -u 1001 -g runnergroup -s /bin/bash -m runneruser \
    && mkdir -p /data \
    && chown -R 1001:1001 /data /opt/flutter /opt/android-sdk

USER 1001
WORKDIR /data

# 6. Android-only Flutter artifacts
RUN flutter config --no-analytics --no-cli-animations \
        --no-enable-web --no-enable-linux-desktop --no-enable-macos-desktop \
        --no-enable-windows-desktop --no-enable-ios \
    && dart --disable-analytics \
    && flutter precache --android \
    && rm -rf /data/.pub-cache

ENTRYPOINT ["forgejo-runner", "daemon", "--config", "/config/runner-config.yml"]
