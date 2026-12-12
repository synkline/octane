"""Phase 7: isolated real PostgreSQL/PostGIS filtering and geographic contracts."""

from datetime import datetime, timedelta, timezone
import uuid

from fastapi.testclient import TestClient
import pytest
from sqlalchemy import event, text

from app.main import app
from app.api.v1.endpoints import stations as endpoint
from app.core.config import settings
from .test_station_contributions import station_api, payload, PETROL, DIESEL, LAT, LON

CNG = "00000000-0000-0000-0000-000000000003"
NOW = datetime(2026, 12, 10, 10, tzinfo=timezone.utc)


@pytest.mark.parametrize("params", [
    {"latitude": "nan"}, {"latitude": "inf"}, {"longitude": "-inf"},
    {"radius_m": 0}, {"radius_m": -1}, {"radius_m": 100001}, {"radius_m": "nan"},
    {"radius_m": "inf"}, {"q": "x" * 201}, {"fuel_type_id": "bad"},
    {"fuel_type_ids": "bad"}, {"availability_status": "FRESH"},
    {"verification": "COMMUNITY_ADDED"}, {"sort": "name"},
    {"limit": 0}, {"limit": 201}, {"limit": 1.5},
])
def test_invalid_discovery_parameters(params):
    with TestClient(app) as client:
        response = client.get("/api/v1/stations/nearby", params={"latitude": LAT, "longitude": LON} | params)
    assert response.status_code == 422, response.text
    assert "detail" in response.json()


@pytest.fixture
async def discovery(station_api, monkeypatch):
    client, headers, engine, _, *_ = station_api
    monkeypatch.setattr(endpoint, "utc_now", lambda: NOW)
    prefix = "Discovery " + uuid.uuid4().hex[:12]
    created = await client.post("/api/v1/stations", headers=headers,
        json=payload(name=prefix + " Alpha", brand="Partial Operator", address="Sector Twenty Nerul",
                     fuel_type_ids=[PETROL, CNG]))
    assert created.status_code == 201, created.text
    a = created.json()["id"]
    owner = created.json()["created_by"]
    b, c, outside = [str(uuid.uuid4()) for _ in range(3)]
    reports = {}
    async with engine.begin() as db:
        for id_, suffix, lat in [(b, "Beta", LAT), (c, "Gamma", LAT + .001), (outside, "Outside", 19.06)]:
            await db.execute(text("""INSERT INTO fuel_stations
                (id,name,operator,address,location,created_by,is_verified,verification_status)
                VALUES (:id,:name,'Discovery Operator','Nerul locality',
                  ST_SetSRID(ST_MakePoint(:lon,:lat),4326)::geography,:owner,:verified,:status)"""),
                dict(id=id_, name=prefix + " " + suffix, lon=LON, lat=lat, owner=owner,
                     verified=id_ == b, status="VERIFIED" if id_ == b else "COMMUNITY_ADDED"))
            await db.execute(text("INSERT INTO station_fuel_types(station_id,fuel_type_id) VALUES (:id,:fuel)"),
                dict(id=id_, fuel=DIESEL if id_ == b else PETROL))
        for station, fuel, status, age in [(a, PETROL, "AVAILABLE", 5), (a, CNG, "UNAVAILABLE", 10), (c, PETROL, "AVAILABLE", 420)]:
            report = str(uuid.uuid4())
            reports[(station, fuel)] = report
            await db.execute(text("""INSERT INTO availability_reports
                (id,station_id,user_id,reported_at,report_location,gps_accuracy_meters,
                 verification_distance_meters,verification_status)
                VALUES (:id,:station,:owner,:time,ST_SetSRID(ST_MakePoint(:lon,:lat),4326)::geography,5,0,'POSSIBLE')"""),
                dict(id=report, station=station, owner=owner, time=NOW-timedelta(minutes=age), lon=LON, lat=LAT))
            await db.execute(text("INSERT INTO availability_report_items(report_id,fuel_type_id,status) VALUES (:id,:fuel,:status)"),
                dict(id=report, fuel=fuel, status=status))

    async def get(**params):
        response = await client.get("/api/v1/stations/nearby", params=dict(latitude=LAT, longitude=LON, q=prefix) | params)
        assert response.status_code == 200, response.text
        return response.json()

    yield dict(client=client, headers=headers, engine=engine, get=get, a=a, b=b, c=c,
               outside=outside, reports=reports, prefix=prefix)
    # The owning synthetic profile and its stations/reports are removed by station_api.


@pytest.mark.parametrize("query,expected", [
    ("alpha", "a"), ("ALP", "a"), (" partial oper ", "a"),
    ("sector twenty", "a"), ("nerul", "all"), ("navi mumbai", "all"),
    ("", "all"), ("   ", "all"), ("%", "none"), ("_", "none"),
    ("' OR 1=1 --", "none"), ("not-a-real-station", "none"),
])
async def test_literal_partial_normalized_search(discovery, query, expected):
    data = await discovery["get"](q=query, radius_m=200)
    ids = {s["id"] for s in data["stations"]}
    # Fixtures are away from bootstrap seeds; 200m isolates these three stations.
    assert ids == ({discovery["a"]} if expected == "a" else
                   {discovery[k] for k in ["a", "b", "c"]} if expected == "all" else set())


