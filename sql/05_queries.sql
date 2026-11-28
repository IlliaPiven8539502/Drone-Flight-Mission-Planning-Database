-- 05_queries.sql — SELECT-запити (Q01–Q19) та операції зміни (U01–U05)
SET search_path = uav_plan, public;
\pset null '∅'

\echo '--- Q01 Розклад майбутніх завдань (JOIN 6 таблиць)'
SELECT mission_code, mission_type, route_name, call_sign, purpose_class, planned_start, status
FROM v_mission_schedule WHERE planned_start >= '2026-11-14' ORDER BY planned_start LIMIT 6;

\echo '--- Q02 Оператори без жодного завдання (LEFT JOIN)'
SELECT o.full_name, o.is_active FROM operators o LEFT JOIN missions m ON m.operator_id = o.id WHERE m.id IS NULL;

\echo '--- Q03 Кількість завдань за статусами'
SELECT status, count(*) AS cnt FROM missions GROUP BY status ORDER BY cnt DESC;

\echo '--- Q04 Оператори з ≥4 завершеними завданнями (HAVING)'
SELECT o.full_name, count(*) AS completed
FROM missions m JOIN operators o ON o.id = m.operator_id
WHERE m.status = 'completed' GROUP BY o.full_name HAVING count(*) >= 4 ORDER BY completed DESC;

\echo '--- Q05 Підсумки за типами завдань (FILTER)'
SELECT mt.code, count(*) AS total,
       count(*) FILTER (WHERE m.status = 'completed') AS completed,
       count(*) FILTER (WHERE m.status = 'failed')    AS failed
FROM missions m JOIN mission_types mt ON mt.id = m.mission_type_id GROUP BY mt.code ORDER BY mt.code;

\echo '--- Q06 Завдання, для яких вимагається дозвіл, але виданого немає (NOT EXISTS)'
SELECT m.mission_code, m.status
FROM missions m JOIN mission_types mt ON mt.id = m.mission_type_id
WHERE mt.requires_permit AND m.status NOT IN ('cancelled')
  AND NOT EXISTS (SELECT 1 FROM flight_permits p WHERE p.mission_id = m.id AND p.status = 'granted');

\echo '--- Q07 Маршрути довші за середню довжину (підзапит з агрегатом)'
SELECT route_name, distance_km FROM routes WHERE distance_km > (SELECT avg(distance_km) FROM routes) ORDER BY distance_km DESC;

\echo '--- Q08 Останнє завдання кожного БпЛА (DISTINCT ON)'
SELECT DISTINCT ON (m.uav_id) u.call_sign, m.mission_code, m.planned_start, m.status
FROM missions m JOIN uavs u ON u.id = m.uav_id
WHERE m.status IN ('completed','failed') ORDER BY m.uav_id, m.planned_start DESC;

\echo '--- Q09 Рейтинг операторів за сумарною дальністю польотів (RANK)'
SELECT full_name, round(km, 1) AS km, rank() OVER (ORDER BY km DESC) AS pos
FROM (SELECT o.full_name, sum(r.distance_flown_km) AS km
      FROM mission_results r JOIN missions m ON m.id = r.mission_id JOIN operators o ON o.id = m.operator_id
      GROUP BY o.full_name) s ORDER BY pos;

\echo '--- Q10 Інтервал між послідовними завданнями БпЛА (LAG)'
SELECT call_sign, mission_code, planned_start,
       planned_start - lag(planned_end) OVER (PARTITION BY uav_id ORDER BY planned_start) AS gap
FROM (SELECT m.*, u.call_sign FROM missions m JOIN uavs u ON u.id = m.uav_id WHERE m.status <> 'cancelled') s
WHERE call_sign = 'STR-01' ORDER BY planned_start LIMIT 6;

\echo '--- Q11 Накопичувальна дальність польотів у часі (SUM OVER)'
SELECT m.mission_code, r.distance_flown_km,
       sum(r.distance_flown_km) OVER (ORDER BY m.planned_start) AS running_km
FROM mission_results r JOIN missions m ON m.id = r.mission_id ORDER BY m.planned_start LIMIT 6;

\echo '--- Q12 Ковзне середнє тривалості польоту, 3 останні польоти (рамка вікна)'
SELECT m.mission_code,
       round(extract(epoch FROM (r.actual_end - r.actual_start)) / 60) AS minutes,
       round(avg(extract(epoch FROM (r.actual_end - r.actual_start)) / 60)
             OVER (ORDER BY m.planned_start ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)) AS avg3
