-- 06_security.sql — ролі та права доступу.
-- Запуск: psql -d <db> -v demo_password='<пароль для тестових користувачів>' -f 06_security.sql
\if :{?demo_password}
\else
  \echo 'Потрібно передати -v demo_password=... (пароль у репозиторій не записується)'
  \quit
\endif

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'role_planner') THEN CREATE ROLE role_planner NOLOGIN; END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'role_pilot')   THEN CREATE ROLE role_pilot   NOLOGIN; END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'role_analyst') THEN CREATE ROLE role_analyst NOLOGIN; END IF;
END $$;

DO $$
DECLARE r text;
BEGIN
    FOREACH r IN ARRAY ARRAY['u_planner','u_pilot','u_analyst'] LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I LOGIN', r); END IF;
    END LOOP;
END $$;
ALTER ROLE u_planner PASSWORD :'demo_password';
ALTER ROLE u_pilot   PASSWORD :'demo_password';
ALTER ROLE u_analyst PASSWORD :'demo_password';
GRANT role_planner TO u_planner;
GRANT role_pilot   TO u_pilot;
GRANT role_analyst TO u_analyst;

SET search_path = uav_plan, public;

REVOKE ALL ON SCHEMA uav_plan FROM PUBLIC;
REVOKE ALL ON ALL TABLES    IN SCHEMA uav_plan FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA uav_plan FROM PUBLIC;
REVOKE EXECUTE ON ALL ROUTINES IN SCHEMA uav_plan FROM PUBLIC;
GRANT USAGE ON SCHEMA uav_plan TO role_planner, role_pilot, role_analyst;

-- Диспетчер-планувальник: читає все, планує завдання та працює з дозволами; не видаляє.
GRANT SELECT ON ALL TABLES IN SCHEMA uav_plan TO role_planner;
GRANT INSERT, UPDATE ON missions, flight_permits TO role_planner;
GRANT USAGE ON SEQUENCE mission_code_seq, permit_number_seq TO role_planner;
GRANT EXECUTE ON FUNCTION fn_plan_mission(integer, integer, integer, integer, timestamptz, timestamptz),
                          fn_uav_is_available(integer, timestamptz, timestamptz),
                          fn_operator_hours(integer, timestamptz, timestamptz),
                          fn_route_distance_km(integer) TO role_planner;
GRANT EXECUTE ON PROCEDURE proc_grant_permit(integer, text) TO role_planner;

-- Пілот-оператор: бачить розклад і довідники, виконує старт та завершення через процедури.
GRANT SELECT ON missions, routes, route_waypoints, airspace_zones, mission_types, mission_type_classes, uavs, uav_models,
                v_mission_schedule TO role_pilot;
GRANT EXECUTE ON PROCEDURE proc_start_mission(bigint) TO role_pilot;
GRANT EXECUTE ON PROCEDURE proc_complete_mission(bigint, timestamptz, timestamptz, numeric, integer, text, text) TO role_pilot;
GRANT EXECUTE ON FUNCTION fn_uav_is_available(integer, timestamptz, timestamptz) TO role_pilot;

-- Аналітик: лише представлення (без доступу до базових таблиць і даних ліцензій).
GRANT SELECT ON v_mission_schedule, v_uav_utilization, v_operator_load, mv_monthly_mission_stats TO role_analyst;
