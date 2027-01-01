#!/usr/bin/env bash
# Runs the MediaWriter site Playwright suite inside a real QEMU VM — a separate
# machine, kernel and browser from the GitHub runner (issue #7).
#
# The repo is packed into the cloud-init user-data (base64 tarball), the guest
# extracts it to /tmp/site, installs deps and runs tests/vm/in-vm.sh. Its exit
# code comes back over the serial console and is this script's exit code.
#
# why the tarball in cloud-init instead of a 9p mount: the Debian cloud kernel
# has no 9p module ("unknown filesystem type '9p'"), and this needs no host
# privileges or shared-mount setup.
#
# Usage: tests/vm/run-vm-tests.sh [--rebuild-tools]
# Env:   AMW_VM_CACHE    image/working dir (default ~/.cache/amw-vm)
#        AMW_VM_TIMEOUT  seconds to wait for the test result (default 2700)
#        AMW_VM_BAKE_TIMEOUT seconds to wait for the one-time image build (default 7200)
#        AMW_VM_MEM      RAM in MB (default 4096)
#        AMW_VM_CPUS     vCPUs (default 4)
#
# First run downloads the Debian cloud image and bakes a tools image
# (nodejs, npm, chromium, python3) — that happens once. Later runs boot the
# baked image as a backing file for a throw-away overlay.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "${HERE}/../.." && pwd)"
CACHE="${AMW_VM_CACHE:-$HOME/.cache/amw-vm}"
TIMEOUT="${AMW_VM_TIMEOUT:-2700}"
BAKE_TIMEOUT="${AMW_VM_BAKE_TIMEOUT:-7200}"
MEM="${AMW_VM_MEM:-4096}"
CPUS="${AMW_VM_CPUS:-4}"

BASE_IMG="${CACHE}/debian-13-genericcloud-amd64.qcow2"
TOOLS_IMG="${CACHE}/amw-vm-tools.qcow2"
IMAGE_URL="https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.qcow2"

REBUILD=0
[ "${1:-}" = "--rebuild-tools" ] && REBUILD=1

for tool in qemu-system-x86_64 qemu-img genisoimage; do
    command -v "${tool}" >/dev/null || { echo "missing ${tool}" >&2; exit 1; }
done
mkdir -p "${CACHE}"

# why: ssh-us is itself a KVM guest with no nested virt (/dev/kvm is absent),
# so the fallback is TCG — slower, but still a genuine VM. Hosts with KVM use it.
if [ -r /dev/kvm ]; then
    ACCEL=(-enable-kvm -cpu host)
    echo "[vm] acceleration: kvm"
else
    ACCEL=(-accel tcg,thread=multi -cpu max)
    echo "[vm] acceleration: tcg (no /dev/kvm)"
fi

seed_iso() { # seed_iso <user-data> <out.iso>
    local ud="$1" out="$2" tmp
    tmp="$(mktemp -d)"
    cp "${ud}" "${tmp}/user-data"
    # why: a fresh instance-id per boot makes cloud-init run runcmd again even
    # on the same baked disk.
    printf 'instance-id: amw-%s\nlocal-hostname: amw-vm\n' "$(date +%s%N)" > "${tmp}/meta-data"
    genisoimage -quiet -output "${out}" -volid cidata -joliet -rock "${tmp}/user-data" "${tmp}/meta-data"
    rm -rf "${tmp}"
}

boot_vm() { # boot_vm <disk> <seed.iso> <serial.log>  — leaves QEMU_PID set
    local disk="$1" seed="$2" log="$3"
    : > "${log}"
    qemu-system-x86_64 \
        -machine q35 "${ACCEL[@]}" -smp "${CPUS}" -m "${MEM}" \
        -drive "file=${disk},if=virtio,format=qcow2" \
        -drive "file=${seed},if=virtio,media=cdrom,format=raw" \
        -display none -vga std \
        -serial "file:${log}" \
        -nic user,model=virtio-net-pci \
        -no-reboot >/dev/null 2>&1 &
    QEMU_PID=$!
    # why: QEMU is backgrounded here, so the script's EXIT trap is what cleans
    # it up on error or timeout (set once after the call, not per function).
    trap 'kill "${QEMU_PID:-}" 2>/dev/null || true' EXIT
}

wait_for_line() { # wait_for_line <file> <pattern> <seconds> — echoes match, rc 0
    local file="$1" pat="$2" limit="$3" t=0
    while [ "${t}" -lt "${limit}" ]; do
        if grep -q "${pat}" "${file}" 2>/dev/null; then
            grep -m1 "${pat}" "${file}"
            return 0
        fi
        kill -0 "${QEMU_PID}" 2>/dev/null || { grep -m1 "${pat}" "${file}" 2>/dev/null || return 1; }
        sleep 5
        t=$(( t + 5 ))
    done
    return 1
}

