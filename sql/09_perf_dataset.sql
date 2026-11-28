-- 09_perf_dataset.sql — окрема база для дослідження індексів (після 01_schema.sql і 02_logic.sql).
-- Генерує 100 000 завдань: 200 БпЛА x 500 послідовних слотів по 12 годин (перетинів немає).
SET search_path = uav_plan, public;
ALTER TABLE missions DISABLE TRIGGER USER;           -- лише для швидкого масового завантаження

INSERT INTO uav_models (model_name, manufacturer, category, purpose_class, max_flight_min, max_range_km, max_altitude_m)
VALUES ('PM1','Perf','multirotor','fpv',40,10,500), ('PM2','Perf','fixed_wing','recon',100,50,3000);
INSERT INTO mission_types (code, name, requires_permit)
VALUES ('STRIKE','Ударне',true), ('RECON','Розвідувальне',false), ('DROP','Скидання вантажу',true),
       ('FPV','FPV',false), ('INTERCEPT','Перехоплення',true), ('RELAY','Ретрансляція',false);
INSERT INTO airspace_zones (code, name, zone_class, max_altitude_m) VALUES ('PZ1','Perf zone','open',400);
INSERT INTO routes (zone_id, route_name, planned_altitude_m) SELECT 1, 'PR' || g, 100 FROM generate_series(1, 20) g;
INSERT INTO uavs (model_id, serial_number, call_sign, commissioned_on)
SELECT 1 + g % 2, 'PSN-' || g, 'PK-' || g, date '2024-01-01' FROM generate_series(1, 200) g;
INSERT INTO operators (full_name, license_number, license_category, license_valid_until)
SELECT 'Оператор ' || g, 'PL-' || g, 'basic', date '2030-12-31' FROM generate_series(1, 200) g;

INSERT INTO missions (mission_type_id, route_id, uav_id, operator_id, planned_start, planned_end, status)
SELECT 1 + n % 6, 1 + n % 20, 1 + n % 200, 1 + n % 200,
       timestamptz '2025-01-01 00:00+00' + (n / 200) * interval '12 hours',
       timestamptz '2025-01-01 00:00+00' + (n / 200) * interval '12 hours' + interval '3 hours',
       CASE WHEN n / 200 >= 495 THEN CASE WHEN n % 2 = 0 THEN 'planned' ELSE 'approved' END
            WHEN n % 40 = 0 THEN 'failed' WHEN n % 50 = 0 THEN 'cancelled' ELSE 'completed' END
FROM generate_series(0, 99999) n;
ALTER TABLE missions ENABLE TRIGGER USER;
ANALYZE;
SELECT count(*) AS missions, pg_size_pretty(pg_total_relation_size('uav_plan.missions')) AS total_size FROM missions;
