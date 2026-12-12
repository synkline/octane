from datetime import datetime
from typing import List, Optional
import uuid
from pydantic import BaseModel, ConfigDict, Field, field_validator
from app.core.constants import AvailabilityStatus, StationVerificationStatus

class UserLocation(BaseModel):
    latitude: float = Field(..., ge=-90, le=90)
    longitude: float = Field(..., ge=-180, le=180)

class StationFuelAvailability(BaseModel):
    id: uuid.UUID
    name: str
    category: str
    availability_status: AvailabilityStatus
    freshness: Optional[str] = None
    reported_at: Optional[datetime] = None

class NearbyStationResponse(BaseModel):
    id: uuid.UUID
    name: str
    brand: str
    address: str = ""
    locality: str = ""
    latitude: float
    longitude: float
    distance_m: float
    verification_status: StationVerificationStatus
    is_verified: bool = False
    source: str = "LEGACY"
    fuel_types: List[StationFuelAvailability]

class NearbyStationsResponse(BaseModel):
    user_location: UserLocation
    radius_m: float
    stations: List[NearbyStationResponse]
    limit: int = 100
    has_more: bool = False
    evaluated_at: datetime | None = None
    freshness_policy: dict[str, int] = Field(default_factory=dict)
    max_radius_m: float = 100000
    default_radius_m: float = 5000


class StationCreate(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True, allow_inf_nan=False)

    name: str = Field(min_length=2, max_length=255)
    brand: str = Field(min_length=1, max_length=128)
    address: str = Field(min_length=3, max_length=1000)
    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)
    reporter_latitude: float = Field(ge=-90, le=90)
    reporter_longitude: float = Field(ge=-180, le=180)
    gps_accuracy_meters: float = Field(gt=0)
    fuel_type_ids: list[uuid.UUID] = Field(min_length=1, max_length=100)
    # Explicit acknowledgement of the actual server candidates, not a blanket bypass.
    confirmed_distinct_station_ids: list[uuid.UUID] = Field(default_factory=list, max_length=100)

    @field_validator("fuel_type_ids", "confirmed_distinct_station_ids")
    @classmethod
    def unique_ids(cls, value):
        if len(value) != len(set(value)):
            raise ValueError("Duplicate identifiers are not allowed")
        return value


class StationCreated(NearbyStationResponse):
    address: str
    created_by: uuid.UUID
    created_at: datetime
    updated_at: datetime


class DuplicateStationCandidate(BaseModel):
    id: uuid.UUID
    name: str
    brand: str
    address: str
    latitude: float
    longitude: float
    distance_m: float
    verification_status: StationVerificationStatus
    is_verified: bool
    source: str
    strength: str
    name_matches: bool
    brand_matches: bool
    blocks_creation: bool


class DuplicateStationsResponse(BaseModel):
    candidates: list[DuplicateStationCandidate]
