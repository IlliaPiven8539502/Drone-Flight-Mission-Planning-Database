-- 07_tests.sql — функціональні, негативні та рольові перевірки. Уся перевірка виконується в одній
-- транзакції з ROLLBACK, тому дані бази не змінюються. Передумова: виконані скрипти 01–06.
\set ON_ERROR_STOP off
\pset null '∅'
BEGIN;
SET search_path = uav_plan, public;
CREATE TEMP TABLE test_log (code text, descr text, expected text, actual text, verdict text, message text);
GRANT ALL ON test_log TO PUBLIC;

CREATE FUNCTION pg_temp.t(p_code text, p_descr text, p_role text, p_sql text, p_expect text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_state text := '00000'; v_msg text := 'виконано без помилок';
BEGIN
    BEGIN
        IF p_role IS NOT NULL THEN EXECUTE format('SET LOCAL ROLE %I', p_role); END IF;
        EXECUTE p_sql;
        IF p_role IS NOT NULL THEN RESET ROLE; END IF;
    EXCEPTION WHEN OTHERS THEN
        v_state := SQLSTATE; v_msg := left(SQLERRM, 80);
    END;
    INSERT INTO pg_temp.test_log VALUES (p_code, p_descr, p_expect, v_state,
        CASE WHEN v_state = p_expect THEN 'PASS' ELSE 'FAIL' END, v_msg);
END $$;

-- Допоміжні вибірки ідентифікаторів (тести не залежать від конкретних номерів рядків)
SELECT (SELECT min(id) FROM missions WHERE status = 'planned')   AS pid,
       (SELECT min(id) FROM missions WHERE status = 'completed') AS cid,
       (SELECT min(id) FROM missions WHERE status = 'planned' AND mission_type_id = 5) AS permit_pid \gset

SELECT pg_temp.t('T01','Коректне планування розвідувального завдання (fn_plan_mission)',NULL,
  $q$SELECT fn_plan_mission(2,2,2,2,'2026-12-05 08:00+00','2026-12-05 10:00+00')$q$,'00000');
SELECT pg_temp.t('T02','Повторний серійний номер БпЛА',NULL,
  $q$INSERT INTO uavs(model_id,serial_number,call_sign,commissioned_on) VALUES (1,'SN-2026-1001','STR-99','2026-01-01')$q$,'23505');
SELECT pg_temp.t('T03','Перетин завдань одного БпЛА (інший оператор)',NULL,
  $q$INSERT INTO missions(mission_type_id,route_id,uav_id,operator_id,planned_start,planned_end) VALUES (2,1,2,5,'2026-11-14 07:00+00','2026-11-14 08:00+00')$q$,'23P01');
SELECT pg_temp.t('T04','Перетин завдань одного оператора (інший БпЛА)',NULL,
  $q$INSERT INTO missions(mission_type_id,route_id,uav_id,operator_id,planned_start,planned_end) VALUES (2,1,4,1,'2026-11-14 07:00+00','2026-11-14 08:00+00')$q$,'23P01');
SELECT pg_temp.t('T05','Видалення БпЛА, що має завдання',NULL,$q$DELETE FROM uavs WHERE id = 1$q$,'23503');
SELECT pg_temp.t('T06','Кінець завдання раніше за початок',NULL,
  $q$INSERT INTO missions(mission_type_id,route_id,uav_id,operator_id,planned_start,planned_end) VALUES (2,1,2,2,'2026-12-10 10:00+00','2026-12-10 09:00+00')$q$,'23514');
SELECT pg_temp.t('T07','Планування на БпЛА-перехоплювач у стані maintenance',NULL,
  $q$SELECT fn_plan_mission(5,1,6,2,'2026-12-11 08:00+00','2026-12-11 09:00+00')$q$,'UA002');
SELECT pg_temp.t('T08','Оператор із простроченою на дату ліцензією',NULL,
  $q$SELECT fn_plan_mission(2,1,2,3,'2026-12-20 08:00+00','2026-12-20 09:00+00')$q$,'UA001');
SELECT pg_temp.t('T09','Маршрут у забороненій зоні',NULL,
  $q$SELECT fn_plan_mission(2,6,2,2,'2026-12-12 08:00+00','2026-12-12 09:00+00')$q$,'UA003');
SELECT pg_temp.t('T10','Висота маршруту перевищує ліміт моделі FPV',NULL,
  $q$SELECT fn_plan_mission(4,7,4,2,'2026-12-13 08:00+00','2026-12-13 09:00+00')$q$,'UA003');
SELECT pg_temp.t('T11','Затвердження перехоплення без виданого дозволу',NULL,
  format($q$UPDATE missions SET status='approved' WHERE id = %s$q$, :permit_pid),'UA004');
SELECT pg_temp.t('T12','Недопустимий перехід planned → completed',NULL,
  format($q$UPDATE missions SET status='completed' WHERE id = %s$q$, :pid),'UA005');
SELECT pg_temp.t('T13','Зміна завершеного завдання',NULL,
  format($q$UPDATE missions SET planned_end = planned_end + interval '1 hour' WHERE id = %s$q$, :cid),'UA005');
SELECT pg_temp.t('T14','Результат для завдання не в стані in_progress',NULL,
  format($q$CALL proc_complete_mission(%s,'2026-11-22 23:00+00','2026-11-23 00:00+00',3,100,'success')$q$, :pid),'UA006');
SELECT pg_temp.t('T15','Видалення з журналу змін стану',NULL,$q$DELETE FROM mission_status_log$q$,'UA007');
SELECT pg_temp.t('T16','Аналітик: INSERT у missions','role_analyst',
  $q$INSERT INTO missions(mission_type_id,route_id,uav_id,operator_id,planned_start,planned_end) VALUES (2,1,2,2,'2026-12-14 08:00+00','2026-12-14 09:00+00')$q$,'42501');
SELECT pg_temp.t('T17','Аналітик: SELECT з таблиці operators','role_analyst',$q$SELECT license_number FROM operators$q$,'42501');
SELECT pg_temp.t('T18','Аналітик: SELECT з v_uav_utilization','role_analyst',$q$SELECT * FROM v_uav_utilization$q$,'00000');
SELECT pg_temp.t('T19','Пілот: прямий INSERT у mission_results','role_pilot',
  format($q$INSERT INTO mission_results VALUES (%s,now(),now()+interval '1 hour',1,1,'success',NULL)$q$, :pid),'42501');
SELECT pg_temp.t('T20','Планувальник: DELETE з missions','role_planner',
  format($q$DELETE FROM missions WHERE id = %s$q$, :pid),'42501');
SELECT pg_temp.t('T21','Планувальник: виклик fn_plan_mission (скидальний БпЛА)','role_planner',
  $q$SELECT fn_plan_mission(3,5,3,4,'2026-12-15 08:00+00','2026-12-15 10:00+00')$q$,'00000');
SELECT pg_temp.t('T22','Пілот: proc_start_mission для planned-завдання','role_pilot',
  format($q$CALL proc_start_mission(%s)$q$, :pid),'UA005');
SELECT pg_temp.t('T23','Клас БпЛА не допускається до типу завдання (ретрансляція на розвідувальному БпЛА)',NULL,
  $q$SELECT fn_plan_mission(6,1,2,2,'2026-12-16 08:00+00','2026-12-16 09:00+00')$q$,'UA008');

SELECT code, descr, expected, actual, verdict FROM test_log ORDER BY code;
SELECT code, message FROM test_log WHERE actual <> '00000' ORDER BY code;

\echo '--- T24 Запит на дозвіл створено автоматично для скидального завдання'
SELECT p.status, p.valid_from, p.valid_to FROM flight_permits p
JOIN missions m ON m.id = p.mission_id WHERE m.planned_start = '2026-12-15 08:00+00';

\echo '--- T25 Відкат: зміна статусу та запис аудиту скасовуються разом'
SAVEPOINT s1;
SELECT count(*) AS log_before FROM mission_status_log WHERE mission_id = :pid;
UPDATE missions SET status = 'cancelled' WHERE id = :pid;
SELECT count(*) AS log_in_tx, (SELECT status FROM missions WHERE id = :pid) AS status_in_tx FROM mission_status_log WHERE mission_id = :pid;
ROLLBACK TO s1;
SELECT count(*) AS log_after FROM mission_status_log WHERE mission_id = :pid;
SELECT status AS status_after FROM missions WHERE id = :pid;

\echo '--- T26 Тригер напрацювання: завершення завдання збільшує total_flight_hours БпЛА'
SELECT min(id) AS aid FROM missions WHERE status = 'approved' \gset
SELECT uav_id AS auid, planned_start + interval '5 minutes' AS s5, planned_start + interval '95 minutes' AS e95 FROM missions WHERE id = :aid \gset
SELECT call_sign, total_flight_hours AS hours_before FROM uavs WHERE id = :auid;
CALL proc_start_mission(:aid);
CALL proc_complete_mission(:aid, :'s5', :'e95', 6.50, 121, 'success', 'Тест T26');
SELECT call_sign, total_flight_hours AS hours_after FROM uavs WHERE id = :auid;
SELECT status FROM missions WHERE id = :aid;
ROLLBACK;
