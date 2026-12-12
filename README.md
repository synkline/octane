# Octane

Android student project for community fuel-station mapping and availability reporting in **Nerul, Navi Mumbai**. Flutter/Riverpod/MapLibre/Dio/GoRouter with FastAPI, SQLAlchemy, PostgreSQL/PostGIS, Alembic, Docker Compose and Supabase Auth. Local development, ₹0 services, Android only.

Phase 10 adds recoverable report/station submissions, PostgreSQL concurrency protection, durable account-specific photo retry, trusted administrator authorization, station/fuel review, community missing-fuel suggestions, reversible report/photo moderation and private audit history. Existing GPS, duplicate, freshness, catalog and ownership rules remain. No new dependencies, paid services or cloud deployment.

The bounded Phase 9 OpenStreetMap importer remains. The real Nerul import added **4 unverified stations and 1 CNG offering**; development has **8 stations**, preserving the four development seeds. Three imported stations have unknown offerings. The Phase 10 saved-snapshot repeat made zero changes. OSM mapping never establishes current stock or physical verification.

Existing public station Details, complete fuel availability, report history, photographic galleries and Profile contribution histories remain. Map/Nearby/history open Details; Details reuses map handoff and report workflows. Guests browse publicly; personal contributions require a verified user JWT. Known offerings start UNKNOWN. Unknown offerings are explained, do not match specific fuel filters and cannot receive an unestablished-fuel report.

Nearby search offers 50 km and 100 km radii, up to the backend's configured maximum (100 km by default). The default radius is still 5 km, and results remain limited to the Nerul pilot area. The map's empty-results card can be dismissed.

Current evidence: [Phase 10 implementation](PHASE_10_IMPLEMENTATION.md) and [mandatory Phase 10.5 testing plan](PHASE_10_5_TESTING_PLAN.md). [Phase 9](PHASE_9_IMPLEMENTATION.md), the [real OSM import report](OSM_NERUL_IMPORT_REPORT.md) and earlier implementation reports remain historical records. Current scope: [project context](PROJECT_CONTEXT.md) and [roadmap](PROJECT_PROGRESS_AND_ROADMAP.md). Physical acceptance for Phases 5.5–10 remains pending where recorded, alongside the [Nerul checklist](NERUL_PHYSICAL_ACCEPTANCE_CHECKLIST.md).

## Local setup

Configure `.env` from `.env.example` only on first setup. Keep existing configured files and database volumes. Supabase provides Auth only; business data and photo storage remain local. Use public/publishable Supabase credentials in Flutter, never a service-role key or backend JWT secret.

```powershell
docker compose up -d --build
docker compose exec -T backend alembic upgrade head
```

Back up an existing database before upgrading. Current revision **`20261210_04`** adds submission receipts, neutral moderation fields, suggestions/audit and the centrally eligible availability view. Development was backed up and upgraded; its original values/relationships were preserved. Fresh Docker volumes run the schema/seed scripts, then need Alembic. Existing volumes are never initialized again. Do not remove volumes to apply migrations.

Supabase setup: enable email/password signups, allow `io.octane.app://auth-callback/`, configure the matching JWT algorithm/project URL in the backend. See [Phase 5](PHASE_5_IMPLEMENTATION.md) for dashboard details. Empty Auth settings allow public browsing but disable protected operations.

From `mobile`:

```powershell
flutter pub get
flutter run --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co --dart-define=SUPABASE_CLIENT_KEY=YOUR_PUBLIC_KEY --dart-define=API_BASE_URL=http://10.0.2.2:8000/api/v1
```

For a physical Android phone use the laptop's reachable LAN/hotspot address. Existing debug builds permit HTTP; the phone also needs Internet for Supabase and map tiles. Keep private/local configuration out of Git. The current ignored `.local/mobile-defines.json` may instead be supplied with `--dart-define-from-file=../.local/mobile-defines.json`.

## Contribution workflow and API

Add → log in → enter name/operator/address → choose offered fuels → acquire precise GPS → tap MapLibre to position the station → review nearby candidates → explicitly confirm distinct candidates → create unverified station. The map refreshes and shows an amber outlined station; details explain that location/existence await review. Availability reports and optional owner-uploaded photo evidence retain their earlier workflow.

