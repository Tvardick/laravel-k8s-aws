---
tags: [helm, kubernetes]
day: 5
---
# Helm hook order and Secrets

> Study notes, written with Claude.

## Mechanism

### Pod збирають з трьох джерел

```mermaid
flowchart LR
    I["Image notes-api:local<br/>code, PHP, nginx, migrations"] --> P
    C["ConfigMap notes-api<br/>DB_HOST, APP_ENV"] -->|envFrom| P
    S["Secret notes-secrets<br/>APP_KEY, DB_PASSWORD"] -->|envFrom| P
    P["Container at start:<br/>code from the image + env read at THIS moment"]
```

- Пароль не лежить в image. Інакше кожен, хто має image, мав би і пароль.
- Kubelet читає ConfigMap та Secret **один раз**, коли контейнер стартує, і робить з
  них env змінні.
- Запущений контейнер не бачить змін Secret. Нове значення отримує тільки новий
  контейнер.

### Порядок кроків `helm upgrade`

1. Видалити старий hook Job (`before-hook-creation`).
2. Створити hook Job і чекати на його успіх (`pre-upgrade`).
3. Оновити ConfigMap, Secret, Deployment та інші об'єкти release.
4. `--wait`: чекати, поки нові pods стануть ready.

Hook Job стартує **до** кроку 3. Тому він читає старі ConfigMap та Secret з кластера.

Деталь: сам маніфест Job Helm рендерить з **нових** values. Старими лишаються тільки
об'єкти, на які Job посилається через `envFrom`.

### Чому `post-install,pre-upgrade`, а не `pre-install`

`pre` у `pre-upgrade` означає «до оновлення Deployment». Це не означає «до отримання
нового коду». Маніфест Job рендериться з нових values, тому Job запускає **новий** image з
новими файлами міграцій.

| Що | Під час `helm upgrade` |
|---|---|
| Маніфест Job, `image.tag` | нові (рендер з нових values) |
| Файли міграцій | нові (лежать в image) |
| ConfigMap, Secret у кластері | старі (Helm оновлює їх після hook) |
| Pods API | старі (Deployment ще не змінився) |

```mermaid
flowchart TB
    subgraph install["helm install, перший раз"]
        I1["ConfigMap, Secret, StatefulSet postgres, Deployment"] --> I2["post-install: Job migrate<br/>усе вже існує"]
    end
    subgraph upgrade["helm upgrade, новий image.tag"]
        U1["pre-upgrade: Job з НОВИМ image<br/>migrate, ConfigMap та Secret старі"] --> U2["Helm оновлює ConfigMap, Secret, Deployment"]
        U2 --> U3["нові pods API стартують<br/>схема вже готова"]
    end
```

- **Чому не `pre-install`.** На першому встановленні Job стартує до ConfigMap, Secret та
  PostgreSQL. Перевірено в Task 2: pod мав `CreateContainerConfigError` і
  `configmap "notes-api" not found`, а `helm install` завершився за timeout.
- **Чому не `post-upgrade`.** Нові pods стартували б до міграції. Код читає нову
  колонку, якої ще немає, і повертає 500.
- **Бонус `pre-upgrade`.** Якщо міграція впала, upgrade зупиняється. Deployment не
  змінюється, і старі pods далі обслуговують трафік.

> [!WARNING]
> Пишіть міграції сумісними назад. Під час rolling update старі pods працюють з новою
> схемою.

### Drill: неправильний пароль БД

Команда змінює тільки `secret.dbPassword`. Тег image лишається `local`:

```bash
helm upgrade notes-api helm/notes-api "${LOCAL[@]}" --set-string "${SECRETS[2]}" \
  --set-string secret.dbPassword=WRONG --wait --timeout 60s
```

У zsh індекси масивів починаються з 1. `"${SECRETS[2]}"` — це `secret.appKey=...`, тому
правильний `dbPassword` з масиву не передається.

```mermaid
sequenceDiagram
    participant H as helm upgrade
    participant S as Secret in the cluster
    participant J as Migration Job
    participant N as New API pod
    participant O as Old API pods
    Note over S: DB_PASSWORD = correct
    H->>J: create the hook Job
    J->>S: read Secret: correct password
    J-->>H: Nothing to migrate, Complete
    H->>S: update Secret: DB_PASSWORD = WRONG
    H->>N: Deployment changed (checksum/secret), rolling update
    N->>S: read Secret: WRONG
    N-->>H: /ready fails, READY 0/1
    H-->>H: 60 s timeout: Deployment not ready
    Note over O: started long ago, keep the correct password in env, serve 200
```

Чому стартує новий pod, якщо тег не змінився: annotation
`checksum/secret: {{ include ... "/secret.yaml" . | sha256sum }}`. Новий пароль дає новий
hash, hash стоїть у шаблоні pod, отже шаблон Deployment змінився.

Без цієї annotation новий pod не стартував би. `WRONG` чекав би в Secret до першого
перезапуску pod, і помилка з'явилася б пізніше та несподівано.

> [!WARNING]
> Після цього drill одразу виконайте `helm rollback`. Secret уже містить `WRONG`. Якщо
> старий pod перезапуститься, він теж прочитає `WRONG` і перестане відповідати.

Видаляти pod Job не потрібно. Він має `Completed` і пароль більше не використовує.

### Порівняння двох drills

