# libsqlite3 — Haskell (GHC FFI) binding test container.
#
# Builds the Linux shared library, runs the full CTest suite (tests +
# examples), installs GHC and then compiles and runs the Haskell canonical
# example against the produced bin/x64-Linux/shared/Release/libsqlite3.so.
# The image is removed after the run (see docker/build.cmd), keeping disk
# usage flat.
#
# GHC's FFI maps C declarations directly, union inside the parameter struct
# included, so bindings/haskell needs no shim: the out-parameter of
# execute_scalar is read back through the Storable instance of the same
# struct the C code writes.

FROM debian:bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential cmake \
         python3 ca-certificates ghc \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY . .

# 1. library + suites (release, shared)
RUN cmake -S src/sqlite -B build -DCMAKE_BUILD_TYPE=Release \
    && cmake --build build --parallel \
    && ctest --test-dir build --output-on-failure

# 2. Haskell canonical example. The .so is passed through -L rather than
#    copied into a system directory, and the build fails on any warning that
#    would also be an error in CI.
CMD ["sh", "-c", "LIB=$(find /src/bin -name 'libsqlite3.so' | head -1); \
echo \"so at: $LIB\"; ls -la $LIB; \
cd /src/bindings/haskell && \
ghc --make -O2 -Wall -Werror -outputdir .ghc -o examplefull \
    ExampleFull.hs LibSqlite.hs -L$(dirname $LIB) -lsqlite3; \
rc=$?; if [ $rc -ne 0 ]; then echo HASKELL_BUILD=$rc; exit $rc; fi; \
LD_LIBRARY_PATH=$(dirname $LIB) ./examplefull; rc=$?; \
echo HASKELL_EXIT=$rc; exit $rc"]