| API under `/api/v1` | Access |
|---|---|
| `GET /fuel-types` | Public active catalog, station and discovery policy |
| `GET /stations/duplicates` | Public nearby candidate review |
| `POST /stations` | User JWT, unverified COMMUNITY creation |
| `GET /stations/nearby` | Public search/fuel/state/trust/radius filters, distances and report age |
| `GET /stations/{id}` | Public full station/fuel state, freshness policy and counts |
| `GET /stations/{id}/reports` | Public eligible report history, optional fuel filter and bounded pages |
| `GET /stations/{id}/evidence` | Public paged gallery metadata with all associated fuel items |
| `POST /reports/availability` | User JWT, location-validated fuel report |
| `POST /reports/{id}/images` | Report owner's JWT |
| Station/report image lists and `GET /images/{id}` | Public sanitized community evidence |
| `GET/PATCH /users/me` | User JWT, own profile/display name |
| `GET /users/me/stats` | User JWT, own report/station/successful-photo counts |
| `GET /users/me/reports`, `/stations`, `/evidence` | User JWT, respective own contribution histories |
| `POST /stations/{id}/fuel-suggestions`, `GET /stations/{id}/fuel-suggestions/me` | User JWT, submit missing catalog fuel and read own review state |
| `/admin/stations`, `/admin/fuel-suggestions`, `/admin/reports`, `/admin/evidence`, `/admin/audit` | Trusted database ADMIN; bounded review and audited actions |

Swagger: `http://localhost:8000/api/v1/docs`. Health: `http://localhost:8000/health`.

Station contribution defaults: positive GPS accuracy ≤35 m, PostGIS effective distance `max(0, raw−accuracy)` ≤150 m, selected point within the configurable development rectangle `19.015–19.055 N, 72.995–73.035 E`. **This approximate rectangle is not an authoritative Nerul boundary.** Within 30 m, matching normalized name/operator blocks an obvious duplicate; other candidates through 100 m require explicit distinct-station confirmation. Distance alone is not identity. Transaction locks protect authoritative checks across community/OSM writes; new stations remain unverified.

Report and station POSTs accept optional UUID `Idempotency-Key`, scoped to user and operation. Same validated payload/key returns the original successful result; material changes conflict. Flutter preserves the exact dispatched payload/GPS/key after an uncertain timeout and offers manual retry. Receipts persist without automatic expiry. The duplicate window remains a separate rule. A process terminated before recovering the result ID loses the in-memory intention; no general offline report queue is included.

Availability-report thresholds remain separate and unchanged: ≤35 m GPS accuracy, VERIFIED ≤50 m effective distance, POSSIBLE ≤150 m, MISMATCH beyond, and the existing five-minute duplicate guard. Existing development seeds are examples; historical verification flags are not proof of field verification. Fresh seeds are unverified.

Nearby defaults to 5 km and uses straight-line geographic distances. Search `q` matches name/operator/address/city; repeated `fuel_type_ids` use ANY matching. Availability must match the same selected fuel. Available/Unavailable/Limited require FRESH reports; Unknown and Stale are separate choices. Existing windows remain FRESH ≤30 minutes, RECENT ≤2 hours, AGING ≤6 hours, then STALE. Last reports are not real-time guarantees. Station verification is independent of fuel state and age.

History/gallery pages use `limit` (default 20, max 100), `offset` (0–100000), deterministic newest-first timestamp/UUID order and `has_more`. New insertions can shift offset pages; refresh recovers a current list and Flutter suppresses duplicate IDs. Public history/images/counts/direct byte URLs exclude hidden content and ineligible parents. Hiding a latest report falls back to the latest remaining eligible report, or UNKNOWN. Private histories retain safe moderation labels/reasons and original submitted totals. Private visible state clears on logout/account change. Details needs no location permission to read.

Optional `STATION_*`, radius/freshness and `OSM_OVERPASS_ENDPOINT`/`OSM_USER_AGENT` settings remain in `.env.example`. Phase 10 adds no environment configuration, credentials, packages or infrastructure. Current revision is `20261210_04`.

## Pending photos and administrator review

Profile → Pending uploads restores account-specific failed photographs from Drift schema **1** and durable app-private image copies. Retry/discard is manual; successful upload clears the row/file. Logout hides items and the original account can recover them later; clearing app data/uninstall removes them. Missing files/permanently rejected uploads offer discard instead of uncontrolled retry. Report success remains independent of photo upload. Filesystem/SQL crash windows and the gap before durable queue insertion are documented in the implementation report.

Profile → Administrator review appears only for a backend-authorized ADMIN. The existing Flutter app provides station verification/revocation, fuel add/disable/reactivate, pending suggestion decisions, report/photo hide/restore and private audit review. Reasons/confirmation are required. Fuel suggestions need authentication and administrative review; they do not assert GPS presence or stock. New offerings start UNKNOWN unless an eligible historical report exists.

Roles come only from the trusted backend database. No real account was promoted during implementation. To deliberately provision an explicitly selected existing local profile, use the trusted local CLI:

```powershell
docker compose exec -T backend python -m scripts.manage_administrators list
docker compose exec -T backend python -m scripts.manage_administrators show --user-id EXISTING_LOCAL_USER_UUID
docker compose exec -T backend python -m scripts.manage_administrators grant --user-id EXPLICITLY_SELECTED_LOCAL_USER_UUID --reason "Authorized station review operator"
docker compose exec -T backend python -m scripts.manage_administrators revoke --user-id EXPLICITLY_SELECTED_LOCAL_USER_UUID --reason "Administrator access no longer needed"
```

