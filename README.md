# UAV Mission Planning Database

База даних планування польотних завдань безпілотних літальних апаратів (PostgreSQL).
Підтримує шість класів БпЛА: ударні, розвідувальні, скидальні, FPV, перехоплювачі, ретранслятори.
Правила допуску до польоту (перетини в часі, клас апарата, допуск оператора, дозвіл, висота,
переходи станів) контролюються на рівні СУБД. Дані тестові (синтетичні).

## Вимоги

- PostgreSQL 16+ (перевірено на 16.15) з пакетом `postgresql-contrib` (розширення `btree_gist`)
- клієнт `psql`; для додаткових скриптів — `bash`, `python3`

## Встановлення

Команди виконуються з кореня проєкту від користувача з правами на створення баз
(наприклад, `sudo -u postgres -i`).

```bash
createdb uav_kr
for f in 01_schema 02_logic 03_seed 04_views; do
  psql -d uav_kr -v ON_ERROR_STOP=1 -q -f sql/$f.sql
done
psql -d uav_kr -v demo_password='<пароль>' -q -f sql/06_security.sql
```

Пароль для тестових користувачів передається змінною й у файлах не зберігається.
Скрипт `01_schema.sql` перестворює схему `uav_plan` (`DROP SCHEMA … CASCADE`).

## Використання

```bash
psql -d uav_kr -c "\dt uav_plan.*"                      # перелік таблиць (12)
psql -d uav_kr -c "select * from uav_plan.uavs"         # парк БпЛА
psql -d uav_kr -c "select * from uav_plan.v_mission_schedule limit 10"   # розклад завдань
psql -d uav_kr -f sql/05_queries.sql                    # запити Q01–Q19 та операції зміни
psql -d uav_kr -f sql/11_demo.sql                       # приклад повного циклу завдання
```

`11_demo.sql` і `05_queries.sql` виконуються в транзакції з `ROLLBACK`, дані не змінюють.
Приклад у `11_demo.sql`: планування завдання → запит дозволу → затвердження → старт → завершення,
плюс спроби порушити правила (подвійне бронювання, несумісний клас, відсутній дозвіл, доступ без прав).

## Тестування

```bash
psql -d uav_kr -f sql/07_tests.sql 2>/dev/null | less -S        # таблиця результатів T01–T23
psql -d uav_kr -f sql/07_tests.sql 2>/dev/null | grep -c PASS   # очікується 23
```

Перевірки виконуються в одній транзакції з відкатом. Ще три кроки (T24–T26) виводяться нижче таблиці.

Додаткові перевірки:

```bash
# конкурентний доступ у двох підключеннях (щоразу на свіжій копії бази)
dropdb --if-exists uav_conc && createdb -T uav_kr uav_conc
bash sql/08_concurrency.sh uav_conc

# резервна копія та відновлення з порівнянням контрольних показників
bash sql/10_backup_restore.sh uav_kr uav_restore

# індекси на 100 000 завдань
createdb uav_perf
psql -d uav_perf -q -f sql/01_schema.sql && psql -d uav_perf -q -f sql/02_logic.sql
psql -d uav_perf -f sql/09_perf_dataset.sql
```

## Структура проєкту

| Файл | Призначення |
|---|---|
| `sql/01_schema.sql` | таблиці, ключі, обмеження, `EXCLUDE`, індекси |
| `sql/02_logic.sql` | функції, процедури, тригери |
| `sql/03_seed.sql` | тестові дані (генерує `gen_seed.py`) |
| `sql/04_views.sql` | представлення та матеріалізоване представлення |
| `sql/05_queries.sql` | запити Q01–Q19, операції зміни U01–U04 |
| `sql/06_security.sql` | ролі й права доступу |
| `sql/07_tests.sql` | функціональні, негативні та рольові перевірки |
| `sql/08_concurrency.sh` | сценарії конкурентного доступу |
| `sql/09_perf_dataset.sql`, `perf.py` | набір даних і вимірювання індексів |
| `sql/10_backup_restore.sh` | копіювання та перевірка відновлення |
| `sql/11_demo.sql` | приклад роботи системи |
| `er.png`, `er.dot` | ER-діаграма |
| `protocols/` | збережені виводи запусків |

## Основні об'єкти

- Таблиці: `uav_models`, `mission_types`, `mission_type_classes`, `airspace_zones`, `uavs`, `operators`,
  `routes`, `route_waypoints`, `missions`, `flight_permits`, `mission_results`, `mission_status_log`.
- Функції й процедури: `fn_plan_mission`, `fn_uav_is_available`, `fn_operator_hours`,
  `fn_route_distance_km`, `proc_grant_permit`, `proc_start_mission`, `proc_complete_mission`.
- Тригери: валідація завдання, журнал станів, перевірка й облік результатів, довжина маршруту,
  незмінність журналу.
- Ролі: `role_planner`, `role_pilot`, `role_analyst` (логіни `u_planner`, `u_pilot`, `u_analyst`).
- Коди помилок бізнес-правил: `UA001`–`UA008`.

## Типові проблеми

| Симптом | Рішення |
|---|---|
| `role "..." does not exist` | запускайте від користувача `postgres` |
| `could not open extension control file ... btree_gist` | встановіть `postgresql-contrib` |
| `source database "uav_kr" is being accessed by other users` | закрийте відкриті сеанси `psql` перед `createdb -T` |
| `06_security.sql` просить пароль | передайте `-v demo_password='…'` |

## Примітки

База зберігає лише дані планування й обліку; відомостей про цілі, боєприпаси чи тактику не містить.
Назви моделей, зон і координати умовні.
