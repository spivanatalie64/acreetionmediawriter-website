// @ts-check
const { test, expect } = require('@playwright/test');
const fs = require('node:fs');
const path = require('node:path');

// why: resolved from tests/ so the suite reads the repo files directly.
const ROOT = path.resolve(__dirname, '..');

// why: pinned here on purpose. The suite runs in both the desktop and mobile
// projects, so a change that breaks only one layout is caught before deploy.
const SECTION_IDS = ['features', 'downloads', 'install', 'screenshots', 'privacy', 'troubleshooting'];

test('home page loads with no console errors and no failed requests', async ({ page }) => {
  const consoleErrors = [];
  const pageErrors = [];
  const failedResponses = [];

  page.on('console', (msg) => {
    if (msg.type() === 'error') consoleErrors.push(msg.text());
  });
  page.on('pageerror', (err) => pageErrors.push(String(err)));
  page.on('response', (res) => {
    if (res.status() >= 400) failedResponses.push(`${res.status()} ${res.url()}`);
  });

  await page.goto('/');

  await expect(page).toHaveTitle(/AcreetionOS Media Writer/);
  await expect(page.locator('h1')).toContainText('AcreetionOS');
  expect(consoleErrors).toEqual([]);
  expect(pageErrors).toEqual([]);
  expect(failedResponses).toEqual([]);
});

test('every main section exists and every in-page anchor resolves', async ({ page }) => {
  await page.goto('/');

  for (const id of SECTION_IDS) {
    await expect(page.locator(`#${id}`), `#${id} section`).toBeVisible();
  }

  const anchors = await page
    .locator('a[href^="#"]')
    .evaluateAll((els) => els.map((el) => el.getAttribute('href')));

  expect(anchors.length).toBeGreaterThan(0);
  for (const href of new Set(anchors)) {
    if (!href || href === '#') continue;
    await expect(page.locator(href), `${href} target`).toHaveCount(1);
  }
});

