# libsqlite3 — Perl (FFI::Platypus) binding test container.
#
# Builds the Linux shared library, runs the full CTest suite (tests +
# examples), installs libffi-platypus-perl and then runs the Perl canonical
# example against the produced bin/x64-Linux/shared/Release/libsqlite3.so.
# The image is removed after the run (see docker/build.cmd), keeping disk
# usage flat.
#
# FFI::Platypus supports unions inside records, so bindings/perl needs no
# shim: the out-parameter of execute_scalar is the same struct the C code
# writes, read back through Platypus' own record accessors.

FROM debian:bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential cmake \
         python3 ca-certificates libffi-platypus-perl \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY . .

# 1. library + suites (release, shared)
RUN cmake -S src/sqlite -B build -DCMAKE_BUILD_TYPE=Release \
    && cmake --build build --parallel \
    && ctest --test-dir build --output-on-failure

# 2. Perl canonical example; the exit code survives the echo so docker run
#    reports a failure correctly
CMD ["sh", "-c", "LIB=$(find /src/bin -name 'libsqlite3.so' | head -1); \
echo \"so at: $LIB\"; ls -la $LIB; \
cd /src/bindings/perl && perl example_full.pl $LIB; \
rc=$?; echo PERL_EXIT=$rc; exit $rc"]