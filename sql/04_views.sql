-- 04_views.sql — представлення
SET search_path = uav_plan, public;

-- Розклад завдань (без персональних даних ліцензій) — для планувальників і аналітиків.
CREATE OR REPLACE VIEW v_mission_schedule AS
SELECT m.id, m.mission_code, mt.name AS mission_type, r.route_name, z.code AS zone_code,
       u.call_sign, um.purpose_class, o.full_name AS operator_name, m.planned_start, m.planned_end, m.status
FROM missions m
JOIN mission_types mt ON mt.id = m.mission_type_id
JOIN routes r         ON r.id  = m.route_id
JOIN airspace_zones z ON z.id  = r.zone_id
JOIN uavs u           ON u.id  = m.uav_id
JOIN uav_models um    ON um.id = u.model_id
JOIN operators o      ON o.id  = m.operator_id;

-- Використання БпЛА: кількість завдань, фактичний наліт за результатами.
CREATE OR REPLACE VIEW v_uav_utilization AS
SELECT u.id AS uav_id, u.call_sign, u.status, mo.model_name, mo.purpose_class,
       count(m.id) FILTER (WHERE m.status <> 'cancelled')  AS missions_total,
       count(m.id) FILTER (WHERE m.status = 'completed')   AS missions_completed,
       COALESCE(round(sum(extract(epoch FROM (r.actual_end - r.actual_start)) / 3600.0)::numeric, 2), 0) AS flown_hours,
       COALESCE(sum(r.distance_flown_km), 0) AS flown_km
FROM uavs u
JOIN uav_models mo ON mo.id = u.model_id
LEFT JOIN missions m ON m.uav_id = u.id
LEFT JOIN mission_results r ON r.mission_id = m.id
GROUP BY u.id, u.call_sign, u.status, mo.model_name, mo.purpose_class;

-- Завантаженість операторів (лише агрегати, без номерів ліцензій).
CREATE OR REPLACE VIEW v_operator_load AS
SELECT o.id AS operator_id, o.full_name, o.license_category,
       count(m.id) FILTER (WHERE m.status <> 'cancelled') AS missions_total,
       count(m.id) FILTER (WHERE m.status IN ('planned','approved','in_progress')) AS missions_open
FROM operators o LEFT JOIN missions m ON m.operator_id = o.id
GROUP BY o.id, o.full_name, o.license_category;

-- Матеріалізована статистика по місяцях і типах завдань.
CREATE MATERIALIZED VIEW mv_monthly_mission_stats AS
SELECT date_trunc('month', m.planned_start AT TIME ZONE 'UTC')::date AS month,
       mt.code AS mission_type,
       count(*) AS missions,
       count(*) FILTER (WHERE m.status = 'completed') AS completed,
       round(100.0 * count(*) FILTER (WHERE m.status = 'completed') / count(*), 1) AS completed_pct
FROM missions m JOIN mission_types mt ON mt.id = m.mission_type_id
WHERE m.status <> 'cancelled'
GROUP BY 1, 2;
CREATE UNIQUE INDEX ux_mv_monthly ON mv_monthly_mission_stats(month, mission_type);