| | Неправильний image | Неправильний пароль |
|---|---|---|
| Job міграцій | `ImagePullBackOff`, не стартує | `Completed` (старий Secret) |
| Де зупиняється Helm | Hook (крок 2) | `--wait` на Deployment (крок 4) |
| Хто захистив API | Порядок: hook стоїть перед Deployment | Readiness probe |
| Що змінилось у кластері | Тільки Job | Secret уже має `WRONG` |
| Ризик після помилки | Немає | Перезапуск старого pod ламає API |

### Expand/contract: перейменування колонки

Задача: перейменувати `title` на `name`. Одна міграція з rename ламає старі pods: вони
ще читають `title`, а цієї колонки вже немає.

Дві міграції в **одному** релізі не допомагають. `pre-upgrade` Job запускає обидві одна
за одною, тому `drop title` виконується, поки старі pods ще працюють.

Безпечно: дві міграції в **двох** релізах.

```mermaid
flowchart LR
    subgraph N["Реліз N, expand"]
        N1["міграція: add name,<br/>copy title to name"] --> N2["код: читає name,<br/>пише в name та title"]
    end
    subgraph N1R["Реліз N+1, contract"]
        C1["міграція: copy ще раз,<br/>потім drop title"] --> C2["код: тільки name"]
    end
    N --> N1R
```

- Copy в міграції виконується один раз. Під час rolling update старі pods далі пишуть
  нові записи тільки в `title`. Тому в релізі N+1 повторіть копіювання перед drop:
  `UPDATE notes SET name = title WHERE name IS NULL`.
- Альтернатива: код релізу N читає `name`, а якщо `name` порожній, читає `title`.
- У релізі N+1 старі pods (код релізу N) вже не читають `title`. Drop їх не ламає.

### Якщо міграції потрібне нове значення

Якщо ключ **додали** в цьому релізі, у старому ConfigMap його немає взагалі. Міграція
отримує не старе значення, а відсутню змінну: `env('X')` повертає `null` або default.

| Варіант | Коли використати | Мінус |
|---|---|---|
| `env:` прямо в маніфесті Job | Несекретне значення, потрібне тільки міграції | Тільки для несекретних значень |
| Два релізи: спочатку ключ, потім міграція | Значення потрібне також API, або це секрет | Два деплої на одну зміну |
| Default у коді: `env('X', 500)` | Як страховка | Значення з values не працює на першому upgrade |
| ConfigMap або Secret як hook з `hook-weight` | Не рекомендовано | Hook не входить у release: rollback та uninstall його не відстежують |

Варіант `env:` працює, бо маніфест Job рендериться з нових values. Якщо `env` та `envFrom`
мають той самий ключ, `env` має пріоритет.

```yaml
          envFrom:
            - configMapRef:
                name: {{ .Release.Name }}
          env:
            # Rendered from the new values, so a pre-upgrade hook sees it.
            - name: MIGRATION_BATCH_SIZE
              value: {{ .Values.migrations.batchSize | quote }}
```

> [!WARNING]
> Не кладіть секрет у `value:` маніфесту Job. Значення видно в `helm get manifest`,
> у release Secret та в `kubectl get job -o yaml`.

`secretKeyRef` для нового секрету теж не допоможе. Він посилається на Secret у кластері,
а той ще старий. Для нового секрету використайте два релізи.

ArgoCD (день 7) має схожу проблему з PreSync hook. Там порядок задають sync waves.

## In this project

- Day 5, Task 2, Step 2 (ціна `pre-upgrade`) та Task 4, Step 5:
  [plan](../plans/2026-11-05-day-05-helm-and-terraform-bootstrap.md)
- Annotations checksum: `helm/notes-api/templates/deployment.yaml`
- Hook annotation: `helm/notes-api/templates/migrate-job.yaml`. Job та Deployment беруть
  image з того самого helper `notes-api.image`.
- Рішення «коли запускати міграції»: таблиця «Рішення» в плані дня 5.

## Interview answer

> On first install, a `pre-install` hook runs before any chart objects exist, so the
> migration Job fails: there is no ConfigMap, no Secret and no database yet. That is why
> first install uses `post-install`. On upgrade, the Job is rendered from the new values,
> so it runs the new image with the new migrations. It runs before the Deployment changes,
> so new pods start against a migrated schema, and a failed migration stops the upgrade
> while old pods keep serving.

> The cost is that the hook reads the ConfigMap and Secret that are already in the
> cluster, because Helm updates them after the hook. Migrations must also stay
> backward-compatible, so I rename a column in two releases: expand, then contract. If a
> migration needs a new non-secret value, I set it as `env` in the Job manifest.
> Otherwise I ship the config first and the migration in the next release.

## Check yourself

1. Чому Job отримав правильний пароль, а новий pod API — `WRONG`?
2. Чому старі pods API продовжують працювати після зміни Secret?
3. Що станеться без annotation `checksum/secret`?
4. Новий реліз додає ключ `MIGRATION_BATCH_SIZE` у ConfigMap, і міграція його читає. Що
   побачить міграція? (Не «старе значення»: ключа ще немає взагалі.)
5. Обидві міграції expand/contract лежать в одному релізі. Чому старі pods все одно
   повертають 500?
6. Чому `pre-upgrade` Job має нові файли міграцій, якщо стартує «до upgrade»?

Related:
- [Helm release, revision, rollback](helm-release-revision-rollback.md)
- [Image tags and the migration Job](image-tags-and-migration-job.md)
