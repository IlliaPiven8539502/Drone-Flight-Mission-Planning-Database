-- 02_logic.sql — функції, процедури та тригери
-- Коди помилок бізнес-логіки: UA001 ліцензія оператора; UA002 стан БпЛА; UA003 повітряний простір/висота;
-- UA004 відсутній дозвіл; UA005 недопустимий перехід стану; UA006 стан завдання для результату; UA007 незмінний журнал; UA008 клас БпЛА не допускається до типу завдання.
SET search_path = uav_plan, public;

-- ===================== ФУНКЦІЇ =====================

-- Довжина маршруту (км) за формулою гаверсинуса по послідовних точках.
CREATE OR REPLACE FUNCTION fn_route_distance_km(p_route_id integer)
RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT COALESCE(round(sum(d)::numeric, 2), 0)
    FROM (
        SELECT 2 * 6371 * asin(least(1.0, sqrt(
                   power(sin(radians(latitude - prev_lat) / 2), 2)
                 + cos(radians(prev_lat)) * cos(radians(latitude))
                   * power(sin(radians(longitude - prev_lon) / 2), 2)))) AS d
        FROM (
            SELECT latitude, longitude,
                   lag(latitude)  OVER w AS prev_lat,
                   lag(longitude) OVER w AS prev_lon
            FROM route_waypoints
            WHERE route_id = p_route_id
            WINDOW w AS (ORDER BY seq_no)
        ) s
        WHERE prev_lat IS NOT NULL
    ) t;
$$;

-- Чи доступний БпЛА в інтервалі: має бути active і не мати перетинних завдань.
CREATE OR REPLACE FUNCTION fn_uav_is_available(p_uav_id integer, p_from timestamptz, p_to timestamptz)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM uavs WHERE id = p_uav_id AND status = 'active')
       AND NOT EXISTS (SELECT 1 FROM missions m
                       WHERE m.uav_id = p_uav_id AND m.status <> 'cancelled'
                         AND tstzrange(m.planned_start, m.planned_end) && tstzrange(p_from, p_to));
$$;

-- Запланована завантаженість оператора (години) в інтервалі.
CREATE OR REPLACE FUNCTION fn_operator_hours(p_operator_id integer, p_from timestamptz, p_to timestamptz)
RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT COALESCE(round(sum(extract(epoch FROM (least(m.planned_end, p_to) - greatest(m.planned_start, p_from))) / 3600.0)::numeric, 2), 0)
    FROM missions m
    WHERE m.operator_id = p_operator_id AND m.status <> 'cancelled'
      AND tstzrange(m.planned_start, m.planned_end) && tstzrange(p_from, p_to);
$$;

-- Планування завдання як одна операція: створення завдання та, за потреби, запиту на дозвіл.
CREATE OR REPLACE FUNCTION fn_plan_mission(p_type_id integer, p_route_id integer, p_uav_id integer,
                                           p_operator_id integer, p_start timestamptz, p_end timestamptz)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path = uav_plan, pg_temp AS $$
DECLARE
    v_id  bigint;
    v_req boolean;
BEGIN
    INSERT INTO missions (mission_type_id, route_id, uav_id, operator_id, planned_start, planned_end)
    VALUES (p_type_id, p_route_id, p_uav_id, p_operator_id, p_start, p_end)
    RETURNING id INTO v_id;

    SELECT mt.requires_permit OR z.zone_class IN ('controlled', 'restricted')
      INTO v_req
      FROM mission_types mt, routes r JOIN airspace_zones z ON z.id = r.zone_id
     WHERE mt.id = p_type_id AND r.id = p_route_id;

    IF v_req THEN
        INSERT INTO flight_permits (mission_id, valid_from, valid_to)
        VALUES (v_id, p_start - interval '1 hour', p_end + interval '1 hour');
    END IF;
    RETURN v_id;
END $$;

-- ===================== ПРОЦЕДУРИ =====================