@pytest.mark.parametrize("filters,keys", [
    ({}, ["a", "b", "c"]),
    ({"fuel_type_id": CNG}, ["a"]),
    ({"fuel_type_ids": [CNG, DIESEL]}, ["a", "b"]),
    ({"fuel_type_id": DIESEL, "fuel_type_ids": [CNG]}, ["a", "b"]),
    ({"availability_status": "AVAILABLE"}, ["a"]),
    ({"availability_status": "UNAVAILABLE"}, ["a"]),
    ({"availability_status": "UNKNOWN"}, ["b"]),
    ({"availability_status": "STALE"}, ["c"]),
    ({"fuel_type_ids": [CNG], "availability_status": "AVAILABLE"}, []),
    ({"fuel_type_ids": [CNG], "availability_status": "UNAVAILABLE"}, ["a"]),
    ({"fuel_type_ids": [DIESEL], "availability_status": "UNKNOWN"}, ["b"]),
    ({"fuel_type_ids": [CNG, DIESEL], "availability_status": "AVAILABLE"}, []),
    ({"fuel_type_ids": [PETROL, CNG], "availability_status": "AVAILABLE"}, ["a"]),
    ({"verification": "VERIFIED"}, ["b"]),
    ({"verification": "UNVERIFIED"}, ["a", "c"]),
    ({"verification": "UNVERIFIED", "availability_status": "AVAILABLE", "fuel_type_id": PETROL}, ["a"]),
    ({"verification": "VERIFIED", "fuel_type_id": CNG}, []),
])
async def test_combined_filters_are_public_and_fuel_correlated(discovery, filters, keys):
    data = await discovery["get"](**filters)
    assert {s["id"] for s in data["stations"]} == {discovery[k] for k in keys}
    assert data["evaluated_at"].endswith("Z")
    assert data["freshness_policy"] == dict(fresh_minutes=30, recent_hours=2, stale_hours=6)
    assert data["radius_m"] == 5000


@pytest.mark.parametrize("seconds,label,fresh", [
    (0, "FRESH", True), (1800, "FRESH", True), (1800.000001, "RECENT", False),
    (7200, "RECENT", False), (7200.000001, "AGING", False),
    (21600, "AGING", False), (21600.000001, "STALE", False), (-1, None, False),
])
async def test_freshness_boundaries_preserve_reported_state(discovery, seconds, label, fresh):
    report = discovery["reports"][(discovery["a"], CNG)]
    timestamp = NOW - timedelta(seconds=seconds)
    async with discovery["engine"].begin() as db:
        await db.execute(text("UPDATE availability_reports SET reported_at=:time WHERE id=:id"), dict(time=timestamp, id=report))
        await db.execute(text("UPDATE availability_report_items SET status='AVAILABLE' WHERE report_id=:id"), dict(id=report))
    data = await discovery["get"](fuel_type_id=CNG)
    fuel = next(f for f in data["stations"][0]["fuel_types"] if f["id"] == CNG)
    assert fuel["availability_status"] == "AVAILABLE"
    assert fuel["freshness"] == label
    assert datetime.fromisoformat(fuel["reported_at"].replace("Z", "+00:00")) == timestamp
    filtered = await discovery["get"](fuel_type_id=CNG, availability_status="AVAILABLE")
    assert bool(filtered["stations"]) == fresh
    async with discovery["engine"].connect() as db:
        assert await db.scalar(text("SELECT reported_at FROM availability_reports WHERE id=:id"), dict(id=report)) == timestamp


async def test_ineligible_report_is_unknown_and_missing_timestamp_is_null(discovery):
    report = discovery["reports"][(discovery["a"], CNG)]
    async with discovery["engine"].begin() as db:
        await db.execute(text("UPDATE availability_reports SET verification_status='MISMATCH' WHERE id=:id"), dict(id=report))
    data = await discovery["get"](fuel_type_id=CNG, availability_status="UNKNOWN")
    fuel = next(f for f in data["stations"][0]["fuel_types"] if f["id"] == CNG)
    assert fuel["availability_status"] == "UNKNOWN"
    assert fuel["freshness"] is None and fuel["reported_at"] is None
    assert not (await discovery["get"](fuel_type_id=CNG, availability_status="UNAVAILABLE"))["stations"]


async def test_explicit_unknown_report_and_unknown_without_reports(discovery):
    async with discovery["engine"].begin() as db:
        await db.execute(text("UPDATE availability_report_items SET status='UNKNOWN' WHERE report_id=:id"),
                         dict(id=discovery["reports"][(discovery["a"], CNG)]))
    data = await discovery["get"](availability_status="UNKNOWN")
    assert {s["id"] for s in data["stations"]} == {discovery["a"], discovery["b"]}
    b = next(s for s in data["stations"] if s["id"] == discovery["b"])
    assert b["fuel_types"][0]["reported_at"] is None


