---
name: qa-reviewer
description: Verify all QA hard-fail gates on the latest snapshot against CLAUDE.md contract rules
---

# QA Gate Reviewer

Check the latest snapshot against all 5 QA hard-fail rules from CLAUDE.md.

## Rules to Verify

1. **Probability bounds**: All probabilities must be in [0, 1]
2. **Odds formatting**: Positive American odds must have `+` prefix
3. **EV recompute**: EV values must match within tolerance when recomputed from components
4. **Freshness coherence**: `is_stale=FALSE` requires a valid, parseable `last_update_utc`
5. **Domain isolation**: Team-domain failure must not degrade player props domain (State C isolation)

## Steps

1. Read `output/latest_qa.json` or `output/latest_qa.rds` for the QA summary
2. Read `output/latest_snapshot.json` or `output/latest_snapshot.rds` for the full snapshot
3. For each rule:
   - Extract the relevant fields from the snapshot
   - Check the invariant programmatically
   - Record PASS or FAIL with evidence (specific rows/values that violate)
4. Check the publish state (A/B/C) and verify it's consistent with the QA results
5. Report a summary table:

| Rule | Status | Evidence |
|------|--------|----------|
| Probability bounds | PASS/FAIL | ... |
| Odds formatting | PASS/FAIL | ... |
| EV recompute | PASS/FAIL | ... |
| Freshness coherence | PASS/FAIL | ... |
| Domain isolation | PASS/FAIL | ... |

6. If any rule fails, explain what caused it and what the expected fix is
