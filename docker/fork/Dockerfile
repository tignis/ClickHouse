# Fork server image: the official clickhouse-server image with our own binary
# swapped in.
#
# Multi-arch: buildx sets TARGETARCH (amd64 / arm64) per platform, and we copy the
# matching binary. The build context must therefore contain BOTH:
#     docker/fork/clickhouse-amd64
#     docker/fork/clickhouse-arm64
# The arm64 extract stage executes the arm64 binary and runs under QEMU on an amd64 host.
#
#   docker buildx build -f docker/fork/Dockerfile \
#     --platform linux/amd64,linux/arm64 --build-arg BASE_TAG=26.11 \
#     -t <image>:<sha> --push docker/fork
#
# BASE_TAG should track the upstream version this fork is based on, so the inherited
# entrypoint and default configs match our binary.
ARG BASE_TAG=latest

# Stage 1: self-extract the binary at build time, so there is no runtime self-extraction.
# The first run of a self-extracting binary decompresses it in place and then execs it,
# so `--version` also checks that the decompressed binary starts.
FROM ubuntu:24.04 AS extract
ARG TARGETARCH
COPY clickhouse-${TARGETARCH} /tmp/clickhouse
RUN /tmp/clickhouse --version

# Stage 2: the image itself. COPY needs no shell, so this works on the scratch base too.
FROM clickhouse/clickhouse-server:${BASE_TAG}
COPY --from=extract --chmod=0755 /tmp/clickhouse /usr/bin/clickhouse