CREATE OR REPLACE PROCEDURE proc_grant_permit(p_permit_id integer, p_authority text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = uav_plan, pg_temp AS $$
DECLARE n integer;
BEGIN
    UPDATE flight_permits SET status = 'granted', issuing_authority = p_authority
     WHERE id = p_permit_id AND status = 'requested';
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n = 0 THEN
        RAISE EXCEPTION 'Дозвіл % не знайдено або він не у стані requested', p_permit_id
              USING ERRCODE = 'no_data_found';
    END IF;
    RAISE NOTICE 'Дозвіл % видано органом %', p_permit_id, p_authority;
END $$;

CREATE OR REPLACE PROCEDURE proc_start_mission(p_mission_id bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = uav_plan, pg_temp AS $$
DECLARE n integer;
BEGIN
    UPDATE missions SET status = 'in_progress' WHERE id = p_mission_id;
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n = 0 THEN
        RAISE EXCEPTION 'Завдання % не знайдено', p_mission_id USING ERRCODE = 'no_data_found';
    END IF;
    RAISE NOTICE 'Завдання % розпочато (змінено рядків: %)', p_mission_id, n;
END $$;

CREATE OR REPLACE PROCEDURE proc_complete_mission(p_mission_id bigint, p_actual_start timestamptz,
        p_actual_end timestamptz, p_distance_km numeric, p_max_alt_m integer, p_outcome text,
        p_notes text DEFAULT NULL)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = uav_plan, pg_temp AS $$
DECLARE v_status text;
BEGIN
    INSERT INTO mission_results (mission_id, actual_start, actual_end, distance_flown_km,
                                 max_altitude_reached_m, outcome, notes)
    VALUES (p_mission_id, p_actual_start, p_actual_end, p_distance_km, p_max_alt_m, p_outcome, p_notes);

    v_status := CASE WHEN p_outcome IN ('success', 'partial') THEN 'completed' ELSE 'failed' END;
    UPDATE missions SET status = v_status WHERE id = p_mission_id;
    RAISE NOTICE 'Завдання % завершено зі статусом %', p_mission_id, v_status;
END $$;

-- ===================== ТРИГЕРНІ ФУНКЦІЇ =====================

-- T1: BEFORE INSERT/UPDATE на missions — перевірка переходу стану та правил допуску.
CREATE OR REPLACE FUNCTION fn_mission_validate() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = uav_plan, pg_temp AS $$
DECLARE
    v_uav   uavs%ROWTYPE;
    v_op    operators%ROWTYPE;
    v_route routes%ROWTYPE;
    v_zone  airspace_zones%ROWTYPE;
    v_model_alt integer;
    v_need_permit boolean;
    v_static boolean;
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.status <> 'planned' THEN
            RAISE EXCEPTION 'Нове завдання повинно мати статус planned, отримано %', NEW.status
                  USING ERRCODE = 'UA005';
        END IF;
    ELSE
        IF OLD.status IN ('completed', 'failed', 'cancelled') AND NEW IS DISTINCT FROM OLD THEN
            RAISE EXCEPTION 'Завдання у кінцевому стані % змінювати заборонено', OLD.status
                  USING ERRCODE = 'UA005';
        END IF;
        IF NEW.status <> OLD.status AND NOT (
               (OLD.status = 'planned'     AND NEW.status IN ('approved', 'cancelled'))
            OR (OLD.status = 'approved'    AND NEW.status IN ('in_progress', 'cancelled'))
            OR (OLD.status = 'in_progress' AND NEW.status IN ('completed', 'failed'))) THEN
            RAISE EXCEPTION 'Недопустимий перехід стану: % -> %', OLD.status, NEW.status
                  USING ERRCODE = 'UA005';
        END IF;
    END IF;

    IF NEW.status IN ('cancelled', 'completed', 'failed') THEN
        RETURN NEW;                       -- скасування та завершення дозволені без повторної перевірки ресурсів
    END IF;

    v_static := TG_OP = 'INSERT'
        OR NEW.uav_id <> OLD.uav_id OR NEW.operator_id <> OLD.operator_id OR NEW.route_id <> OLD.route_id
        OR NEW.planned_start <> OLD.planned_start OR NEW.planned_end <> OLD.planned_end
        OR NEW.status <> OLD.status;

    IF v_static THEN
        -- FOR SHARE: паралельна зміна стану БпЛА або оператора очікуватиме завершення цієї транзакції
        SELECT * INTO v_uav FROM uavs      WHERE id = NEW.uav_id      FOR SHARE;
        SELECT * INTO v_op  FROM operators WHERE id = NEW.operator_id FOR SHARE;

        IF v_uav.status <> 'active' THEN
            RAISE EXCEPTION 'БпЛА % у стані %, планування неможливе', v_uav.call_sign, v_uav.status
                  USING ERRCODE = 'UA002';
        END IF;
        IF NOT v_op.is_active
           OR v_op.license_valid_until < (NEW.planned_end AT TIME ZONE 'Europe/Kyiv')::date THEN
            RAISE EXCEPTION 'Ліцензія оператора % недійсна на дату завдання (діє до %)',
                  v_op.full_name, v_op.license_valid_until USING ERRCODE = 'UA001';
        END IF;

        -- BR: клас призначення БпЛА має бути дозволений для типу завдання
        IF NOT EXISTS (SELECT 1 FROM mission_type_classes c
                         JOIN uav_models m ON m.purpose_class = c.purpose_class
                         JOIN uavs u ON u.model_id = m.id
                        WHERE c.mission_type_id = NEW.mission_type_id AND u.id = NEW.uav_id) THEN
            RAISE EXCEPTION 'Клас БпЛА % не допускається до цього типу завдання', v_uav.call_sign
                  USING ERRCODE = 'UA008';
        END IF;

        SELECT * INTO v_route FROM routes WHERE id = NEW.route_id;
        SELECT * INTO v_zone  FROM airspace_zones WHERE id = v_route.zone_id;
        SELECT m.max_altitude_m INTO v_model_alt
          FROM uav_models m JOIN uavs u ON u.model_id = m.id WHERE u.id = NEW.uav_id;

        IF v_zone.zone_class = 'prohibited' THEN
            RAISE EXCEPTION 'Маршрут % проходить у забороненій зоні %', v_route.route_name, v_zone.code
                  USING ERRCODE = 'UA003';
        END IF;
        IF v_route.planned_altitude_m > LEAST(v_zone.max_altitude_m, v_model_alt) THEN
            RAISE EXCEPTION 'Висота маршруту % м перевищує ліміт зони (%) або моделі (%)',
                  v_route.planned_altitude_m, v_zone.max_altitude_m, v_model_alt USING ERRCODE = 'UA003';
        END IF;
    END IF;

    -- BR07: для затвердження потрібен чинний дозвіл, якщо його вимагає тип завдання або клас зони
    IF NEW.status = 'approved' AND (TG_OP = 'INSERT' OR OLD.status <> 'approved') THEN
        SELECT mt.requires_permit OR z.zone_class IN ('controlled', 'restricted')
          INTO v_need_permit
          FROM mission_types mt, routes r JOIN airspace_zones z ON z.id = r.zone_id
         WHERE mt.id = NEW.mission_type_id AND r.id = NEW.route_id;
        IF v_need_permit AND NOT EXISTS (
               SELECT 1 FROM flight_permits p
                WHERE p.mission_id = NEW.id AND p.status = 'granted'
                  AND p.valid_from <= NEW.planned_start AND p.valid_to >= NEW.planned_end) THEN
            RAISE EXCEPTION 'Для завдання % відсутній чинний виданий дозвіл', NEW.mission_code
                  USING ERRCODE = 'UA004';
        END IF;
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER trg_missions_validate
    BEFORE INSERT OR UPDATE ON missions
    FOR EACH ROW EXECUTE FUNCTION fn_mission_validate();

-- T2: AFTER INSERT/UPDATE OF status — журнал змін стану.
CREATE OR REPLACE FUNCTION fn_mission_audit() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = uav_plan, pg_temp AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO mission_status_log (mission_id, old_status, new_status, changed_by)
        VALUES (NEW.id, NULL, NEW.status, session_user);
    ELSIF NEW.status <> OLD.status THEN
        INSERT INTO mission_status_log (mission_id, old_status, new_status, changed_by)
        VALUES (NEW.id, OLD.status, NEW.status, session_user);
    END IF;
    RETURN NULL;
END $$;

CREATE TRIGGER trg_missions_audit
    AFTER INSERT OR UPDATE OF status ON missions
    FOR EACH ROW EXECUTE FUNCTION fn_mission_audit();

-- T3: BEFORE INSERT на mission_results — результат лише для завдання in_progress.
CREATE OR REPLACE FUNCTION fn_result_check() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF (SELECT status FROM missions WHERE id = NEW.mission_id) IS DISTINCT FROM 'in_progress' THEN
        RAISE EXCEPTION 'Результат можна внести лише для завдання у стані in_progress (завдання %)', NEW.mission_id
              USING ERRCODE = 'UA006';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER trg_results_check
    BEFORE INSERT ON mission_results
    FOR EACH ROW EXECUTE FUNCTION fn_result_check();

-- T4: AFTER INSERT на mission_results — збільшення напрацювання БпЛА.
CREATE OR REPLACE FUNCTION fn_result_flight_hours() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE uavs u
       SET total_flight_hours = u.total_flight_hours
           + round(extract(epoch FROM (NEW.actual_end - NEW.actual_start)) / 3600.0, 2)::numeric
      FROM missions m
     WHERE m.id = NEW.mission_id AND u.id = m.uav_id;
    RETURN NULL;
END $$;

CREATE TRIGGER trg_results_hours
    AFTER INSERT ON mission_results
    FOR EACH ROW EXECUTE FUNCTION fn_result_flight_hours();

-- T5: AFTER INSERT/UPDATE/DELETE на route_waypoints — оновлення похідного routes.distance_km (контрольована денормалізація).
CREATE OR REPLACE FUNCTION fn_waypoints_refresh_distance() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE rid integer;
BEGIN
    rid := CASE WHEN TG_OP = 'DELETE' THEN OLD.route_id ELSE NEW.route_id END;
    UPDATE routes SET distance_km = fn_route_distance_km(rid) WHERE id = rid;
    RETURN NULL;
END $$;

CREATE TRIGGER trg_waypoints_distance
    AFTER INSERT OR UPDATE OR DELETE ON route_waypoints
    FOR EACH ROW EXECUTE FUNCTION fn_waypoints_refresh_distance();

-- T6: журнал станів незмінний (навіть для власника).
CREATE OR REPLACE FUNCTION fn_log_immutable() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'Журнал змін стану не можна змінювати, видаляти чи очищати' USING ERRCODE = 'UA007';
END $$;

CREATE TRIGGER trg_log_immutable_row
    BEFORE UPDATE OR DELETE ON mission_status_log
    FOR EACH ROW EXECUTE FUNCTION fn_log_immutable();
CREATE TRIGGER trg_log_immutable_trunc
    BEFORE TRUNCATE ON mission_status_log
    FOR EACH STATEMENT EXECUTE FUNCTION fn_log_immutable();