FROM mission_results r JOIN missions m ON m.id = r.mission_id ORDER BY m.planned_start LIMIT 6;

\echo '--- Q13 Ієрархія повітряного простору (рекурсивний CTE)'
WITH RECURSIVE tree AS (
    SELECT id, code, 0 AS depth, code::text AS path FROM airspace_zones WHERE parent_zone_id IS NULL
    UNION ALL
    SELECT z.id, z.code, t.depth + 1, t.path || ' > ' || z.code
    FROM airspace_zones z JOIN tree t ON z.parent_zone_id = t.id
) SELECT depth, path FROM tree ORDER BY path;

\echo '--- Q14 Оператори, ліцензія яких спливає протягом 60 днів від 2026-11-14 (CTE)'
WITH soon AS (SELECT * FROM operators WHERE is_active AND license_valid_until BETWEEN date '2026-11-14' AND date '2026-11-14' + 60)
SELECT s.full_name, s.license_valid_until, count(m.id) AS open_missions
FROM soon s LEFT JOIN missions m ON m.operator_id = s.id AND m.status IN ('planned','approved') GROUP BY s.full_name, s.license_valid_until;

\echo '--- Q15 Відсоток успішних завершень за місяцями (матеріалізоване представлення)'
SELECT month, sum(missions) AS missions, sum(completed) AS completed,
       round(100.0 * sum(completed) / sum(missions), 1) AS completed_pct
FROM mv_monthly_mission_stats GROUP BY month ORDER BY month;

\echo '--- Q16 Максимальна досягнута висота проти плану (JOIN + розрахунок)'
SELECT m.mission_code, r2.planned_altitude_m AS plan_alt, r.max_altitude_reached_m AS real_alt,
       r.max_altitude_reached_m - r2.planned_altitude_m AS diff
FROM mission_results r JOIN missions m ON m.id = r.mission_id JOIN routes r2 ON r2.id = m.route_id
WHERE r.max_altitude_reached_m > r2.planned_altitude_m ORDER BY diff DESC LIMIT 5;

\echo '--- Q17 Доступність БпЛА на інтервал (функція)'
SELECT u.call_sign, m.purpose_class, fn_uav_is_available(u.id, '2026-11-20 07:00+00', '2026-11-20 09:00+00') AS available
FROM uavs u JOIN uav_models m ON m.id = u.model_id ORDER BY u.id;

\echo '--- Q18 Завантаженість операторів на листопад 2026, години (функція)'
SELECT full_name, fn_operator_hours(id, '2026-11-01+00', '2026-12-01+00') AS hours FROM operators ORDER BY hours DESC;

\echo '--- Q19 Використання парку за класами призначення (GROUP BY за представленням)'
SELECT purpose_class, count(*) AS uavs, sum(missions_total) AS missions, sum(missions_completed) AS completed, sum(flown_hours) AS flown_hours
FROM v_uav_utilization GROUP BY purpose_class ORDER BY missions DESC;

-- ============ Операції зміни (у транзакції з відкатом для відтворюваності) ============
BEGIN;
\echo '--- U01 INSERT ... RETURNING: планування через fn_plan_mission'
SELECT fn_plan_mission(3, 5, 3, 2, '2026-12-01 08:00+00', '2026-12-01 10:00+00') AS new_mission_id;
\echo '--- U02 UPSERT: оновлення напрацювання за серійним номером'
INSERT INTO uavs (model_id, serial_number, call_sign, commissioned_on, total_flight_hours)
VALUES (1, 'SN-2026-1001', 'STR-01', '2024-03-15', 0)
ON CONFLICT (serial_number) DO UPDATE SET total_flight_hours = uavs.total_flight_hours + 1.5
RETURNING call_sign, total_flight_hours;
\echo '--- U03 UPDATE з підзапитом: продовження ліцензії'
UPDATE operators SET license_valid_until = license_valid_until + 365
WHERE license_valid_until < date '2027-01-01' AND is_active RETURNING full_name, license_valid_until;
\echo '--- U04 DELETE: видалення запитів на дозвіл для запланованих завдань'
DELETE FROM flight_permits WHERE status = 'requested'
  AND mission_id IN (SELECT id FROM missions WHERE status = 'planned') RETURNING permit_number, status;
ROLLBACK;
