import { defineConfig, devices } from "@playwright/test";

const BASE_URL = process.env.NBA_SITE_URL ?? "http://127.0.0.1:8080";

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
});
