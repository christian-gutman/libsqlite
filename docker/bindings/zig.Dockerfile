# libsqlite3 — Zig binding test container.
#
# Builds the Linux shared library, runs the full CTest suite (tests +
# examples), installs Zig and then compiles and runs the Zig canonical
# example against the produced bin/x64-Linux/shared/Release/libsqlite3.so.
# The image is removed after the run (see docker/build.cmd), keeping disk
# usage flat.
#
# Zig's `extern struct` maps the C layout, union included, so
# bindings/zig needs no shim: the out-parameter of execute_scalar is read
# back as the same union the C code wrote.

FROM debian:bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential cmake \
         python3 ca-certificates curl xz-utils \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY . .

# 1. library + suites (release, shared)
RUN cmake -S src/sqlite -B build -DCMAKE_BUILD_TYPE=Release \
    && cmake --build build --parallel \
    && ctest --test-dir build --output-on-failure

# 2. Zig is not in bookworm; the tarball is 47 MB and is fetched once per
#    build, then discarded with the image
RUN curl -sSLo /tmp/zig.tar.xz \
      https://ziglang.org/download/0.13.0/zig-linux-x86_64-0.13.0.tar.xz \
    && mkdir -p /opt/zig \
    && tar -xJf /tmp/zig.tar.xz -C /opt/zig --strip-components=1 \
    && rm -f /tmp/zig.tar.xz \
    && /opt/zig/zig version

ENV PATH=/opt/zig:$PATH

# 3. Zig canonical example. The .so is passed through -L rather than copied,
#    so the binary links against exactly the library that was just built.
CMD ["sh", "-c", "LIB=$(find /src/bin -name 'libsqlite3.so' | head -1); \
echo \"so at: $LIB\"; ls -la $LIB; \
cd /src/bindings/zig && zig build-exe example_full.zig \
    -lc -L$(dirname $LIB) -lsqlite3 --cache-dir .zig-cache; \
rc=$?; if [ $rc -ne 0 ]; then echo ZIG_BUILD=$rc; exit $rc; fi; \
LD_LIBRARY_PATH=$(dirname $LIB) ./example_full; rc=$?; \
echo ZIG_EXIT=$rc; exit $rc"]