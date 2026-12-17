#!/bin/bash
# Install for this user, retain the configured library on upgrade.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
app="$HOME/Applications/Контент.app"
configured="$app/Contents/Resources/Source.txt"
root="${CONTENT_ROOT:-}"
project=""
name=""
install=yes
while [[ $# -gt 0 ]]; do
    case "$1" in
      --root) root=$2; shift 2 ;;
      --project) project=$2; name=$3; shift 3 ;;
      --build-only) install=no; shift ;;
      *) echo 'setup.sh [--root LIBRARY] [--project ID NAME] [--build-only]' >&2; exit 2 ;;
    esac
done
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 || "$(sw_vers -productVersion | cut -d. -f1)" -lt 14 ]]; then
    echo "Нужны macOS 14 или новее и Apple Silicon." >&2
    exit 1
fi
if ! xcode-select -p >/dev/null 2>&1 || ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "Установи Command Line Tools командой xcode-select --install" >&2
    exit 1
fi
if [[ -z "$root" ]]; then
    if [[ -f "$configured" ]]; then
        root=$(cat "$configured")
        if [[ ! -d "$root" ]]; then echo "Указанная в приложении библиотека недоступна. Укажи --root." >&2; exit 1; fi
    else
        root="$HOME/Movies/Контент"
    fi
fi
mkdir -p "$root"
export CONTENT_ROOT=$(cd "$root" && pwd -P)
if [[ "$CONTENT_ROOT" = "$here" || "$CONTENT_ROOT" = "$here/"* ]]; then
    echo 'Для медиатеки выбери папку за пределами репозитория.' >&2
    exit 1
fi
mkdir -p "$CONTENT_ROOT/media" "$CONTENT_ROOT/data"
if [[ -n "$project" ]]; then
    "$here/bin/content" project "$project" --name "$name"
fi
"$here/bin/content" validate
if [[ "$install" = yes ]]; then
    "$here/native/build.sh" --install
    if [[ ! -f "$CONTENT_ROOT/AGENTS.md" ]]; then
      cp -n "$here/AGENTS.md" "$CONTENT_ROOT/AGENTS.md"
    fi
else
    "$here/native/build.sh"
    app="$here/native/.build/Контент.app"
fi
"$app/Contents/MacOS/ContentStudio" --check-library
printf 'Медиатека %s\n' "$CONTENT_ROOT"
