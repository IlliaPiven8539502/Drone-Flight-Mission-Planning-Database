#!/bin/bash
# Резервне копіювання та перевірка відновлення (логічний дамп, формат custom).
# Запуск: bash 10_backup_restore.sh [source_db] [restore_db]
SRC=${1:-uav_kr}; DST=${2:-uav_restore}
set -e
echo "== Версія: $(pg_dump --version) / $(psql -X -At -d $SRC -c 'SHOW server_version')"
pg_dump -d $SRC -Fc -f /tmp/uav_kr.dump
echo "== Розмір дампу: $(stat -c %s /tmp/uav_kr.dump) байт"
dropdb --if-exists $DST 2>/dev/null; createdb $DST
pg_restore --exit-on-error --no-owner -d $DST /tmp/uav_kr.dump
echo "== Контрольні перевірки (джерело | відновлена БД)"
CHECK="SELECT
 (SELECT count(*) FROM uav_plan.missions) AS missions,
 (SELECT count(*) FROM uav_plan.flight_permits) AS permits,
 (SELECT count(*) FROM uav_plan.mission_results) AS results,
 (SELECT count(*) FROM uav_plan.mission_status_log) AS log_rows,
 (SELECT round(sum(total_flight_hours),2) FROM uav_plan.uavs) AS hours_sum,
 (SELECT md5(string_agg(m::text, '|' ORDER BY id)) FROM uav_plan.missions m) AS missions_md5,
 (SELECT count(*) FROM pg_indexes WHERE schemaname='uav_plan') AS indexes,
 (SELECT count(*) FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='uav_plan' AND NOT t.tgisinternal) AS triggers,
 (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='uav_plan') AS routines,
 (SELECT count(*) FROM information_schema.role_table_grants WHERE table_schema='uav_plan' AND grantee='role_analyst') AS analyst_grants"
echo "-- $SRC"; psql -X -x -d $SRC -c "$CHECK"
echo "-- $DST"; psql -X -x -d $DST -c "$CHECK"
A=$(psql -X -At -d $SRC -c "$CHECK"); B=$(psql -X -At -d $DST -c "$CHECK")
[ "$A" = "$B" ] && echo "РЕЗУЛЬТАТ: контрольні показники збігаються" || { echo "РЕЗУЛЬТАТ: РОЗБІЖНІСТЬ"; exit 1; }
echo "== Повторний прогін тестів на відновленій БД"
psql -X -d $DST -f $(dirname $0)/07_tests.sql | grep -E "PASS|FAIL" | awk '{print $NF}' | sort | uniq -c
