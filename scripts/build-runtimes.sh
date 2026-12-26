#!/bin/sh
# Builds every runtime that this repository publishes into the SKERNEL home, with the given SKERNEL binary and the
# PECL releases that the given inputs of list-inputs.sh name.
#
# Usage: SKERNEL_HOME=<directory> build-runtimes.sh <skernel-binary> <inputs>
set -eu

skernel=$1
inputs=$2
: "${SKERNEL_HOME:?Set SKERNEL_HOME to the directory that receives the runtimes.}"
scripts=$(cd "$(dirname "$0")" && pwd)

# The home comes from an earlier run's cache, with php.net and PECL answers up to a day old. They can name an older PHP
# or extension release than the inputs do, and the runtimes of the new one, such as the PHP of SKERNEL's own Composer,
# would then never be built, so every run asks those sites again.
rm -rf "$SKERNEL_HOME/cache"
work=$(mktemp -d)

# SKERNEL runs its own Composer, whose PHP is one of the published runtimes, only when it finds no working Composer:
# stand-ins that fail come first in PATH under both names it looks for, and an empty home hides the usual locations
# of a user's Composer.
mkdir "$work/shim" "$work/home"

for name in composer composer.phar; do
    printf '#!/bin/sh\nexit 1\n' >"$work/shim/$name"
    chmod +x "$work/shim/$name"
done

HOME="$work/home" PATH="$work/shim:$PATH" "$skernel" new "$work/app"

if [ ! -d "$SKERNEL_HOME/tools/composer" ]; then
    echo "SKERNEL found another Composer, so the PHP of its own Composer was not built." >&2
    exit 1
fi

# Copies the new project with the given packages added. A key matches only its exact extension set, so each
# combination of packages that adds extensions has runtimes of its own.
add_packages() {
    project=$1
    shift
    cp -R "$work/app" "$work/$project"
    composer require "$@" --working-dir="$work/$project" --no-interaction --no-progress --ignore-platform-reqs
}

add_packages app-redis super-kernel/redis
add_packages app-mysql super-kernel/mysql
add_packages app-redis-mysql super-kernel/redis super-kernel/mysql

# Each project requires the releases of swoole and redis that the inputs name. A runner can see an older listing of
# PECL than the inputs did, for hours after a release; SKERNEL then fails instead of building the older release, so the
# run records no inputs and the next one tries again.
mkdir "$work/semver"
composer require composer/semver:^3.4 --working-dir="$work/semver" --no-interaction --no-progress --quiet

for app in app app-redis app-mysql app-redis-mysql; do
    releases=$(php "$scripts/pin-pecl-releases.php" "$work/semver/vendor/autoload.php" "$inputs" "$work/$app")

    if [ -n "$releases" ]; then
        # shellcheck disable=SC2086 # Each requirement is an argument of its own.
        composer require $releases --working-dir="$work/$app" --no-interaction --no-progress --ignore-platform-reqs
    fi
done

# build needs the runtime with the development requirements, and package the one without them.
for app in app app-redis app-mysql app-redis-mysql; do
    printf '{"package": {"output": "%s"}}\n' "$work/$app-binary" >"$work/$app/skernel.json"
    "$skernel" build -d "$work/$app"
    "$skernel" package -d "$work/$app"
    env -i "$work/$app-binary" list >/dev/null
    echo "Built the runtimes of $app."
done
