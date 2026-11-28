#!/bin/bash
# Сценарій конкурентного доступу: два незалежні підключення (psql). Запуск: bash 08_concurrency.sh <dbname>
DB=${1:-uav_kr}
P="psql -X -q -d $DB"
echo "=== Сценарій 1: два планувальники бронюють той самий БпЛА на перетинний час ==="
( $P <<'SQL'
SET search_path = uav_plan;
BEGIN;
SELECT 'A: INSERT REC-02 07:00-09:00' AS step, clock_timestamp()::time(2) AS t;
INSERT INTO missions(mission_type_id,route_id,uav_id,operator_id,planned_start,planned_end)
VALUES (2,1,2,4,'2026-12-20 07:00+00','2026-12-20 09:00+00');
SELECT pg_sleep(4);
SELECT 'A: COMMIT' AS step, clock_timestamp()::time(2) AS t;
COMMIT;
SQL
) &
sleep 1
( $P <<'SQL'
SET search_path = uav_plan;
BEGIN;
SET LOCAL lock_timeout = '30s';
SELECT 'B: INSERT REC-02 08:00-10:00 (чекає на A)' AS step, clock_timestamp()::time(2) AS t;
INSERT INTO missions(mission_type_id,route_id,uav_id,operator_id,planned_start,planned_end)
VALUES (2,1,2,5,'2026-12-20 08:00+00','2026-12-20 10:00+00');
SELECT 'B: INSERT виконано' AS step, clock_timestamp()::time(2) AS t;
ROLLBACK;
SQL
) 2>&1 &
wait
echo
echo "=== Сценарій 2: заземлення БпЛА під час затвердження завдання (FOR SHARE у тригері) ==="
( $P <<'SQL'
SET search_path = uav_plan;
BEGIN;
SELECT 'A: UPDATE uavs SET status=grounded (FPV-04)' AS step, clock_timestamp()::time(2) AS t;
UPDATE uavs SET status = 'grounded' WHERE id = 4;
SELECT pg_sleep(4);
SELECT 'A: COMMIT' AS step, clock_timestamp()::time(2) AS t;
COMMIT;
SQL
) &
sleep 1
( $P <<'SQL'
SET search_path = uav_plan;
BEGIN;
SET LOCAL lock_timeout = '30s';
SELECT 'B: INSERT завдання для FPV-04 — тригер чекає на A' AS step, clock_timestamp()::time(2) AS t;
INSERT INTO missions(mission_type_id,route_id,uav_id,operator_id,planned_start,planned_end)
VALUES (4,1,4,2,'2026-12-22 08:00+00','2026-12-22 09:00+00');
SELECT 'B: INSERT виконано' AS step, clock_timestamp()::time(2) AS t;
ROLLBACK;
SQL
) 2>&1 &
wait
# повернення стану для відтворюваності
$P -c "UPDATE uav_plan.uavs SET status='active' WHERE id=4"