# ── one-time tools image ────────────────────────────────────────────────────
if [ "${REBUILD}" = 1 ] || [ ! -f "${TOOLS_IMG}" ]; then
    echo "[vm] building the tools image (one-time: nodejs, npm, chromium, python3)"
    if [ ! -f "${BASE_IMG}" ]; then
        echo "[vm] downloading ${IMAGE_URL}"
        curl -fSL -o "${BASE_IMG}" "${IMAGE_URL}"
    fi
    cp -f "${BASE_IMG}" "${CACHE}/bake.qcow2"
    qemu-img resize "${CACHE}/bake.qcow2" +4G >/dev/null

    cat > "${CACHE}/bake-user-data.yaml" <<'YAML'
#cloud-config
package_update: true
packages:
  - nodejs
  - npm
  - chromium
  - python3
  - ca-certificates
  - fonts-dejavu-core
runcmd:
  - [ sh, -c, "echo AMW_VM_BAKED_OK > /dev/ttyS0; sync; systemctl poweroff -f" ]
YAML
    seed_iso "${CACHE}/bake-user-data.yaml" "${CACHE}/bake-seed.iso"
    boot_vm "${CACHE}/bake.qcow2" "${CACHE}/bake-seed.iso" "${CACHE}/bake-serial.log"
    echo "[vm] baking (TCG makes apt slow; up to ${BAKE_TIMEOUT}s)…"
    if ! wait_for_line "${CACHE}/bake-serial.log" 'AMW_VM_BAKED_OK' "${BAKE_TIMEOUT}"; then
        echo "[vm] bake failed or timed out — see ${CACHE}/bake-serial.log" >&2
        tail -n 30 "${CACHE}/bake-serial.log" >&2 || true
        exit 1
    fi
    kill "${QEMU_PID}" 2>/dev/null || true
    mv -f "${CACHE}/bake.qcow2" "${TOOLS_IMG}"
    echo "[vm] tools image ready: ${TOOLS_IMG}"
fi

# ── test run ────────────────────────────────────────────────────────────────
OVERLAY="${CACHE}/run.qcow2"
SERIAL="${CACHE}/run-serial.log"
rm -f "${OVERLAY}"
qemu-img create -f qcow2 -F qcow2 -b "${TOOLS_IMG}" "${OVERLAY}" >/dev/null

# why: the repo goes to the guest inside the cloud-init user-data. Excludes
# node_modules (the guest runs npm ci itself) and test output.
PAYLOAD="${CACHE}/run-site.tar.gz"
tar -C "${REPO}" \
    --exclude=./node_modules --exclude=./.git --exclude=./test-results \
    --exclude=./playwright-report --exclude=./vm-test-out \
    -czf "${PAYLOAD}" .

# why: python builds the YAML so the long base64 line is emitted safely and
# nothing in the archive can break the document structure.
python3 - "${PAYLOAD}" "${CACHE}/run-user-data.yaml" <<'PY'
import base64, sys
payload, out = sys.argv[1], sys.argv[2]
data = base64.b64encode(open(payload, 'rb').read()).decode()
with open(out, 'w') as f:
    f.write('#cloud-config\n')
    f.write('write_files:\n')
    # why: encoding: b64 tells cloud-init to base64-decode the content when
    # writing the file, so /tmp/site.tar.gz lands as the real archive.
    f.write('  - path: /tmp/site.tar.gz\n')
    f.write("    permissions: '0644'\n")
    f.write('    encoding: b64\n')
    f.write('    content: ' + data + '\n')
    f.write('runcmd:\n')
    f.write('  - [ sh, -c, "mkdir -p /tmp/site && tar -xzf /tmp/site.tar.gz -C /tmp/site && bash /tmp/site/tests/vm/in-vm.sh; rc=$?; echo AMW_VM_RESULT rc=$rc > /dev/ttyS0; sync; systemctl poweroff -f" ]\n')
PY
seed_iso "${CACHE}/run-user-data.yaml" "${CACHE}/run-seed.iso"
boot_vm "${OVERLAY}" "${CACHE}/run-seed.iso" "${SERIAL}"
echo "[vm] booting, running suite in the VM (timeout ${TIMEOUT}s)…"

if ! RESULT_LINE="$(wait_for_line "${SERIAL}" 'AMW_VM_RESULT rc=' "${TIMEOUT}")"; then
    echo "[vm] timed out waiting for the VM result — serial log: ${SERIAL}" >&2
    tail -n 40 "${SERIAL}" >&2 || true
    exit 1
fi
kill "${QEMU_PID}" 2>/dev/null || true

RC="$(echo "${RESULT_LINE}" | sed -E 's/.*AMW_VM_RESULT rc=([0-9]+).*/\1/')"
echo "[vm] guest result: rc=${RC}"
if [ "${RC}" != "0" ]; then
    echo "[vm] ── last 60 lines of the guest run ──" >&2
    tail -n 60 "${SERIAL}" >&2 || true
fi
exit "${RC}"