async def test_distance_ties_limits_scope_and_no_n_plus_one(discovery):
    statements = []
    def capture(conn, cursor, statement, parameters, context, executemany):
        statements.append(statement)
    event.listen(discovery["engine"].sync_engine, "before_cursor_execute", capture)
    try:
        data = await discovery["get"](limit=2)
        assert len(statements) == 2
        assert [s["id"] for s in data["stations"]] == sorted([discovery["a"], discovery["b"]])
        assert data["has_more"] is True and data["limit"] == 2
        assert all(s["distance_m"] < 1 for s in data["stations"])
        assert all(s["address"] and s["locality"] for s in data["stations"])
        statements.clear()
        filtered = await discovery["get"](fuel_type_id=PETROL, availability_status="STALE", limit=1)
        assert len(statements) == 3
        assert filtered["stations"][0]["id"] == discovery["c"]
        assert filtered["has_more"] is False
    finally:
        event.remove(discovery["engine"].sync_engine, "before_cursor_execute", capture)
    near = await discovery["get"](radius_m=100)
    assert {s["id"] for s in near["stations"]} == {discovery["a"], discovery["b"]}
    for radius in (50000, 50001, 100000):
        wide = await discovery["get"](radius_m=radius)
        assert wide["radius_m"] == radius
        assert wide["max_radius_m"] == 100000
        assert discovery["outside"] not in {s["id"] for s in wide["stations"]}
        assert [s["distance_m"] for s in wide["stations"]] == sorted(s["distance_m"] for s in wide["stations"])
    assert not (await discovery["get"](latitude=0, longitude=0))["stations"]


async def test_unknown_and_inactive_fuel_ids_rejected(discovery):
    for key in ["fuel_type_id", "fuel_type_ids"]:
        response = await discovery["client"].get("/api/v1/stations/nearby",
            params=dict(latitude=LAT, longitude=LON) | {key: str(uuid.uuid4())})
        assert response.status_code == 422
    inactive = str(uuid.uuid4())
    async with discovery["engine"].begin() as db:
        await db.execute(text("""INSERT INTO fuel_types(id, code, name, category, is_active)
            VALUES (:id,:code,'Inactive discovery test fuel','GAS',false)"""),
            dict(id=inactive, code="TEST_" + uuid.uuid4().hex[:20]))
    try:
        response = await discovery["client"].get("/api/v1/stations/nearby",
            params=dict(latitude=LAT, longitude=LON, fuel_type_id=inactive))
        assert response.status_code == 422
    finally:
        async with discovery["engine"].begin() as db:
            await db.execute(text("DELETE FROM fuel_types WHERE id=:id"), dict(id=inactive))


async def test_configurable_policy_uses_same_cutoff_for_filter_and_metadata(discovery, monkeypatch):
    monkeypatch.setattr(settings, "FRESHNESS_FRESH_MINUTES", 60)
    report = discovery["reports"][(discovery["a"], CNG)]
    async with discovery["engine"].begin() as db:
        await db.execute(text("UPDATE availability_reports SET reported_at=:time WHERE id=:id"),
                         dict(time=NOW-timedelta(minutes=45), id=report))
    data = await discovery["get"](fuel_type_id=CNG, availability_status="UNAVAILABLE")
    assert data["freshness_policy"]["fresh_minutes"] == 60
    fuel = next(f for f in data["stations"][0]["fuel_types"] if f["id"] == CNG)
    assert fuel["freshness"] == "FRESH"
    catalog = (await discovery["client"].get("/api/v1/fuel-types")).json()
    assert catalog["discovery_policy"]["fresh_minutes"] == 60
    assert catalog["discovery_policy"]["max_radius_m"] == 100000


async def test_created_station_and_new_report_are_discoverable_to_guests(station_api):
    client, headers, *_ = station_api
    created = await client.post("/api/v1/stations", headers=headers, json=payload(name="Newly Discoverable"))
    assert created.status_code == 201
    station = created.json()["id"]
    params = dict(latitude=LAT, longitude=LON, q="Newly Discoverable", fuel_type_id=PETROL)
    before = await client.get("/api/v1/stations/nearby", params=params | dict(availability_status="UNKNOWN"))
    assert [s["id"] for s in before.json()["stations"]] == [station]
    report = await client.post("/api/v1/reports/availability", headers=headers, json=dict(
        station_id=station, fuel_type_id=PETROL, availability_status="AVAILABLE", latitude=LAT, longitude=LON, gps_accuracy_meters=5))
    assert report.status_code == 201, report.text
    after = await client.get("/api/v1/stations/nearby", params=params | dict(availability_status="AVAILABLE"))
    assert [s["id"] for s in after.json()["stations"]] == [station]
    assert after.json()["stations"][0]["is_verified"] is False
    public = await client.get("/api/v1/stations/nearby", headers={"Authorization": "Bearer invalid"}, params=params)
    assert public.status_code == 200
