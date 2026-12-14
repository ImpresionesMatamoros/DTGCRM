# Manufacturing Studio — iterative catalog learning protocol
Owner direction: each new supplier catalog is an architecture test, not a one-off ingestion. Re-evaluate the whole design after each catalog and implement the smallest sound structural refactor; do not preserve an inadequate model just because it was implemented earlier. Never discard real records, credentials, approved costs, or working integrations when refactoring.

## Each cycle
1. Identify current public supplier sources, dates, scope, identifiers, units, tiers, specifications, variants, photographs, conditions and gaps. Store provenance; use internal reference IDs when real supplier SKUs are not published.
2. Map source data to the current model, deliberately look for unsupported or misrepresented structures. Separate a physical blank, a source-specific price group, a purchasable variant, an offer and a finished-product recipe.
3. Revisit foundations including ingestion, schema, UI, calculations, permissions, and future Product Engine integration. Generalize where there is evidence; avoid a custom feature for every supplier.
4. Implement versioned changes in staging, preserve existing data, keep source prices distinct from approved USD production costs, do not invent FX or landed costs, and don't convert missing values to zero.
5. Import only grounded records. Preserve discrepancies/ranges and source metadata. Use review status when details are unclear. Do not assert completeness without reconciliation against source inventory.
6. Verify row counts, duplicate prevention, RLS, recipe recalculation, absence of unintended approved costs, and UI access where feasible. Deploy to staging and report exact results, blockers, and next improvements.
7. Save an iteration record with source links, schema deltas, unresolved gaps and tests. No production CRM changes without separate authorization.

## Cycle 01 — Forprint
- Eight source records, 85 source models, 196 grouped variants, 392 original price observations; all verified by SQL.
- New supplier-price table: price kind, minimum quantity (nullable), currency, min/max, tax flags, date, source page, notes. Catalog can point to an original public source without implying that its binary was archived.
- Model codes are not individual SKUs. Internal compound references are marked reference-only. Published supplier prices are not USD purchase costs.
- New pricing view in Studio 0.2. Deployment e6f23864-8f75-4a60-8325-667206fdb6ff confirmed successful by hosting API. External browser access not independently verified.
- Remaining: exhaustive reconciliation across website and catalogs, exact individual color/size SKUs, variant images and binary PDF archive, validation of conflicting prices and approved landed costs. Public API and direct file downloads unavailable in this environment.
