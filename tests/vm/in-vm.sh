#!/usr/bin/env bash
# Runs inside the QEMU test VM (started by tests/vm/run-vm-tests.sh).
# cloud-init has already extracted the repo to /tmp/site; this installs the
# test deps and runs the same Playwright suite as CI.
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

SITE="${AMW_VM_SITE:-/tmp/site}"
cd "${SITE}" || exit 1

# why: without /dev/kvm the whole VM is TCG — ~20x slower than native — so the
# default 30s test / 5s expect timeouts trip on page loads alone. Same tests,
# just more headroom.
export PLAYWRIGHT_TEST_TIMEOUT="${PLAYWRIGHT_TEST_TIMEOUT:-300000}"
export PLAYWRIGHT_EXPECT_TIMEOUT="${PLAYWRIGHT_EXPECT_TIMEOUT:-120000}"
echo "[in-vm] timeouts: test=${PLAYWRIGHT_TEST_TIMEOUT}ms expect=${PLAYWRIGHT_EXPECT_TIMEOUT}ms"

echo "[in-vm] npm ci"
npm ci --no-audit --no-fund || exit 1

echo "[in-vm] npx playwright test"
CI=1 ./node_modules/.bin/playwright test
rc=$?
echo "[in-vm] playwright exit code: ${rc}"
exit "${rc}"
