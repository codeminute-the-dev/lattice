# syntax=docker/dockerfile:1
#
# All-in-one Lattice GPU miner: node, Tor, mining gateway, GPU miner and wallet
# in one container. Build from the repository root:
#
#   docker build -f miner/lattice-gemm/ada/docker/Dockerfile -t lattice-miner .
#   docker build -f miner/lattice-gemm/ada/docker/Dockerfile \
#       --build-arg TORCH_INDEX=cu126 -t lattice-miner:cu126 .   # Pascal, older drivers
#
# Run it as described in docs/docker-mining.md.

ARG CUDA_DEVEL=nvidia/cuda:12.8.1-devel-ubuntu24.04

# ===== Build everything that needs a compiler =====
FROM ${CUDA_DEVEL} AS build

ARG GO_VERSION=1.26.6
ARG TASK_VERSION=v3.46.4
ENV DEBIAN_FRONTEND=noninteractive \
    PATH=/root/.cargo/bin:/usr/local/go/bin:/root/.local/bin:${PATH} \
    CGO_ENABLED=1 \
    CGO_LDFLAGS_ALLOW=".*zk_pow_ffi.*"

RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential ca-certificates curl git pkg-config libssl-dev \
        python3.12 python3.12-dev python3.12-venv \
    && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain stable
RUN curl -fsSL "https://go.dev/dl/go${GO_VERSION}.linux-amd64.tar.gz" | tar -C /usr/local -xz
RUN sh -c "$(curl -fsSL https://taskfile.dev/install.sh)" -- -b /usr/local/bin ${TASK_VERSION}
RUN curl -fsSL https://astral.sh/uv/install.sh | sh

WORKDIR /src

# Rust and C libraries first: they change least and take longest.
COPY Taskfile.yml ./
COPY plonky2/ plonky2/
COPY lattice-blake3/ lattice-blake3/
COPY zk-pow/ zk-pow/
COPY xmss/ xmss/
RUN task build:zk-gobind build:libxmss

# Node and wallet binaries.
COPY go.mod go.sum ./
RUN go mod download
COPY node/ node/
COPY wallet/ wallet/
COPY spv/ spv/
COPY version/ version/
RUN task build:latticed build:latctl build:latwallet build:latwalletcli

# Python bindings for proof generation (embeds the circuit cache built above).
COPY py-lattice-mining/ py-lattice-mining/
RUN uv venv --python python3.12 /opt/wheelenv \
    && uv pip install --python /opt/wheelenv/bin/python "maturin>=1.7" \
    && cd py-lattice-mining \
    && /opt/wheelenv/bin/maturin build --release --out /wheels -i /opt/wheelenv/bin/python

# GPU kernels: Pascal through Blackwell, plus PTX so newer cards can JIT.
COPY miner/ miner/
RUN make -C miner/lattice-gemm/ada GENCODE="\
        -gencode arch=compute_61,code=sm_61 \
        -gencode arch=compute_75,code=sm_75 \
        -gencode arch=compute_80,code=sm_80 \
        -gencode arch=compute_86,code=sm_86 \
        -gencode arch=compute_89,code=sm_89 \
        -gencode arch=compute_120,code=sm_120 \
        -gencode arch=compute_120,code=compute_120"

# ===== Runtime =====
FROM ubuntu:24.04 AS runtime

# cu128 wheels need NVIDIA driver 570 or newer and cover Turing (RTX 20 /
# GTX 16) through Blackwell. Build with cu126 for Pascal (GTX 10) or older drivers.
ARG TORCH_INDEX=cu128
ENV DEBIAN_FRONTEND=noninteractive \
    PATH=/opt/venv/bin:/usr/local/bin:${PATH} \
    HOME=/data \
    PYTHONUNBUFFERED=1

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates python3.12 tor procps tini \
    && rm -rf /var/lib/apt/lists/*
COPY --from=build /root/.local/bin/uv /usr/local/bin/uv

RUN uv venv --python /usr/bin/python3.12 /opt/venv \
    && uv pip install --python /opt/venv/bin/python --no-cache \
        torch==2.11.0 --index-url "https://download.pytorch.org/whl/${TORCH_INDEX}" \
    && uv pip install --python /opt/venv/bin/python --no-cache \
        blake3 numpy aiohttp bitcoin-utils fastjsonschema prometheus-client \
        pybase64 "pydantic>=2.12.5" "pydantic-settings>=2.12.0" pyyaml loguru

COPY --from=build /wheels/ /tmp/wheels/
COPY --from=build /src/miner/miner-utils /tmp/pkgs/miner-utils
COPY --from=build /src/miner/miner-base /tmp/pkgs/miner-base
COPY --from=build /src/miner/lattice-gateway /tmp/pkgs/lattice-gateway
RUN uv pip install --python /opt/venv/bin/python --no-cache /tmp/wheels/py_lattice_mining-*.whl \
    && uv pip install --python /opt/venv/bin/python --no-cache --no-deps \
        /tmp/pkgs/miner-utils /tmp/pkgs/miner-base /tmp/pkgs/lattice-gateway \
    && rm -rf /tmp/wheels /tmp/pkgs

COPY --from=build /src/bin/latticed /src/bin/latctl /src/bin/latwallet /src/bin/latwalletcli /usr/local/bin/
COPY --from=build /src/miner/lattice-gemm/ada/liblattice_ada.so \
                  /src/miner/lattice-gemm/ada/lattice_ada.py \
                  /src/miner/lattice-gemm/ada/ada_miner.py \
                  /src/miner/lattice-gemm/ada/mine.py /opt/miner/
COPY miner/lattice-gemm/ada/docker/lattice.sh /usr/local/bin/lattice
RUN chmod 755 /usr/local/bin/lattice

VOLUME ["/data"]
# 44108: peer-to-peer. Publish it (-p 44108:44108) to let other nodes reach yours.
EXPOSE 44108
ENTRYPOINT ["/usr/bin/tini", "--", "lattice"]
CMD ["mine"]