test('every local link and asset responds 200', async ({ page, request }) => {
  await page.goto('/');

  const refs = await page.evaluate(() =>
    Array.from(document.querySelectorAll('[href], [src]')).map(
      (el) => el.getAttribute('href') || el.getAttribute('src') || '',
    ),
  );

  const local = [...new Set(refs.filter((r) => r && !/^(https?:|#|mailto:|data:)/.test(r)))];
  expect(local.length).toBeGreaterThan(3);

  for (const ref of local) {
    const url = '/' + ref.replace(/^\//, '');
    const res = await request.get(url);
    expect(res.status(), url).toBe(200);
  }
});

test('all 9 download links point at the current release and every asset responds 200', async ({ page, request }) => {
  await page.goto('/');

  const hrefs = await page
    .locator('a[href*="/releases/download/"]')
    .evaluateAll((els) => els.map((el) => el.href));
  const unique = [...new Set(hrefs)];

  // why: the desktop table and the mobile cards both render the 9 packages;
  // after dedupe there should be exactly one link per package.
  expect(unique.length, 'download links for the 9 packages').toBe(9);

  // the hero version badge must match what the links point at
  const heroVersion = (await page.locator('.hero-meta').innerText()).match(/v\d+\.\d+\.\d+/)?.[0];
  expect(heroVersion, 'version badge in the hero').toBeTruthy();

  for (const url of unique) {
    expect(url, 'asset URL is pinned to the version shown on the page').toContain(`/${heroVersion}/`);
    const res = await request.head(url, { maxRedirects: 10, timeout: 30_000 });
    expect(res.status(), url).toBe(200);
  }
});

test('site version matches the latest GitHub release', async ({ page, request }) => {
  await page.goto('/');
  const heroVersion = (await page.locator('.hero-meta').innerText()).match(/v\d+\.\d+\.\d+/)?.[0];

  const headers = { Accept: 'application/vnd.github+json' };
  if (process.env.GITHUB_TOKEN) headers.Authorization = `Bearer ${process.env.GITHUB_TOKEN}`;

  const res = await request.get(
    'https://api.github.com/repos/spivanatalie64/AcreetionMediaWriter/releases/latest',
    { headers, timeout: 30_000 },
  );
  test.skip(res.status() === 403 || res.status() === 429, `GitHub API rate limited (${res.status()})`);
  expect(res.ok(), `releases/latest returned ${res.status()}`).toBeTruthy();

  const release = await res.json();
  expect(
    heroVersion,
    'bump the version + download links in index.html to the latest release',
  ).toBe(release.tag_name);
});

test('layout adapts between desktop and mobile', async ({ page }) => {
  await page.goto('/');
  const width = page.viewportSize().width;

  if (width > 820) {
    await expect(page.locator('#mainNav')).toBeVisible();
    await expect(page.locator('#hamburger')).toBeHidden();
    await expect(page.locator('.dl-table')).toBeVisible();
    await expect(page.locator('.dl-mobile')).toBeHidden();
  } else {
    await expect(page.locator('#hamburger')).toBeVisible();
    await expect(page.locator('#mainNav')).toBeHidden();
    await expect(page.locator('.dl-table')).toBeHidden();
    await expect(page.locator('.dl-mobile')).toBeVisible();

    await page.locator('#hamburger').click();
    await expect(page.locator('#mainNav')).toBeVisible();
    await expect(page.locator('#hamburger')).toHaveAttribute('aria-expanded', 'true');
  }
});

test('page does not overflow horizontally', async ({ page }) => {
  await page.goto('/');

  const overflow = await page.evaluate(
    () => document.documentElement.scrollWidth > document.documentElement.clientWidth,
  );
  expect(overflow).toBe(false);
});

test('404 page renders', async ({ page }) => {
  await page.goto('/404.html');
  await expect(page.locator('.code')).toHaveText('404');
  await expect(page.locator('a[href="/"]')).toBeVisible();
});

test('robots.txt and sitemap.xml are present and point at the site', async ({ request }) => {
  const robots = await request.get('/robots.txt');
  expect(robots.status()).toBe(200);
  expect(await robots.text()).toContain('Sitemap: https://acreetionmediawriter.acreetionos.org/sitemap.xml');

  const sitemap = await request.get('/sitemap.xml');
  expect(sitemap.status()).toBe(200);
  expect(await sitemap.text()).toContain('<loc>https://acreetionmediawriter.acreetionos.org/</loc>');
});

test('SEO metadata, JSON-LD and image alt text are present', async ({ page }) => {
  await page.goto('/');

  await expect(page.locator('link[rel="canonical"]')).toHaveAttribute(
    'href',
    'https://acreetionmediawriter.acreetionos.org/',
  );
  expect((await page.locator('meta[name="description"]').getAttribute('content'))?.length).toBeGreaterThan(20);
  expect(await page.locator('meta[property="og:title"]').getAttribute('content')).toBeTruthy();

  const ld = await page.locator('script[type="application/ld+json"]').textContent();
  expect(JSON.parse(ld)['@type']).toBe('SoftwareApplication');

  const missingAlt = await page
    .locator('img')
    .evaluateAll((els) => els.filter((el) => !el.hasAttribute('alt')).map((el) => el.getAttribute('src')));
  expect(missingAlt, 'images without an alt attribute').toEqual([]);
});

test('_headers and _redirects declare the edge rules', () => {
  const headers = fs.readFileSync(path.join(ROOT, '_headers'), 'utf8');
  for (const rule of [
    'X-Content-Type-Options: nosniff',
    'X-Frame-Options: DENY',
    'Referrer-Policy: strict-origin-when-cross-origin',
    'Strict-Transport-Security: max-age=31536000',
    '/assets/*',
    'Cache-Control',
  ]) {
    expect(headers, `_headers missing ${rule}`).toContain(rule);
  }

  const redirects = fs.readFileSync(path.join(ROOT, '_redirects'), 'utf8');
  expect(redirects).toMatch(/^\/index\.html\s+\/\s+301\s*$/m);
});
