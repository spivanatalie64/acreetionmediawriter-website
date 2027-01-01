# acreetionmediawriter.acreetionos.org

Static website for [AcreetionOS Media Writer](https://github.com/spivanatalie64/AcreetionMediaWriter).

Plain HTML/CSS, no build step, no external CDN, no analytics. The palette matches the rest of
acreetionos.org (`#121212` body, `#1a1a1a` panels, `#2ecc71` accent).

## Layout

- `index.html` — features, downloads, install, screenshots, privacy, troubleshooting
- `style.css` — all styles (desktop + mobile)
- `404.html`, `robots.txt`, `sitemap.xml`
- `assets/screenshots/` — copied from the app repo `dist/screenshots/`
- `assets/img/favicon.svg`

## Download links

Download links point at the release assets of **v5.4.1**. When a new release is cut, bump the
version in `index.html` (the download table, the mobile cards, and the install examples) and
verify the asset names match the new release.

## Tests

Playwright suite in `tests/site.spec.js`, run in CI on every pull request and on push to `main`
(`.github/workflows/deploy-pages.yml`). The deploy job needs the test job to pass.

```bash
npm ci
npx playwright install chromium        # once per machine
npx playwright test
```

On a machine with a system Chromium (no downloaded browser), point at it instead:

```bash
PLAYWRIGHT_CHROMIUM_EXECUTABLE=/usr/bin/chromium npx playwright test
```

The suite serves the repo root with `python3 -m http.server` (see `playwright.config.js`) and runs
both a `desktop` (1280×900) and `mobile` (Pixel 7) project. It checks:

- home page loads with zero console errors and zero failed requests
- every main section exists and every in-page anchor resolves
- every local link/asset responds 200
- all 9 download links point at the version shown in the hero and each asset URL responds 200
- the hero version matches the latest GitHub release (fails when a new release needs the links bumped)
- desktop vs mobile layout (nav/hamburger, download table vs mobile cards, mobile menu toggle)
- no horizontal overflow, 404 page, robots/sitemap, SEO meta + JSON-LD, image alt text, `_headers` / `_redirects`

The external-link check only hits the 9 release asset URLs, not every outbound link, so the suite
doesn't go red because some third-party site is down.

## VM tests (ssh-us)

The same suite can run inside a real QEMU VM on the SSH server — a separate machine, kernel and
browser from the GitHub runner:

```bash
tests/vm/run-vm-tests.sh          # boot the VM, run the suite inside, exit with its code
tests/vm/run-vm-tests.sh --rebuild-tools   # rebuild the baked tools image
```

- First run downloads the Debian 13 cloud image and bakes a tools image (nodejs, npm, chromium,
  python3) into `${AMW_VM_CACHE:-~/.cache/amw-vm}/amw-vm-tools.qcow2`. Later runs boot a throw-away
  overlay of that image.
- The repo is mounted into the guest over 9p at `/mnt/site`; `tests/vm/in-vm.sh` copies it to
  `/tmp`, runs `npm ci` and `npx playwright test` with the distro's chromium
  (`PLAYWRIGHT_CHROMIUM_EXECUTABLE`). The guest's exit code comes back over the serial console.
- ssh-us has no `/dev/kvm` (nested virt off), so QEMU runs in TCG — much slower than KVM. The
  script uses KVM automatically on hosts that have it.
- The HTML report is copied to `vm-test-out/` on the host.
- Env: `AMW_VM_CACHE`, `AMW_VM_TIMEOUT` (test run, default 2700s), `AMW_VM_BAKE_TIMEOUT` (default
  7200s), `AMW_VM_MEM`, `AMW_VM_CPUS`.

## Deploy — Cloudflare Pages

Hosted on Cloudflare Pages (project `acreetionmediawriter`, custom domain
`acreetionmediawriter.acreetionos.org`).

- `wrangler.jsonc` sets `pages_build_output_dir` to the repo root — no build step.
- `_headers` carries the security and cache headers; `_redirects` handles `/index.html`.
- Every push to `main` deploys through `.github/workflows/deploy-pages.yml`
  (`cloudflare/wrangler-action`). It needs the repo secrets `CLOUDFLARE_API_TOKEN`
  (Pages: Edit) and `CLOUDFLARE_ACCOUNT_ID`.

Manual deploy from a checkout with wrangler logged in:

```bash
wrangler pages deploy . --project-name=acreetionmediawriter --branch=main
```
