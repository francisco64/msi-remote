#!/bin/zsh
set -eu

if (( $# != 2 )); then
  print -u2 "Usage: $0 /path/to/unmodified/FreeRDP-3.33.1 /path/to/new-build-directory"
  exit 64
fi

script_dir=${0:A:h}
source_tree=${1:A}
work=${2:A}
[[ -f "$source_tree/client/SDL/CMakeLists.txt" ]]
[[ ! -e "$work" ]]

brew_prefix=$(brew --prefix)
mkdir -p "$work"
ditto "$source_tree" "$work/FreeRDP-3.33.1"
cd "$work/FreeRDP-3.33.1"
git apply --check "$script_dir/freerdp-3.33.1.patch"
git apply "$script_dir/freerdp-3.33.1.patch"
if [[ ! -e client/SDL/resources ]]; then
  ln -s ../../resources client/SDL/resources
fi

cmake -S client/SDL -B "$work/build" \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH="$brew_prefix" \
  -DWITH_CLIENT_SDL=ON -DWITH_CLIENT_SDL3=ON -DWITH_CLIENT_SDL2=OFF \
  -DWITH_CLIENT_SDL_VERSIONED=OFF -DWITH_MANPAGES=OFF \
  -DFREERDP_DEFAULT_PROJECT_VERSION=3.33.1
cmake --build "$work/build" --parallel 2

app="$work/Viewer.app/Contents"
mkdir -p "$app/MacOS"
cp "$script_dir/Info.plist" "$app/Info.plist"
cp "$work/build/SDL3/sdl-freerdp" "$app/MacOS/"
codesign --force --sign "${MSI_SIGN_IDENTITY:--}" "$app/.."
