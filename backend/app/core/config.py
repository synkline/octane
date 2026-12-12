"""Application configuration management with Pydantic Settings."""

from pathlib import Path
import tempfile
from typing import List, Literal
from pydantic import Field, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict
from app.core.constants import (
    DEFAULT_DUPLICATE_WARNING_DISTANCE_M,
    DEFAULT_MAX_ACCEPTABLE_GPS_ACCURACY_M,
    DEFAULT_POSSIBLE_DISTANCE_M,
    DEFAULT_VERIFIED_DISTANCE_M,
    DEFAULT_SEARCH_RADIUS_M,
    NERUL_LATITUDE,
    NERUL_LONGITUDE,
    VerificationStatus,
)


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=(str(Path(__file__).resolve().parents[3] / ".env"), ".env"),
        env_file_encoding="utf-8",
        case_sensitive=True,
        extra="ignore"
    )

    # Application
    PROJECT_NAME: str = "Octane Fuel Platform"
    ENVIRONMENT: str = "development"
    DEBUG: bool = True
    API_V1_STR: str = "/api/v1"
    BACKEND_HOST: str = "0.0.0.0"
    BACKEND_PORT: int = 8000

    # PostgreSQL / PostGIS Database
    POSTGRES_SERVER: str = "localhost"
    POSTGRES_PORT: int = 5432
    POSTGRES_USER: str = "postgres"
    POSTGRES_PASSWORD: str = "postgres"
    POSTGRES_DB: str = "octane"
    DATABASE_URL: str = "postgresql+asyncpg://postgres:postgres@localhost:5432/octane"
    SYNC_DATABASE_URL: str = "postgresql://postgres:postgres@localhost:5432/octane"

    # Supabase Auth only. Empty configuration fails closed on protected routes.
    SUPABASE_URL: str = ""
    SUPABASE_JWT_ALGORITHM: Literal["ES256", "RS256", "HS256"] = "ES256"
    SUPABASE_JWT_AUDIENCE: str = "authenticated"
    # Backend only, needed exclusively for projects still using legacy HS256.
    SUPABASE_JWT_SECRET: str = ""

    # --------------------------------------------------------------------------
    # Configurable Geographic & Spatial Verification Thresholds (in meters)
    # --------------------------------------------------------------------------
    VERIFIED_DISTANCE_M: float = DEFAULT_VERIFIED_DISTANCE_M
    POSSIBLE_DISTANCE_M: float = DEFAULT_POSSIBLE_DISTANCE_M
    DUPLICATE_WARNING_DISTANCE_M: float = DEFAULT_DUPLICATE_WARNING_DISTANCE_M
    # Per-user accidental-repeat guard.
    DUPLICATE_REPORT_WINDOW_MINUTES: int = 5
    DEFAULT_SEARCH_RADIUS_M: float = Field(default=DEFAULT_SEARCH_RADIUS_M, gt=0, allow_inf_nan=False)
    MAX_SEARCH_RADIUS_M: float = Field(default=100000.0, gt=0, allow_inf_nan=False)
    MAX_ACCEPTABLE_GPS_ACCURACY_M: float = DEFAULT_MAX_ACCEPTABLE_GPS_ACCURACY_M

    # Station contribution policy is independent of availability-report rules.
    STATION_MAX_GPS_ACCURACY_M: float = Field(default=35.0, gt=0, allow_inf_nan=False)
    STATION_MAX_EFFECTIVE_DISTANCE_M: float = Field(default=150.0, gt=0, allow_inf_nan=False)
    STATION_DUPLICATE_STRONG_M: float = Field(default=30.0, gt=0, allow_inf_nan=False)
    STATION_DUPLICATE_REVIEW_M: float = Field(default=100.0, gt=0, allow_inf_nan=False)
    # Approximate development rectangle, NOT an administrative Nerul boundary.
    # The bounded OSM pilot reuses it; review geography before expanding the pilot.
    STATION_SCOPE_SOUTH: float = Field(default=19.015, ge=-90, le=90, allow_inf_nan=False)
    STATION_SCOPE_NORTH: float = Field(default=19.055, ge=-90, le=90, allow_inf_nan=False)
    STATION_SCOPE_WEST: float = Field(default=72.995, ge=-180, le=180, allow_inf_nan=False)
    STATION_SCOPE_EAST: float = Field(default=73.035, ge=-180, le=180, allow_inf_nan=False)

    OSM_OVERPASS_ENDPOINT: str = "https://overpass-api.de/api/interpreter"
    OSM_USER_AGENT: str = "Octane-Nerul-Student-Pilot/0.1 (local administrative OSM import)"

    @model_validator(mode="after")
    def validate_station_policy(self):
        if self.STATION_SCOPE_SOUTH >= self.STATION_SCOPE_NORTH or self.STATION_SCOPE_WEST >= self.STATION_SCOPE_EAST:
            raise ValueError("Station development boundary must have ordered bounds")
        if self.STATION_DUPLICATE_STRONG_M > self.STATION_DUPLICATE_REVIEW_M:
            raise ValueError("Strong duplicate radius must not exceed review radius")
        return self

    # Local evidence storage is intended for development deployments. Docker Compose
    # mounts this path to a named volume so uploads survive backend container changes.
    IMAGE_STORAGE_DIR: str = str(Path(tempfile.gettempdir()) / "octane" / "uploads")
    IMAGE_MAX_FILE_SIZE_BYTES: int = 8 * 1024 * 1024
    IMAGE_MAX_PIXELS: int = 40_000_000
    IMAGE_ALLOWED_MIME_TYPES: List[str] = ["image/jpeg", "image/png", "image/webp"]

    # Initial Map Anchors (Nerul, Navi Mumbai)
    INITIAL_LATITUDE: float = NERUL_LATITUDE
    INITIAL_LONGITUDE: float = NERUL_LONGITUDE
    INITIAL_ZOOM: float = 14.0

    # Freshness Decay Time Windows
    FRESHNESS_FRESH_MINUTES: int = Field(default=30, gt=0)
    FRESHNESS_RECENT_HOURS: int = Field(default=2, gt=0)
    FRESHNESS_STALE_HOURS: int = Field(default=6, gt=0)

    @model_validator(mode="after")
    def validate_discovery_policy(self):
        if not 0 < self.DEFAULT_SEARCH_RADIUS_M <= self.MAX_SEARCH_RADIUS_M:
            raise ValueError("Default radius must be positive and within the maximum")
        if not self.FRESHNESS_FRESH_MINUTES <= self.FRESHNESS_RECENT_HOURS * 60 <= self.FRESHNESS_STALE_HOURS * 60:
            raise ValueError("Freshness windows must be ordered")
        return self

    # CORS
    CORS_ORIGINS: List[str] = [
        "http://localhost:3000",
        "http://localhost:8000",
        "http://127.0.0.1:8000",
    ]

    def calculate_effective_distance(self, raw_distance_m: float, gps_accuracy_m: float) -> float:
        """
        Calculate effective distance between a report/image and station, factoring in GPS accuracy.
        The effective distance is raw spheroidal distance minus the GPS inaccuracy radius,
        floored at 0.0m.
        """
        accuracy = max(0.0, gps_accuracy_m)
        return max(0.0, raw_distance_m - accuracy)

    def evaluate_verification_status(
        self, raw_distance_m: float, gps_accuracy_m: float
    ) -> VerificationStatus:
        """
        Determines verification status using the configured thresholds and factoring GPS accuracy:
        - VERIFIED: effective distance <= VERIFIED_DISTANCE_M
        - POSSIBLE: effective distance <= POSSIBLE_DISTANCE_M
        - MISMATCH: effective distance > POSSIBLE_DISTANCE_M
        """
        effective_dist = self.calculate_effective_distance(raw_distance_m, gps_accuracy_m)
        if effective_dist <= self.VERIFIED_DISTANCE_M:
            return VerificationStatus.VERIFIED
        elif effective_dist <= self.POSSIBLE_DISTANCE_M:
            return VerificationStatus.POSSIBLE
        return VerificationStatus.MISMATCH


settings = Settings()
