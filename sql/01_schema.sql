-- 01_schema.sql — структура БД планування польотних завдань БпЛА (PostgreSQL)
-- Класи призначення: strike (ударні), recon (розвідувальні), drop (скидальні), fpv (FPV), interceptor (перехоплювачі), relay (ретранслятори).
-- База містить лише дані планування й обліку; відомостей про цілі, боєприпаси чи тактику не зберігає.
-- Запуск у порожній базі даних від імені власника (superuser або власник БД).
CREATE EXTENSION IF NOT EXISTS btree_gist;

DROP SCHEMA IF EXISTS uav_plan CASCADE;
CREATE SCHEMA uav_plan;
SET search_path = uav_plan, public;

-- ---------- Довідники ----------
CREATE TABLE uav_models (
    id             integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    model_name     text         NOT NULL UNIQUE CHECK (btrim(model_name) <> ''),
    manufacturer   text         NOT NULL CHECK (btrim(manufacturer) <> ''),
    category       text         NOT NULL CHECK (category IN ('multirotor','fixed_wing','vtol')),
    purpose_class  text         NOT NULL CHECK (purpose_class IN ('strike','recon','drop','fpv','interceptor','relay')),
    max_flight_min integer      NOT NULL CHECK (max_flight_min > 0),
    max_range_km   numeric(6,1) NOT NULL CHECK (max_range_km > 0),
    max_altitude_m integer      NOT NULL CHECK (max_altitude_m > 0),
    payload_kg     numeric(5,2) NOT NULL DEFAULT 0 CHECK (payload_kg >= 0)
);

CREATE TABLE mission_types (
    id              integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code            text    NOT NULL UNIQUE CHECK (code = upper(btrim(code))),
    name            text    NOT NULL CHECK (btrim(name) <> ''),
    requires_permit boolean NOT NULL DEFAULT false
);

