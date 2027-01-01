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
