# libsqlite3 — Lua/LuaJIT binding test container.
#
# Builds the Linux shared library, runs the full CTest suite (tests +
# examples), installs LuaJIT and then runs the Lua canonical example against
# the produced bin/x64-Linux/shared/Release/libsqlite3.so.
# The image is removed after the run (see docker/build.cmd), keeping disk
# usage flat.
#
# LuaJIT's FFI parses C declarations, so no binding-side toolchain is needed:
# bindings/lua/libsqlite.lua holds the real signature of all 34 symbols,
# sqlite_core_param_t's union included.

FROM debian:bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential cmake \
         python3 ca-certificates luajit \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY . .

# 1. library + suites (release, shared)
RUN cmake -S src/sqlite -B build -DCMAKE_BUILD_TYPE=Release \
    && cmake --build build --parallel \
    && ctest --test-dir build --output-on-failure

# 2. the FFI module must exist in this interpreter: the binding is LuaJIT-only
RUN luajit -e 'assert(require("ffi"), "no FFI: this is PUC Lua, not LuaJIT")'

# 3. Lua canonical example; the exit code survives the echo so docker run
#    reports a failure correctly
CMD ["sh", "-c", "LIB=$(find /src/bin -name 'libsqlite3.so' | head -1); \
echo \"so at: $LIB\"; ls -la $LIB; \
cd /src/bindings/lua && luajit example_full.lua $LIB; \
rc=$?; echo LUA_EXIT=$rc; exit $rc"]