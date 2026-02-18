# UI Output Standards

**Date**: 2026-02-16

---

## Hard Rules

### 1. No Internal IDs in User-Facing Output

The following columns must NEVER appear in rendered HTML, GT tables, or display data frames:
- `game_id`
- `player_id`
- `event_id`

**Enforcement**: `.strip_id_cols()` is called on all display paths:
- `render_table_gt()` — GT table rendering (guard added)
- `.render_df_table_html()` — HTML table rendering
- Per-table stripping at NBAmarket.R:1046-1049

**Regression test**: `test-ui-id-enforcement.R` validates:
- `.strip_id_cols()` removes all 3 ID columns
- No 32-character hex patterns survive stripping
- No `ply_` or `evt_` prefixed strings in output
- GT rendered HTML contains no leaked IDs

### 2. Column Display Names

All columns use human-readable display names via `.col_display_names` mapping (NBAmarket.R:793-825).

Key mappings:
| Internal Name | Display Name |
|--------------|-------------|
| player_name | Player |
| stat_type | Stat |
| line | Line |
| blended_prob_over | Model P(Over) |
| market_prob_over | Market P(Over) |
| ev | Expected Value |
| edge | Edge |
| kelly_fraction | Kelly % |
| stake_usd | Stake ($) |
| over_odds | Over Odds |
| under_odds | Under Odds |

Fallback: if a column isn't in the mapping, the raw name is used (prevents blank headers).

### 3. Team Display

- Full team names for primary display (e.g., "Oklahoma City Thunder")
- 3-letter abbreviations for compact views and search (e.g., "OKC")
- Conversion: `nba_team_to_abbrev()` from nba_utils.R
- Never show internal team IDs or numeric franchise codes

### 4. HTML Escaping

All user-visible strings are escaped via `.escape_html()` (NBAmarket.R:381-388):
- `data-sort` attributes
- Table headers
- Tooltip text
- Cell content (via `.sanitize_unknown_strings()`)

### 5. Numeric Formatting

| Type | Format | Example |
|------|--------|---------|
| Probability | Percent, 1 decimal | 52.3% |
| EV / Edge | 3 decimal places | 0.045 |
| USD amounts | Currency, 2 decimals | $25.00 |
| Lines | 1 decimal | 22.5 |
| Odds | Integer American | -110, +150 |

### 6. Source Tagging

Synthetic data is always marked:
- `bookmaker = "synthetic"` in prop line tables
- `source = "synthetic_historical"` in backtest CSV
- Visual indicator in HTML output when synthetic data is present

---

## Testing

All standards enforced by automated tests:
- `test-ui-id-enforcement.R` — ID leak prevention (8 tests)
- `test-market.R` — Column display names, HTML rendering
- `test-team-constraint.R` — Team name handling in resolution
