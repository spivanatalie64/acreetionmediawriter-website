// @ts-check
const { defineConfig, devices } = require('@playwright/test');

// why: the site is plain static files with no build step, so the tests serve
// the repo root with python3's built-in http.server instead of pulling in a
// server package. Port 4173 is arbitrary but must match the baseURL below.
const PORT = 4173;

// why: PLAYWRIGHT_CHROMIUM_EXECUTABLE lets a dev machine that already has a
// system Chromium (and no downloaded Playwright browser) run the same suite.
const executablePath = process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE || undefined;

// why: the VM runner on ssh-us has no /dev/kvm, so QEMU runs in TCG and every
// page load is ~20x slower than native. It sets these so the suite gets
// headroom; local and GitHub runs keep the defaults.
const TEST_TIMEOUT = Number(process.env.PLAYWRIGHT_TEST_TIMEOUT || 30_000);
const EXPECT_TIMEOUT = Number(process.env.PLAYWRIGHT_EXPECT_TIMEOUT || 5_000);

module.exports = defineConfig({
  testDir: './tests',
  fullyParallel: true,
  forbidOnly: !!process.env.CI,
  retries: process.env.CI ? 1 : 0,
  timeout: TEST_TIMEOUT,
  expect: { timeout: EXPECT_TIMEOUT },
  reporter: process.env.CI
    ? [['list'], ['html', { open: 'never' }]]
    : 'list',
  use: {
    baseURL: `http://127.0.0.1:${PORT}`,
    trace: 'retain-on-failure',
    launchOptions: executablePath ? { executablePath } : {},
  },
  webServer: {
    command: `python3 -m http.server ${PORT} --bind 127.0.0.1`,
    url: `http://127.0.0.1:${PORT}/`,
    reuseExistingServer: !process.env.CI,
    timeout: 30_000,
  },
  projects: [
    {
      name: 'desktop',
      use: { ...devices['Desktop Chrome'], viewport: { width: 1280, height: 900 } },
    },
    {
      name: 'mobile',
      use: { ...devices['Pixel 7'] },
    },
  ],
});
