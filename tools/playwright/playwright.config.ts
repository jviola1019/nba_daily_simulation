import { defineConfig, devices } from "@playwright/test";

const PORT = Number(process.env.NBA_SITE_PORT ?? 8081);
const BASE_URL = process.env.NBA_SITE_URL ?? `http://127.0.0.1:${PORT}`;
const REUSE_SERVER = process.env.NBA_REUSE_SERVER === "1";

export default defineConfig({
  testDir: "./tests",
  timeout: 30_000,
  expect: { timeout: 10_000 },
  retries: 0,
  workers: 1,
  reporter: [
    ["list"],
    ["html", { outputFolder: "../../run_logs/playwright-report", open: "never" }],
  ],
  use: {
    baseURL: BASE_URL,
    headless: true,
    screenshot: "on",
    trace: "retain-on-failure",
  },
  projects: [
    { name: "chromium", use: { ...devices["Desktop Chrome"] } },
  ],
  /**
   * Sprint 13: auto-launch the always-on R server so the suite is self-
   * contained. Set NBA_REUSE_SERVER=1 to bypass when running against a
   * server you've already started.
   */
  webServer: REUSE_SERVER
    ? undefined
    : {
        command: `Rscript scripts/run_always_on_site.R --host=127.0.0.1 --port=${PORT} --skip-prime`,
        cwd: "../..",
        url: `${BASE_URL}/health`,
        reuseExistingServer: true,
        timeout: 120_000,
        stdout: "pipe",
        stderr: "pipe",
      },
});
