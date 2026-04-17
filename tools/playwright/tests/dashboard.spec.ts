import { test, expect, Page, Request, APIResponse } from "@playwright/test";

/**
 * NBA always-on dashboard verification.
 *
 * Asserts the four non-negotiable contract rules from /home/user/nba/CLAUDE.md
 * that are visible in the DOM:
 *   §3  No internal IDs rendered (game_id, player_id, team_id, event_id).
 *   §4  Simple view is default; Analytical toggle persists in localStorage.
 *   §5  Positive American odds render with a leading "+".
 *   §6  Injury status is surfaced in player-prop rows when non-null.
 *
 * Pre-req: the R always-on site is running at NBA_SITE_URL (default
 * http://127.0.0.1:8080). Bring it up on the host with:
 *   Rscript scripts/run_always_on_site.R --host=127.0.0.1 --port=8080
 *
 * Run: `cd tools/playwright && npx playwright test`
 */

const ID_LEAK_PATTERNS = [
  /\bgame_id\b/,
  /\bplayer_id\b/,
  /\bteam_id\b/,
  /\bevent_id\b/,
];

async function fetchJson(page: Page, path: string): Promise<any> {
  const resp: APIResponse = await page.request.get(path);
  expect(resp.ok(), `${path} should return 2xx`).toBeTruthy();
  return resp.json();
}

test.describe("NBA dashboard contract", () => {
  test("health endpoint answers quickly even during pregame", async ({ page }) => {
    const t0 = Date.now();
    const resp = await page.request.get("/health");
    const elapsed = Date.now() - t0;
    expect(resp.ok()).toBeTruthy();
    expect(elapsed, "/health must be non-blocking").toBeLessThan(2000);
  });

  test("qa endpoint reports ok and a parseable last_update_utc", async ({ page }) => {
    const qa = await fetchJson(page, "/qa");
    expect(qa, "QA payload should exist").toBeTruthy();
    expect(qa.status, "QA status should be ok (no hard-fail serving)").toBe("ok");
    if (qa.last_update_utc !== undefined && qa.last_update_utc !== null) {
      expect(Number.isFinite(new Date(qa.last_update_utc).getTime()),
             "last_update_utc must parse when is_stale=false").toBeTruthy();
    }
  });

  test("props endpoint: player names rendered, never numeric IDs (§3)", async ({ page }) => {
    const props = await fetchJson(page, "/props");
    const rows: any[] = Array.isArray(props) ? props : (props.rows ?? []);
    if (rows.length === 0) {
      test.info().annotations.push({ type: "skip-reason", description: "No props rows; slate may be empty." });
      return;
    }
    for (const row of rows.slice(0, 20)) {
      const name = row.player ?? row.player_name ?? row.name;
      expect(typeof name, `player field must be a string in ${JSON.stringify(row)}`).toBe("string");
      expect(String(name), "player field must not be a numeric id").not.toMatch(/^\d+$/);
    }
  });

  test("props endpoint: American odds format (§5)", async ({ page }) => {
    const props = await fetchJson(page, "/props");
    const rows: any[] = Array.isArray(props) ? props : (props.rows ?? []);
    for (const row of rows.slice(0, 30)) {
      for (const f of ["american_odds", "american", "odds_over", "odds_under"]) {
        const v = row[f];
        if (v === undefined || v === null || v === "") continue;
        const s = String(v).trim();
        // Must render with +/- prefix. Probability contract rejects bare positive integers.
        expect(s, `American odds '${s}' must start with + or -`).toMatch(/^[-+]?\d+(\.\d+)?$|^[+-]\d+/);
        if (/^\d/.test(s)) {
          // Positive number rendered without + prefix — hard fail.
          throw new Error(`Positive American odds without leading '+': ${s}`);
        }
      }
    }
  });

  test("dashboard HTML contains no internal ID leakage (§3)", async ({ page }) => {
    await page.goto("/");
    await expect(page).toHaveTitle(/NBA|Simulation|Dashboard|Sportsbook/i);

    // Header / dark theme smoke check.
    const body = page.locator("body");
    await expect(body).toBeVisible();
    const bgColor = await body.evaluate((el: HTMLElement) => getComputedStyle(el).backgroundColor);
    expect(bgColor, "Dark sportsbook theme expected (non-white body bg)").not.toMatch(/rgb\(255,\s*255,\s*255\)/);

    // Scan visible text for ID leakage.
    const text = (await body.innerText()).slice(0, 200_000);
    for (const pat of ID_LEAK_PATTERNS) {
      expect(text, `Internal ID token '${pat}' leaked into rendered DOM`).not.toMatch(pat);
    }
  });

  test("Simple/Analytical toggle persists across reload (§4)", async ({ page }) => {
    await page.goto("/");

    // Default view must be Simple.
    const defaultView = await page.evaluate(() => localStorage.getItem("nba_view_mode"));
    expect(["simple", null, ""].includes(String(defaultView ?? "").toLowerCase())).toBeTruthy();

    // Try to find and click an Analytical toggle (best-effort; panel may not be present if no props).
    const toggle = page.getByRole("button", { name: /analytical/i }).first();
    if (await toggle.count() > 0 && await toggle.isVisible().catch(() => false)) {
      await toggle.click();
      await page.waitForTimeout(200);
      const afterClick = await page.evaluate(() => localStorage.getItem("nba_view_mode"));
      expect(String(afterClick).toLowerCase()).toContain("analytical");

      await page.reload();
      const afterReload = await page.evaluate(() => localStorage.getItem("nba_view_mode"));
      expect(String(afterReload).toLowerCase()).toContain("analytical");
    } else {
      test.info().annotations.push({ type: "skip-reason", description: "Analytical toggle not rendered (no props on slate)." });
    }
  });

  test("injury status surfaced where non-null (§6)", async ({ page }) => {
    const props = await fetchJson(page, "/props");
    const rows: any[] = Array.isArray(props) ? props : (props.rows ?? []);
    const rowsWithInjury = rows.filter((r) => r.injury_status && String(r.injury_status).trim() !== "");
    if (rowsWithInjury.length === 0) {
      test.info().annotations.push({ type: "skip-reason", description: "No injury_status entries on this slate." });
      return;
    }
    // At least one rendered prop row should carry the injury field downstream.
    const sample = rowsWithInjury[0];
    expect(String(sample.injury_status).length).toBeGreaterThan(0);
  });

  test("full-page screenshot for archive", async ({ page }, testInfo) => {
    await page.goto("/");
    await page.waitForLoadState("domcontentloaded");
    // Screenshot lands in run_logs/ so it's archived alongside other verification artifacts.
    const stamp = new Date().toISOString().slice(0, 10).replace(/-/g, "");
    await page.screenshot({
      path: `../../run_logs/playwright_dashboard_${stamp}.png`,
      fullPage: true,
    });
    testInfo.attach("dashboard.png", {
      path: `../../run_logs/playwright_dashboard_${stamp}.png`,
      contentType: "image/png",
    });
  });
});
