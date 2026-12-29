FROM debian:bookworm-slim AS builder

ENV DEBIAN_FRONTEND=noninteractive
ENV OPAMROOT=/root/.opam
ENV OPAMYES=1

# Pinned upstream revisions. lite_node default branch is now mainnet.
ARG LITE_NODE_REPO=https://github.com/octra-labs/lite_node.git
ARG LITE_NODE_REF=ce9cef504b9a40c9aa81ffcd70894bdc893fc9d4
ARG WEBCLI_REPO=https://github.com/octra-labs/webcli.git
ARG WEBCLI_REF=8788a535dee2b717ce99fd54def45c2f137bb197
ARG RUST_TOOLCHAIN=1.88.0

# Install build prerequisites (including g++, clang, llvm, cmake, opam, leveldb)
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    git \
    build-essential \
    g++ \
    clang \
    llvm \
    lld \
    cmake \
    pkg-config \
    libgmp-dev \
    libsqlite3-dev \
    libev-dev \
    libssl-dev \
    libffi-dev \
    liblmdb-dev \
    libleveldb-dev \
    m4 \
    patch \
    unzip \
    curl \
    python3 \
    opam \
    && rm -rf /var/lib/apt/lists/*

# Upstream source builds now require Rust 1.88.0
RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain ${RUST_TOOLCHAIN}
ENV PATH="/root/.cargo/bin:${PATH}"

# Clone the current Octra lite node (mainnet)
WORKDIR /build/octra
RUN git clone --branch mainnet --single-branch "${LITE_NODE_REPO}" . \
    && git checkout --detach "${LITE_NODE_REF}" \
    && test "$(git rev-parse HEAD)" = "${LITE_NODE_REF}" \
    && (cd config && sha256sum -c network.env.sha256)

# Initialize OPAM, install OCaml 4.14.2 and locked project dependencies
RUN opam init --disable-sandboxing --bare -a -y \
    && opam switch create ocaml-system 4.14.2 \
    && (opam install -y . --deps-only --locked || (opam pin add -y lmdb 1.1.1 && opam install -y . --deps-only))

# Build MCL cryptography library
WORKDIR /build/octra/mcl
RUN mkdir -p obj lib \
    && make -j$(nproc) MCL_FP_BIT=256 MCL_FR_BIT=256 lib/libmcl.a

# Build Octra node binaries. Current sources require the patched Irmin/Index
# libraries installed by controls/lib/gc_build.py.
WORKDIR /build/octra
RUN eval $(opam env) \
    && python3 controls/lib/gc_build.py -- \
        dune build --root "$PWD" --profile release \
        bin/octra_node.exe \
        bin/octra_pvac_worker.exe \
        bin/octra_state_sync_client.exe \
        bin/octra_state_sync_manifest.exe \
        bin/bft_control_tx.exe \
        bin/vote_floor.exe \
        bin/check_store.exe \
        bin/proof_points.img \
    && test -f _build/default/bin/proof_points.img

# Copy patch script for webcli
COPY patch_webcli.py /build/patch_webcli.py

# Clone and build Octra Wallet (webcli)
WORKDIR /build/webcli
RUN git clone --branch main --single-branch "${WEBCLI_REPO}" . \
    && git checkout --detach "${WEBCLI_REF}" \
    && test "$(git rev-parse HEAD)" = "${WEBCLI_REF}" \
    && python3 /build/patch_webcli.py main.cpp \
    && OCTRA_SKIP_AUTOSETUP=1 make -j$(nproc)

# ==============================================================================
# Runtime Stage
# ==============================================================================
FROM debian:bookworm-slim AS runtime

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    libgmp10 \
    libsqlite3-0 \
    libev4 \
    libssl3 \
    liblmdb0 \
    libleveldb1d \
    curl \
    python3 \
    procps \
    util-linux \
    iproute2 \
    && rm -rf /var/lib/apt/lists/*

# Create dedicated operator user and directories.
# Official mainnet join tools refuse to run as root.
RUN useradd -m -u 1000 -s /bin/bash octra \
    && mkdir -p /opt/octra/bin /opt/octra/bin/pvac/build /opt/octra/config /opt/octra/mainnet \
        /var/lib/octra/wallet /opt/octra/dashboard /opt/octra/static \
    && chown -R octra:octra /opt/octra /var/lib/octra

WORKDIR /opt/octra

# Keep the built mainnet checkout so snapshot join tools can find _build and controls.
COPY --from=builder /build/octra /opt/octra/mainnet
COPY --from=builder /build/octra/_build/default/bin/*.exe /opt/octra/bin/
COPY --from=builder /build/octra/_build/default/bin/proof_points.img /opt/octra/bin/proof_points.img
COPY --from=builder /build/octra/config /opt/octra/config/
COPY --from=builder /build/octra/controls /opt/octra/controls/
COPY --from=builder /build/octra/nodes.config /opt/octra/nodes.config

# Copy webcli wallet binary, pvac library and static web assets
COPY --from=builder /build/webcli/octra_wallet /opt/octra/bin/octra_wallet
COPY --from=builder /build/webcli/pvac/build/libpvac.so /opt/octra/bin/pvac/build/libpvac.so
COPY --from=builder /build/webcli/pvac/build/libpvac.so /usr/lib/libpvac.so
COPY --from=builder /build/webcli/static/ /opt/octra/static/

# Copy dashboard and entrypoint
COPY entrypoint.sh /opt/octra/entrypoint.sh
COPY dashboard /opt/octra/dashboard/

RUN chmod +x /opt/octra/entrypoint.sh /opt/octra/bin/*.exe /opt/octra/bin/octra_wallet \
    && chmod +x /opt/octra/mainnet/controls/*.sh \
    && chown -R octra:octra /opt/octra /var/lib/octra \
    && chmod -R go-w /opt/octra/mainnet

EXPOSE 8080 9000 19000

VOLUME ["/var/lib/octra"]

ENTRYPOINT ["/opt/octra/entrypoint.sh"]
