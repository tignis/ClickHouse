# Fork server image: the official clickhouse-server image with our own binary
# swapped in. `clickhouse install` decompresses the self-extracting binary at build
# time and lays it out properly (overwriting the base image's binary), so there is no
# runtime self-extraction.
#
# Multi-arch: buildx sets TARGETARCH (amd64 / arm64) per platform, and we copy the
# matching binary. The build context must therefore contain BOTH:
#     docker/fork/clickhouse-amd64
#     docker/fork/clickhouse-arm64
# The arm64 RUN step executes the arm64 binary and runs under QEMU on an amd64 host.
#
#   docker buildx build -f docker/fork/Dockerfile \
#     --platform linux/amd64,linux/arm64 --build-arg BASE_TAG=26.11 \
#     -t <image>:<sha> --push docker/fork
#
# BASE_TAG should track the upstream version this fork is based on, so the inherited
# entrypoint and default configs match our binary.
ARG BASE_TAG=latest
FROM clickhouse/clickhouse-server:${BASE_TAG}

ARG TARGETARCH
COPY clickhouse-${TARGETARCH} /tmp/clickhouse
RUN /tmp/clickhouse install --user clickhouse --group clickhouse \
    && rm -f /tmp/clickhouse \
    && clickhouse-server --version