-- Сумісність: які класи БпЛА допускаються до якого типу завдання (зв'язок M:N)
CREATE TABLE mission_type_classes (
    mission_type_id integer NOT NULL REFERENCES mission_types(id) ON DELETE CASCADE,
    purpose_class   text    NOT NULL CHECK (purpose_class IN ('strike','recon','drop','fpv','interceptor','relay')),
    PRIMARY KEY (mission_type_id, purpose_class)
);

CREATE TABLE airspace_zones (
    id              integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    parent_zone_id  integer REFERENCES airspace_zones(id) ON DELETE RESTRICT,
    code            text    NOT NULL UNIQUE CHECK (btrim(code) <> ''),
    name            text    NOT NULL CHECK (btrim(name) <> ''),
    zone_class      text    NOT NULL CHECK (zone_class IN ('open','restricted','controlled','prohibited')),
    max_altitude_m  integer NOT NULL CHECK (max_altitude_m > 0),
    CHECK (parent_zone_id IS DISTINCT FROM id)
);

-- ---------- Ресурси ----------
CREATE TABLE uavs (
    id                integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    model_id          integer      NOT NULL REFERENCES uav_models(id) ON DELETE RESTRICT,
    serial_number     text         NOT NULL UNIQUE CHECK (btrim(serial_number) <> ''),
    call_sign         text         NOT NULL UNIQUE CHECK (btrim(call_sign) <> ''),
    status            text         NOT NULL DEFAULT 'active'
                      CHECK (status IN ('active','maintenance','grounded','decommissioned')),
    total_flight_hours numeric(8,2) NOT NULL DEFAULT 0 CHECK (total_flight_hours >= 0),
    commissioned_on   date         NOT NULL
);

CREATE TABLE operators (
    id                  integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name           text    NOT NULL CHECK (btrim(full_name) <> ''),
    license_number      text    NOT NULL UNIQUE,
    license_category    text    NOT NULL CHECK (license_category IN ('basic','advanced','instructor')),
    license_valid_until date    NOT NULL,
    is_active           boolean NOT NULL DEFAULT true
);

-- ---------- Маршрути ----------
CREATE TABLE routes (
    id                integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    zone_id           integer      NOT NULL REFERENCES airspace_zones(id) ON DELETE RESTRICT,
    route_name        text         NOT NULL UNIQUE CHECK (btrim(route_name) <> ''),
    planned_altitude_m integer     NOT NULL CHECK (planned_altitude_m > 0),
    distance_km       numeric(7,2) NOT NULL DEFAULT 0 CHECK (distance_km >= 0)  -- похідне, підтримується тригером
);

CREATE TABLE route_waypoints (
    route_id   integer       NOT NULL REFERENCES routes(id) ON DELETE CASCADE,
    seq_no     integer       NOT NULL CHECK (seq_no > 0),
    latitude   numeric(9,6)  NOT NULL CHECK (latitude  BETWEEN -90  AND 90),
    longitude  numeric(9,6)  NOT NULL CHECK (longitude BETWEEN -180 AND 180),
    altitude_m integer       NOT NULL CHECK (altitude_m >= 0),
    PRIMARY KEY (route_id, seq_no)
);

-- ---------- Операційні таблиці ----------
CREATE SEQUENCE mission_code_seq;
CREATE SEQUENCE permit_number_seq;

CREATE TABLE missions (
    id              bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    mission_code    text        NOT NULL UNIQUE
                    DEFAULT ('M-' || to_char(nextval('uav_plan.mission_code_seq'), 'FM0000000')),
    mission_type_id integer     NOT NULL REFERENCES mission_types(id) ON DELETE RESTRICT,
    route_id        integer     NOT NULL REFERENCES routes(id)        ON DELETE RESTRICT,
    uav_id          integer     NOT NULL REFERENCES uavs(id)          ON DELETE RESTRICT,
    operator_id     integer     NOT NULL REFERENCES operators(id)     ON DELETE RESTRICT,
    planned_start   timestamptz NOT NULL,
    planned_end     timestamptz NOT NULL,
    status          text        NOT NULL DEFAULT 'planned'
                    CHECK (status IN ('planned','approved','in_progress','completed','cancelled','failed')),
    created_at      timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT ck_mission_period CHECK (planned_end > planned_start),
    -- BR03: один БпЛА не може мати два перетинні завдання
    CONSTRAINT ex_mission_uav_overlap EXCLUDE USING gist
        (uav_id WITH =, tstzrange(planned_start, planned_end) WITH &&) WHERE (status <> 'cancelled'),
    -- BR04: один оператор не може виконувати два перетинні завдання
    CONSTRAINT ex_mission_operator_overlap EXCLUDE USING gist
        (operator_id WITH =, tstzrange(planned_start, planned_end) WITH &&) WHERE (status <> 'cancelled')
);

CREATE TABLE flight_permits (
    id               integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    mission_id       bigint      NOT NULL REFERENCES missions(id) ON DELETE RESTRICT,
    permit_number    text        NOT NULL UNIQUE
                     DEFAULT ('P-' || to_char(nextval('uav_plan.permit_number_seq'), 'FM0000000')),
    issuing_authority text,
    valid_from       timestamptz NOT NULL,
    valid_to         timestamptz NOT NULL,
    status           text        NOT NULL DEFAULT 'requested'
                     CHECK (status IN ('requested','granted','rejected','expired')),
    requested_at     timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT ck_permit_period CHECK (valid_to > valid_from),
    CONSTRAINT ck_permit_authority CHECK (status NOT IN ('granted','rejected') OR issuing_authority IS NOT NULL)
);

CREATE TABLE mission_results (
    mission_id            bigint PRIMARY KEY REFERENCES missions(id) ON DELETE RESTRICT,
    actual_start          timestamptz  NOT NULL,
    actual_end            timestamptz  NOT NULL,
    distance_flown_km     numeric(7,2) NOT NULL CHECK (distance_flown_km >= 0),
    max_altitude_reached_m integer     NOT NULL CHECK (max_altitude_reached_m >= 0),
    outcome               text         NOT NULL CHECK (outcome IN ('success','partial','aborted','failed')),
    notes                 text,
    CONSTRAINT ck_result_period CHECK (actual_end > actual_start)
);

CREATE TABLE mission_status_log (
    id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    mission_id  bigint      NOT NULL REFERENCES missions(id) ON DELETE RESTRICT,
    old_status  text,
    new_status  text        NOT NULL,
    changed_by  text        NOT NULL,
    changed_at  timestamptz NOT NULL DEFAULT clock_timestamp()
);

-- ---------- Індекси під зовнішні ключі та типові вибірки ----------
CREATE INDEX idx_uavs_model          ON uavs(model_id);
CREATE INDEX idx_routes_zone         ON routes(zone_id);
CREATE INDEX idx_missions_route      ON missions(route_id);
CREATE INDEX idx_missions_type       ON missions(mission_type_id);
CREATE INDEX idx_permits_mission     ON flight_permits(mission_id);
CREATE INDEX idx_status_log_mission  ON mission_status_log(mission_id);
