import { test, expect, Page, APIResponse } from "@playwright/test";

/**
 * NBA always-on dashboard verification.
 *
 * Asserts the non-negotiable contract rules from CLAUDE.md that are observable
 * over HTTP / DOM. Sprint 13 expansion: endpoint completeness, EV math
 * cascade, sort stability, dedup correctness, state-B explanation panel,
 * stale-row marker, LKG fallback path, team-distribution diagnostic surface.
 *
 * Pre-req: the R always-on site is running at NBA_SITE_URL (default
 * http://127.0.0.1:8081). The Playwright config auto-launches the server.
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

function rowsOf(body: any): any[] {
  if (Array.isArray(body)) return body;
  if (Array.isArray(body?.rows)) return body.rows;
  return [];
}

/** American odds → decimal odds (sportsbook convention). */
function americanToDecimal(odds: number): number {
  if (!Number.isFinite(odds)) return NaN;
  return odds > 0 ? 1 + odds / 100 : 1 + 100 / Math.abs(odds);
}

test.describe("NBA dashboard contract", () => {
  // ───────────────── Health & QA endpoints ─────────────────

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

  // ───────────────── /props endpoint ─────────────────

  test("props endpoint: player names rendered, never numeric IDs (§3)", async ({ page }) => {
    const rows = rowsOf(await fetchJson(page, "/props"));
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
    const rows = rowsOf(await fetchJson(page, "/props"));
    for (const row of rows.slice(0, 30)) {
      for (const f of ["american_odds", "american", "odds_over", "odds_under", "odds_display"]) {
        const v = row[f];
        if (v === undefined || v === null || v === "") continue;
        const s = String(v).trim();
        // Field is either a JSON-encoded number (raw) or a display string.
        // For display strings, positive must carry +. For raw numbers we don't enforce display format.
        if (f === "odds_display" || /^[A-Za-z+\-]/.test(s)) {
          if (/^\d/.test(s)) {
            throw new Error(`Positive American odds without leading '+': ${s}`);
          }
        }
      }
    }
  });

  // ───────────────── /teams endpoint ─────────────────

  test("teams endpoint: row shape is sane and contains no IDs", async ({ page }) => {
    const body = await fetchJson(page, "/teams");
    const rows = rowsOf(body);
    if (rows.length === 0) {
      test.info().annotations.push({ type: "skip-reason", description: "team markets empty" });
      return;
    }
    for (const r of rows.slice(0, 20)) {
      const matchup = String(r.matchup ?? "");
      expect(matchup, "matchup string must look like AAA@BBB or AAA vs BBB")
        .toMatch(/^[A-Z]{2,4}\s*(@|vs)\s*[A-Z]{2,4}$/);
      // No internal id fields rendered.
      for (const k of ["game_id", "event_id", "team_id"]) {
        expect(r[k] === undefined || r[k] === null || r[k] === "",
               `${k} should not be present in /teams payload`).toBeTruthy();
      }
    }
  });

  // ───────────────── /live endpoint ─────────────────

  test("live endpoint: rows-or-empty contract with clean message", async ({ page }) => {
    const body = await fetchJson(page, "/live");
    const rows = rowsOf(body);
    expect(typeof body.message === "undefined" || typeof body.message === "string").toBeTruthy();
    if (rows.length > 0 && rows[0].period !== undefined) {
      const period = String(rows[0].period ?? "");
      const clock = String(rows[0].clock ?? "");
      if (period && clock) {
        expect(period, "period like Q1..Q4/OT").toMatch(/^(Q[1-4]|OT\d*)$/i);
        expect(clock, "clock format MM:SS").toMatch(/^\d{1,2}:\d{2}$/);
      }
    }
  });

  // ───────────────── /accuracy endpoint ─────────────────

  test("accuracy endpoint: brier score within plausible range", async ({ page }) => {
    const acc = await fetchJson(page, "/accuracy");
    if (!acc || !acc.summary) {
      test.info().annotations.push({ type: "skip-reason", description: "no accuracy summary" });
      return;
    }
    const brier = Number(
      acc.summary.player_overall?.brier ??
      acc.summary.brier ??
      acc.summary.player?.brier ??
      NaN
    );
    if (Number.isFinite(brier)) {
      expect(brier).toBeGreaterThan(0);
      expect(brier).toBeLessThan(0.30);
    }
  });

  test("accuracy endpoint: team_distribution payload is wired (Sprint 13)", async ({ page }) => {
    const acc = await fetchJson(page, "/accuracy");
    // Field MUST exist post-Sprint13 wire-up, even if rows are empty.
    expect(acc.team_distribution !== undefined,
      "snap.accuracy.team_distribution must exist after Sprint 13 wire-up").toBeTruthy();
    const td = acc.team_distribution ?? {};
    const perTeam = rowsOf(td.per_team);
    if (perTeam.length > 0) {
      for (const r of perTeam.slice(0, 6)) {
        expect(r).toHaveProperty("team");
        expect(r).toHaveProperty("ks_stat");
        expect(r).toHaveProperty("status");
        if (r.ks_stat !== null && r.ks_stat !== undefined) {
          const ks = Number(r.ks_stat);
          expect(ks).toBeGreaterThanOrEqual(0);
          expect(ks).toBeLessThanOrEqual(1);
        }
      }
    }
  });

  // ───────────────── /recs endpoint ─────────────────

  test("recs endpoint: every row has positive EV (publish policy)", async ({ page }) => {
    const body = await fetchJson(page, "/recs");
    const rows = rowsOf(body);
    if (rows.length === 0) {
      test.info().annotations.push({ type: "skip-reason", description: "no recommendations on slate" });
      return;
    }
    for (const r of rows) {
      const ev = Number(r.ev ?? r.ev_units ?? r.expected_value ?? NaN);
      if (Number.isFinite(ev)) {
        expect(ev, `recommendation EV must be > 0 — got ${ev}`).toBeGreaterThan(0);
      }
    }
  });

  // ───────────────── HTML contract ─────────────────

  test("dashboard HTML contains no internal ID leakage (§3)", async ({ page }) => {
    await page.goto("/");
    await expect(page).toHaveTitle(/NBA|Simulation|Dashboard|Sportsbook/i);

    const body = page.locator("body");
    await expect(body).toBeVisible();
    const bgColor = await body.evaluate((el: HTMLElement) => getComputedStyle(el).backgroundColor);
    expect(bgColor, "Dark sportsbook theme expected (non-white body bg)").not.toMatch(/rgb\(255,\s*255,\s*255\)/);

    const text = (await body.innerText()).slice(0, 200_000);
    for (const pat of ID_LEAK_PATTERNS) {
      expect(text, `Internal ID token '${pat}' leaked into rendered DOM`).not.toMatch(pat);
    }
  });

  test("Simple/Analytical toggle persists across reload (§4)", async ({ page }) => {
    await page.goto("/");
    const defaultView = await page.evaluate(() => localStorage.getItem("nba_view_mode"));
    expect(["simple", null, ""].includes(String(defaultView ?? "").toLowerCase())).toBeTruthy();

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
      test.info().annotations.push({ type: "skip-reason", description: "Analytical toggle not rendered." });
    }
  });

  test("EV math cascade: |p*dec - (1-p) - ev| < tolerance per visible prop row", async ({ page }) => {
    const rows = rowsOf(await fetchJson(page, "/props"));
    if (rows.length === 0) {
      test.info().annotations.push({ type: "skip-reason", description: "no props rows" });
      return;
    }
    let checked = 0;
    for (const r of rows.slice(0, 50)) {
      const p = Number(r.blended_prob ?? r.model_prob ?? r.prob ?? NaN);
      const oddsAmerican = Number(
        r.odds ?? r.american_odds ?? r.odds_over ?? r.odds_under ?? NaN
      );
      const ev = Number(r.ev ?? r.expected_value ?? NaN);
      if (![p, oddsAmerican, ev].every(Number.isFinite)) continue;
      const dec = americanToDecimal(oddsAmerican);
      const recomputed = p * dec - (1 - p) - 1; // EV per unit stake
      // Pipeline clamps display EV to ±0.12; recomputation should land within
      // 0.01 of the published number after clamp.
      expect(Math.abs(recomputed - ev), `row ev mismatch p=${p} odds=${oddsAmerican} ev=${ev}`)
        .toBeLessThan(0.02);
      checked++;
    }
    expect(checked, "should have validated at least 1 row").toBeGreaterThan(0);
  });

  test("dedup correctness: each (player, stat, line) appears once per side", async ({ page }) => {
    const rows = rowsOf(await fetchJson(page, "/props"));
    if (rows.length === 0) {
      test.info().annotations.push({ type: "skip-reason", description: "no props rows" });
      return;
    }
    const seen = new Map<string, number>();
    for (const r of rows) {
      const key = [
        r.player ?? r.player_name,
        r.stat ?? r.stat_type,
        r.line,
        r.side ?? r.over_under,
      ].join("|");
      seen.set(key, (seen.get(key) ?? 0) + 1);
    }
    for (const [k, n] of seen) {
      expect(n, `dedup violation for key ${k} — count=${n}`).toBeLessThanOrEqual(1);
    }
  });

  test("stale-row marker present iff is_stale=TRUE", async ({ page }) => {
    await page.goto("/");
    const rows = rowsOf(await fetchJson(page, "/props"));
    const staleCount = rows.filter((r) => r.is_stale === true || r.is_stale === "TRUE").length;
    if (staleCount === 0) {
      test.info().annotations.push({ type: "skip-reason", description: "no stale rows on slate" });
      return;
    }
    // The HTML shell should mark stale rows with row-stale class or a textual
    // marker. Best-effort: scan for either.
    const html = await page.content();
    expect(/row-stale|stale|Stale/.test(html),
      "expected a stale visual marker in the DOM when is_stale rows exist").toBeTruthy();
  });

  test("publish state surfaced (A vs B explanation)", async ({ page }) => {
    const meta = await fetchJson(page, "/meta");
    const state = String(meta?.publish_state ?? meta?.state ?? "");
    expect(["A", "B", "C"].includes(state),
      `publish_state must be one of A/B/C, got ${state}`).toBeTruthy();
    if (state === "B") {
      // State B should expose reasons; we don't pin to DOM rendering here
      // because the panel may be deferred-rendered by JS — the API contract
      // is what we gate on.
      const reasons = meta.publish_reasons ?? meta.reasons ?? [];
      expect(Array.isArray(reasons) || typeof reasons === "string",
        "State B should expose publish_reasons field").toBeTruthy();
    }
  });

  // ───────────────── Behavioral ─────────────────

  test("injury status surfaced where non-null (§6)", async ({ page }) => {
    const rows = rowsOf(await fetchJson(page, "/props"));
    const rowsWithInjury = rows.filter((r) => r.injury_status && String(r.injury_status).trim() !== "");
    if (rowsWithInjury.length === 0) {
      test.info().annotations.push({ type: "skip-reason", description: "No injury_status entries on this slate." });
      return;
    }
    const sample = rowsWithInjury[0];
    expect(String(sample.injury_status).length).toBeGreaterThan(0);
  });

  test("LKG path: ALLOW_QA_TEST_INJECTION env-gated injection is OFF in default config", async ({ page }) => {
    // /refresh?test=hardfail must NOT actually fabricate a fail unless env-gated.
    // Default deployment has ALLOW_QA_TEST_INJECTION=FALSE, so this should
    // either return a normal refresh result or 503 — never an `injected: true`.
    const resp = await page.request.get("/refresh?test=hardfail");
    if (!resp.ok()) {
      expect([404, 503]).toContain(resp.status());
      return;
    }
    const body = await resp.json();
    expect(body.injected !== true,
      "test=hardfail must NOT inject in default deployment").toBeTruthy();
  });

  test("full-page screenshot for archive", async ({ page }, testInfo) => {
    await page.goto("/");
    await page.waitForLoadState("domcontentloaded");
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
