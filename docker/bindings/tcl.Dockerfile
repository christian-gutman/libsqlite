# libsqlite3 — Tcl (critcl shim) binding test container.
#
# Builds the Linux shared library, runs the full CTest suite (tests +
# examples), installs critcl and then runs the Tcl canonical example against
# the produced bin/x64-Linux/shared/Release/libsqlite3.so.
# The image is removed after the run (see docker/build.cmd), keeping disk
# usage flat.
#
# Tcl has no FFI of its own: the only Debian-packaged way to reach a C library
# is critcl, which compiles a C shim into the interpreter on first use. That
# is the same shape as the R and PHP shims in this repository.

FROM debian:bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential cmake \
         python3 ca-certificates tcl8.6 critcl tcl-dev \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY . .

# 1. library + suites (release, shared)
RUN cmake -S src/sqlite -B build -DCMAKE_BUILD_TYPE=Release \
    && cmake --build build --parallel \
    && ctest --test-dir build --output-on-failure

# 2. Tcl canonical example; the exit code survives the echo so docker run
#    reports a failure correctly
CMD ["sh", "-c", "LIB=$(find /src/bin -name 'libsqlite3.so' | head -1); \
echo \"so at: $LIB\"; ls -la $LIB; \
cd /src/bindings/tcl && tclsh8.6 example_full.tcl $LIB; \
rc=$?; echo TCL_EXIT=$rc; exit $rc"]