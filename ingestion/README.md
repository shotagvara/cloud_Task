# Weather Data Pipeline

Учебный проект для сбора и обработки данных о погоде в Берлине. Инфраструктура Google Cloud описана в Terraform. Сбор выполняется в облаке, а обработка запускается вручную в локальном Apache Airflow 3.4.0, который работает в Docker.

## Как работает пайплайн

1. **Сбор данных.** Cloud Scheduler настроен на вызов функции `weather-ingestion` каждые **10 минут по UTC**. Он отправляет HTTP POST с OIDC-токеном. Функция получает ключ Tomorrow.io из Secret Manager и запрашивает текущую погоду по Берлину.
2. **Bronze.** Функция сохраняет исходный JSON в бакете `<project_id>-weather-raw` под префиксом `bronze/weather/realtime/berlin/YYYY/MM/DD/HH/`. Имя файла строится по времени вызова. Условная запись в Cloud Storage защищает существующий объект от перезаписи при повторной попытке с тем же временем Scheduler.
3. **Silver.** DAG `weather_silver_processing` читает JSON за выбранный час. Модуль `weather_transform.py` проверяет записи, извлекает поля из вложенного JSON и удаляет дубли внутри партии по городу и времени замера. Airflow записывает один CSV в бакет `<project_id>-weather-processed`.
4. **Gold.** Airflow передаёт имя CSV через XCom. Задача `load_silver_to_bigquery` читает файл из Silver через `GCSToBigQueryOperator` и добавляет строки в таблицу `weather_gold.weather_realtime`. Колонка `source_object` сохраняет имя исходного JSON.

## Инфраструктура Terraform

Все шесть `.tf`-файлов из `infra/` образуют одну конфигурацию. Terraform определяет зависимости по ссылкам между ресурсами и явным `depends_on`.

| Файл | Назначение |
|---|---|
| `infra/main.tf` | Настраивает Google provider `7.46.2`, принимает ID проекта и регион и создаёт Bronze-бакет для исходных JSON. Регион проекта — `europe-west3`. |
| `infra/analytics.tf` | Создаёт Silver-бакет, включает BigQuery API и определяет датасет `weather_gold`, таблицу `weather_realtime` и схему таблицы. |
| `infra/ingestion_access.tf` | Включает API для сбора, создаёт сервисный аккаунт `weather-ingestion` и секрет `tomorrow-io-api-key`. Даёт функции права читать этот секрет и создавать объекты в Bronze. Значение ключа добавляется отдельно через Cloud Shell. |
| `infra/function.tf` | Загружает `weather-ingestion.zip` в бакет для исходников, настраивает Artifact Registry и сервисный аккаунт сборки `weather-build`. Разворачивает Cloud Function Gen2 на Python 3.12 с точкой входа `ingest_weather`, именем Bronze-бакета и ссылкой на версию секрета. |
| `infra/scheduler.tf` | Создаёт задание `weather-ingestion-every-10min` с расписанием `*/10 * * * *` в UTC. Настраивает HTTP POST с OIDC и даёт аккаунту `weather-scheduler` роль `roles/run.invoker` на сервисе функции. |
| `infra/airflow_access.tf` | Создаёт аккаунт `weather-airflow` и даёт ему доступ к объектам Bronze и Silver, право запускать BigQuery jobs и доступ на запись в целевую таблицу. Параметр `airflow_operator_email` определяет, кто может получать временные токены от имени этого аккаунта. |

## Где находится код

| Путь | Назначение |
|---|---|
| `ingestion/main.py` | Принимает вызов Scheduler, запрашивает погоду и сохраняет исходный JSON в Bronze. |
| `ingestion/requirements.txt` | Зависимости облачной функции. |
| `weather_transform.py` | Валидация, преобразование исходных записей в табличный формат, удаление дублей внутри партии и формирование CSV. |
| `dags/weather_silver_processing.py` | Выбор входной партии, чтение Bronze, запись CSV в Silver и загрузка в BigQuery. |

## Порядок развёртывания

1. Создать проект в Google Cloud, подключить биллинг и выбрать проект в Cloud Shell.
2. Подготовить Terraform. Для нового проекта задать `project_id` и `airflow_operator_email`, а также обновить ID проекта, имена бакетов и адрес таблицы в DAG.
3. Сначала применить конфигурацию для хранилищ, BigQuery и доступа функции. После создания секрета добавить ключ Tomorrow.io и записать номер созданной версии в `infra/function.tf`. В проверенном проекте использовалась версия `2`.
4. Собрать `weather-ingestion.zip` из `ingestion/main.py` и `ingestion/requirements.txt`. Оба файла должны лежать в корне архива. Поместить ZIP в `infra/`, затем развернуть функцию и Scheduler. Перед каждым `terraform apply` проверить изменения через `terraform plan`.
5. Проверить функцию ручным HTTP POST с токеном Google Cloud. Затем проверить вызов через Scheduler и появление новых JSON в Bronze.
6. Настроить локальные Application Default Credentials с impersonation аккаунта `weather-airflow`. Запустить Airflow в Docker, подключив папку `dags`, модуль `weather_transform.py` и файл ADC. Открыть интерфейс на `http://localhost:8080`.

## Ручной запуск Airflow

1. Открыть DAG `weather_silver_processing` и нажать **Trigger DAG**.
2. В поле `source_path` ввести префикс внутри Bronze-бакета. Для проверенной партии использовался следующий путь:

   ```text
   bronze/weather/realtime/berlin/2026/11/24/22/
   ```

3. Если оставить поле пустым, DAG выберет предыдущий полный час по UTC. После демонстрации Cloud Scheduler был приостановлен, поэтому за свежий час в учебном бакете может не быть файлов.
4. Проверить адрес CSV в логе `list_bronze_files`, статус **Success** у `load_silver_to_bigquery` и строки в таблице Gold.

## Проверенный результат

- Cloud Function вернула `HTTP 201`, а в Bronze появился исходный JSON.
- Вызов через Cloud Scheduler также вернул `HTTP 201`. В Bronze появились объекты за `23:00` и `23:10` UTC.
- Airflow обработал два файла за час `23/` и загрузил две строки в BigQuery.
- Отдельный ручной запуск с `source_path` за час `22/` загрузил одну запись по Берлину. Время замера — **2026-11-24 22:48 UTC**, температура — **1.31 °C**.

Запрос для проверки последней партии в учебном проекте:

```sql
SELECT
  source_object,
  event_time,
  location_name,
  weather_temperature,
  ingested_at_utc
FROM `project-99680210-b544-430f-8a3.weather_gold.weather_realtime`
WHERE ingested_at_utc = TIMESTAMP '2026-11-25 21:55:04.481388+00';
```

## Повторная обработка

Текущая загрузка в BigQuery использует `WRITE_APPEND`. Трансформация удаляет дубли внутри одной партии. Повторный запуск с тем же `source_path` может добавить в Gold те же замеры.