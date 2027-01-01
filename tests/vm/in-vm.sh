#!/usr/bin/env bash
# Runs inside the QEMU test VM (started by tests/vm/run-vm-tests.sh).
# The repo is mounted at /mnt/site over 9p; this copies it to /tmp, installs
# the test deps and runs the same Playwright suite as CI.
#
# why: the guest uses the distro's chromium (baked into the tools image) so
# no browser download is needed at test time — PLAYWRIGHT_CHROMIUM_EXECUTABLE
# is honoured by playwright.config.js.
set -uo pipefail

# why: everything goes to the serial console too, so the host can watch the
# run live and read the result off the serial log.
exec > >(tee -a /dev/ttyS0) 2>&1

echo "[in-vm] start $(date -u +%FT%TZ) kernel=$(uname -sr)"
echo "[in-vm] root=$(id -un) node=$(node --version 2>/dev/null) npm=$(npm --version 2>/dev/null) chromium=$(command -v chromium || echo missing)"
if [ -z "${PLAYWRIGHT_CHROMIUM_EXECUTABLE:-}" ] && command -v chromium >/dev/null; then
    export PLAYWRIGHT_CHROMIUM_EXECUTABLE="$(command -v chromium)"
fi
echo "[in-vm] chromium executable: ${PLAYWRIGHT_CHROMIUM_EXECUTABLE:-unset}"

# why: npm ci and the GitHub release-asset checks need working DNS; cloud-init
# does not guarantee the link is up when runcmd fires.
for i in $(seq 1 60); do
    getent hosts registry.npmjs.org >/dev/null 2>&1 && break
    sleep 2
done
echo "[in-vm] network ready"

SITE=/mnt/site
WORK=/tmp/amw-site
rm -rf "${WORK}"
mkdir -p "${WORK}"
# why: copy instead of running in the 9p mount — test-results/ and the report
# are written during the run and should not dirty the host checkout.
tar -C "${SITE}" --exclude=./node_modules --exclude=./.git --exclude=./test-results \
    --exclude=./playwright-report --exclude=./vm-test-out -cf - . | tar -C "${WORK}" -xf -
cd "${WORK}"

echo "[in-vm] npm ci"
npm ci --no-audit --no-fund || exit 1

echo "[in-vm] npx playwright test"
CI=1 ./node_modules/.bin/playwright test
rc=$?
echo "[in-vm] playwright exit code: ${rc}"

# why: leave the HTML report where the host can read it (the 9p mount).
if [ -d "${WORK}/playwright-report" ]; then
    mkdir -p "${SITE}/vm-test-out"
    cp -rf "${WORK}/playwright-report/." "${SITE}/vm-test-out/"
fi
exit "${rc}"
