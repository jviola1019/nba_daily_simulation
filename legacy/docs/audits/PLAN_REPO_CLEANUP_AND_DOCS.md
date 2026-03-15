# Plan: Repository Cleanup and Documentation Consistency

Date: 2026-03-06  
Agent: 9

## Goal

Remove semantic drift between docs and production behavior; keep structure maintainable for 24/7 operation.

## Findings To Gather

1. Outdated README statements vs current policy/probability semantics.
2. Dead/legacy files that remain callable.
3. Duplicate helper definitions and conflicting naming.
4. Missing runbook guidance for skew/extremes incident response.

## Required Documentation Updates

- README section: canonical published probability by domain.
- README section: policy authority and domain-decoupled live semantics.
- Ops runbook: rerun drift triage checklist.
- Ops runbook: source fallback and health interpretation.
- Forensic audit index linking all `PLAN_*` and `AUDIT_*` docs.

## Cleanup Strategy

- Quarantine deprecated paths behind explicit legacy flags.
- Remove dead references only after parity tests pass.
- Consolidate duplicate helper logic into single canonical modules.

## Risks / Rollback

- Cleanup can break external scripts expecting legacy file/column names.
- Keep compatibility aliases during one release cycle with deprecation notes.