See the [Phase 10 API/provisioning/retention report](PHASE_10_IMPLEMENTATION.md) for exact contracts. Never place privileged Supabase credentials in Flutter or grant roles from user metadata.

## Local OSM import

Only explicit local administrative commands can import; there is no public/mobile import route or automatic sync. Use the existing approximate Nerul rectangle. Review generated JSON/Markdown decisions before apply; nearby/overlapping candidates require review and are skipped. OSM type+ID is unique; existing UUIDs/contributions/verification are protected. Snapshot absence never deletes stations or fuel associations.

```powershell
# Fetch once, validate and save; no database connection.
docker compose exec -T backend python -m scripts.import_osm_stations --fetch-only --snapshot data/osm/nerul-snapshot.json
# Offline safe default (also supports --dry-run).
docker compose exec -T backend python -m scripts.import_osm_stations --input data/osm/nerul-snapshot.json --report-prefix data/osm/review
# Back up the target, review the plan, then explicitly apply safe candidates.
docker compose exec -T backend python -m scripts.import_osm_stations --input data/osm/nerul-snapshot.json --apply --expect-database octane --report-prefix data/osm/applied
```

Paths resolve under mounted `backend/`. The actual saved snapshot is `data/osm/nerul-2026-12-10.json`; no refetch is needed to reproduce this import. Generated snapshots/reports are ignored local evidence; synthetic fixtures are under `backend/tests/fixtures/osm`. Exit 0 = success, 2 = completed with rejected/conflicting records requiring review, 1 = failure (invalid CLI arguments use argparse usage/code 2). Apply additionally checks development/local target and prints proposed counts before writes. No interactive input is required.

Station data includes **© OpenStreetMap contributors**, [ODbL/source information](https://www.openstreetmap.org/copyright) and [license](https://opendatacommons.org/licenses/odbl/1-0/). Visible app database attribution supplements existing map-provider credit. Public use/distribution of adapted databases may trigger share-alike/database-offer obligations; see the Phase 9 licensing discussion before publication. Respect [Overpass shared-service guidance](https://dev.overpass-api.de/overpass-doc/en/preface/commons.html): bounded infrequent requests, reuse snapshots and no endpoint rotation to evade limits. The existing tile provider remains unchanged.

## Verification

Backend: **347 passed**, including **192 real PostgreSQL/PostGIS cases**, with **9 dedicated independent-session concurrency cases passed**. Flutter: **134 passed**, zero analysis issues; dependencies and Android debug build passed. Existing live development checks: **38 public/auth-rejection and 28 import-specific groups**. Isolated real HTTP authenticated/admin checks: **15 groups**, including explicit test-account CLI grant/revoke. PostGIS/concurrency are subsets of the backend total; live groups overlap. Phase 9 baseline: 298 backend / 144 PostGIS / 98 Flutter. Real Supabase administrator/Android acceptance remains pending.

```powershell
docker compose exec -T backend env TEST_DATABASE_URL=postgresql+asyncpg://postgres:postgres@db:5432/octane_phase6_test pytest -q -p no:cacheprovider --tb=short
docker compose exec -T backend env TEST_DATABASE_URL=postgresql+asyncpg://postgres:postgres@db:5432/octane_phase6_test pytest -q -p no:cacheprovider --tb=short -m postgis
docker compose exec -T backend env TEST_DATABASE_URL=postgresql+asyncpg://postgres:postgres@db:5432/octane_phase6_test pytest -q -p no:cacheprovider --tb=short -m concurrency
docker compose exec -T backend env TEST_DATABASE_URL=postgresql+asyncpg://postgres:postgres@db:5432/octane_phase6_test python -m tests.phase10_live_smoke
docker compose exec -T backend python -m tests.phase8_live_smoke
docker compose exec -T backend python -m tests.phase9_live_smoke
```

That command assumes a separate `octane_phase6_test` database initialized with both SQL scripts and migrated to head, as documented in the report. Never point integration fixtures at the development database.

From `mobile`:

```powershell
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
flutter build apk --debug --no-pub --dart-define-from-file=../.local/mobile-defines.json
```

APK: `mobile/build/app/outputs/flutter-apk/app-debug.apk` (**228,604,486 bytes**), built but not physically installed/tested in Phase 10. Native GPS/camera/gallery/restart/queue/account/admin/session/callback and actual Nerul station/fuel acceptance remain pending. Phase 10 source **100%**, phase including pending acceptance **95%**, overall **77%** under the established workstreams. [Phase 10.5](PHASE_10_5_TESTING_PLAN.md) is the mandatory next consolidated testing checkpoint: all **95 cases NOT RUN**. Phase 11 zero-cost deployment requires its reviewed acceptance; Phase 12 handles final deployed acceptance/standalone APK. Neither later phase nor a commit was started.
