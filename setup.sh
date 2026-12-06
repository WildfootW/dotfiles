#!/usr/bin/env bash
#   WildfootW's dotfiles — first-run installer (one-shot)
#   GitHub: github.com/WildfootW
#
#   Use this once on a fresh machine: it runs the full install end to end.
#   For day-to-day maintenance (re-running individual steps, health checks),
#   use ./maintenance.sh instead. Both share the logic in Misc/lib.sh.
#
#   Usage: ./setup.sh [-y|--yes]
#     -y, --yes   Unattended: no prompts, every step takes its automatic
#                 answer. sudo may still ask for your password once, at the
#                 start. An SSH key is never generated in this mode.

set -o pipefail

usage() {
    sed -n '/^#   Usage:/,/^$/p' "$0" | sed 's/^#   \{0,1\}//'
}

for arg in "$@"; do
    case "$arg" in
        -y|--yes|--non-interactive) DOTFILES_ASSUME_YES=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; usage >&2; exit 2 ;;
    esac
done
export DOTFILES_ASSUME_YES="${DOTFILES_ASSUME_YES:-0}"

ScriptLocation="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
# shellcheck source=Misc/lib.sh
source "$ScriptLocation/Misc/lib.sh"

initial() {
    if ! assume_yes; then
        info "Current Username: ($CurrentUser)"
        read -r reply; [ -n "$reply" ] && CurrentUser="$reply"

        info "Home Directory: ($HomeDirectory)"
        read -r reply; [ -n "$reply" ] && HomeDirectory="$reply"
    fi

    echo "========================================================"
    echo "Distribution:   $distribution ($PKG_FAMILY)"
    echo "Home Directory: $HomeDirectory"
    echo "Current User:   $CurrentUser"
    echo "Dotfiles Root:  $DOTFILES_ROOT"
    echo "========================================================"
    confirm "Proceed with full install?" || exit 1
}

cat <<'BANNER'

  +------------------------------------------------+
  |                                                |\
  |       WildfootW's dotfile install script       | \
  |                                                | |
  +------------------------------------------------+ |
   \______________________________________________\|

copy from inndy, thank you Inndy!
fork from azdkj532, thank you Squirrel!
BANNER

initial
run_all
