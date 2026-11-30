# libsqlite3 — D binding test container.
#
# Builds the Linux shared library, runs the full CTest suite (tests +
# examples), installs LDC and then compiles and runs the D canonical example
# against the produced bin/x64-Linux/shared/Release/libsqlite3.so.
# The image is removed after the run (see docker/build.cmd), keeping disk
# usage flat.
#
# D links C natively through extern(C): bindings/d/libsqlite.d declares the
# API rather than wrapping it, so the parameter struct and its union are the
# C ones and no shim is involved.

FROM debian:bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential cmake \
         python3 ca-certificates ldc \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY . .

# 1. library + suites (release, shared)
RUN cmake -S src/sqlite -B build -DCMAKE_BUILD_TYPE=Release \
    && cmake --build build --parallel \
    && ctest --test-dir build --output-on-failure

# 2. D canonical example. The .so is passed positionally rather than through
#    -lsqlite3 + -L, so the binary links against exactly the library that
#    was just built, wherever the build put it.
CMD ["sh", "-c", "LIB=$(find /src/bin -name 'libsqlite3.so' | head -1); \
echo \"so at: $LIB\"; ls -la $LIB; \
cd /src/bindings/d && ldc2 -release -of=example_full example_full.d libsqlite.d $LIB; \
rc=$?; if [ $rc -ne 0 ]; then echo D_BUILD=$rc; exit $rc; fi; \
LD_LIBRARY_PATH=$(dirname $LIB) ./example_full; rc=$?; \
echo D_EXIT=$rc; exit $rc"]