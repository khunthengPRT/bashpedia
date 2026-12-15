FROM rust:alpine AS build
WORKDIR /src
COPY Cargo.* ./
COPY src src
COPY data data
RUN cargo test --locked && cargo build --release --locked

FROM scratch AS dist
COPY --from=build /src/target/release/bashpedia /
COPY bashpedia.bash install.sh selftest.sh data/commands.tsv /

FROM debian:trixie-slim
ENV LANG=C.UTF-8
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    gawk procps htop docker-cli ufw iproute2 net-tools iputils-ping iperf3 sudo tmux \
    systemd openssh-client curl git ca-certificates xz-utils && rm -rf /var/lib/apt/lists/*
COPY --from=dist / /opt/bashpedia/
RUN sh /opt/bashpedia/install.sh
CMD ["bash"]
