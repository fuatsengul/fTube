#!/usr/bin/env bash
#
# Double-clickable wrapper around deploy.sh, for when the Apple TV says fTube can't be
# verified and you just want it working again. Finder opens this in Terminal.
#
# Symlink it to the Desktop:
#   ln -s "$PWD/scripts/Deploy fTube.command" ~/Desktop/

# Resolve through the Desktop symlink back to the real script.
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
    DIR="$(cd -P "$(dirname "$SOURCE")" && pwd)"
    SOURCE="$(readlink "$SOURCE")"
    [[ "$SOURCE" != /* ]] && SOURCE="$DIR/$SOURCE"
done
HERE="$(cd -P "$(dirname "$SOURCE")" && pwd)"

"$HERE/deploy.sh" "$@"
STATUS=$?

echo
if [ $STATUS -eq 0 ]; then
    printf '\033[1;32mYou can close this window.\033[0m '
else
    printf '\033[1;31mSomething went wrong (see above).\033[0m '
fi
read -r -p "Press Return to close." _
exit $STATUS
