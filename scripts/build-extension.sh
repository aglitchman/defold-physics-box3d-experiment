#!/usr/bin/env bash
set -eo pipefail

project_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
defold_root=$(cd -- "${1:?Defold checkout required}" && pwd)
platform=${2:?Defold target platform required}
case "$platform" in
    x86_64-linux|wasm-web|x86_64-win32) ;;
    *) printf 'Unsupported target: %s\n' "$platform" >&2; exit 1 ;;
esac
export CMAKE_BUILD_PARALLEL_LEVEL=${CMAKE_BUILD_PARALLEL_LEVEL:-4}

case "${OSTYPE:-}" in
    msys*|cygwin*) python_command=python ;;
    *) python_command=python3 ;;
esac

cd "$defold_root"
base=$(git rev-parse HEAD)
test "$base" = 3811a14dfdff93c5527230f0287883ce212bc088
if git apply --check "$project_root/box3d.patch" 2>/dev/null; then
    git apply "$project_root/box3d.patch"
else
    git apply --reverse --check "$project_root/box3d.patch"
fi
cp "$project_root/box3d-c49bcc6.tar.gz" external/box3d/
original_path=$PATH
mkdir -p tmp
"$python_command" scripts/build.py save_env --save-env-path=tmp/box3d-build-env.sh
source tmp/box3d-build-env.sh
if [[ "$python_command" == python ]]; then
    export PATH="$original_path:$(/usr/bin/cygpath -up "$PATH")"
    # Protoc starts the batch plugin through cmd.exe. Use the selected Python
    # directly because native child processes may resolve a different PATH.
    "$python_command" - <<'PYTHON'
from pathlib import Path
import re
import sys

plugin = Path("engine/ddf/src/ddfc_cxx.bat")
source = plugin.read_text()
configured, count = re.subn(
    r'^.+(?= -S "%DDFC%" --cxx %\*)',
    lambda _: f'"{sys.executable}"',
    source,
    flags=re.MULTILINE,
)
if count != 1:
    raise SystemExit("Unable to configure the Windows DDF compiler launcher.")
if configured != source:
    plugin.write_text(configured)
PYTHON
else
    export PATH="$PATH:$original_path"
fi

if [[ "${BOX3D_SKIP_INSTALL_EXT:-0}" != 1 ]]; then
    "$python_command" -u scripts/build.py install_ext --platform="$platform" --disable-ccache
fi

build_box3d() {
    local build_dir=$1 wasm_simd=$2
    cmake -G Ninja -S external/box3d -B "$build_dir" \
        -DTARGET_PLATFORM="$platform" -DCMAKE_BUILD_TYPE=RelWithDebInfo \
        -DDEFOLD_BOX3D_WASM_SIMD="$wasm_simd"
    cmake --build "$build_dir"
}

box3d_build_dir="tmp/box3d-external/$platform"
build_box3d "$box3d_build_dir" OFF
cmake --install "$box3d_build_dir" --prefix "$DYNAMO_HOME/ext"

build_dir="engine/build/$platform"
cmake -G Ninja -S . -B "$build_dir" -DTARGET_PLATFORM="$platform" \
    -DDEFOLD_ENGINE_LIB_SET=target -DBUILD_TESTS=OFF -DDEFOLD_SKIP_BOB_LIGHT=ON \
    -DCMAKE_INSTALL_PREFIX="$DYNAMO_HOME" -DCMAKE_BUILD_TYPE=RelWithDebInfo
cmake --build "$build_dir" --target gamesys physics script_b3d

output_dir="$project_root/extension/physics_box3d/lib/$platform"
mkdir -p "$output_dir"
copy_archive() {
    local source_dir=$1 source_name=$2 output_name=$3
    if [[ "$platform" == x86_64-win32 ]]; then
        local source_path="$source_dir/$source_name.lib"
        if [[ ! -f "$source_path" ]]; then
            source_path="$source_dir/lib$source_name.lib"
        fi
        cp "$source_path" "$output_dir/$output_name.lib"
    else
        cp "$source_dir/lib$source_name.a" "$output_dir/lib$output_name.a"
    fi
}
copy_archive "engine/gamesys/build/$platform" gamesys gamesys_box3d
copy_archive "engine/gamesys/build/$platform" script_b3d script_b3d
copy_archive "engine/physics/build/$platform" physics physics_box3d
copy_archive "$DYNAMO_HOME/ext/lib/$platform" box3d box3d

if [[ "$platform" == wasm-web ]]; then
    simd_build_dir="tmp/box3d-external/wasm-web-simd"
    simd_output_dir="$project_root/artifacts/wasm-web-simd"
    build_box3d "$simd_build_dir" ON
    mkdir -p "$simd_output_dir"
    cp "$simd_build_dir/libbox3d.a" "$simd_output_dir/"
fi
