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

### Якщо міграції потрібне нове значення

1. **Два деплої (рекомендовано).** Перший upgrade додає значення в ConfigMap або Secret.
   Другий додає міграцію. Та сама ідея, що й expand/contract для схеми БД.
2. **Значення прямо в маніфесті Job** (`env: value: {{ .Values.x }}`). Працює, бо маніфест
   рендериться з нових values. Тільки для несекретних значень.
3. **Окремий Secret як hook з `helm.sh/hook-weight: "-5"`.** Helm створює hooks у порядку
   ваги. Мінус: hook-об'єкти не входять у release, rollback їх не повертає.

ArgoCD (день 7) має схожу проблему з PreSync hook. Там порядок задають sync waves.

## In this project

- Day 5, Task 2, Step 2 (ціна `pre-upgrade`) та Task 4, Step 5:
  [plan](../plans/2026-11-05-day-05-helm-and-terraform-bootstrap.md)
- Annotations checksum: `helm/notes-api/templates/deployment.yaml`

## Interview answer

> A pre-upgrade migration Job reads the ConfigMap and Secret that are already in the
> cluster, because Helm updates them after the hook. Containers read env from a Secret
> only at start. So a wrong password passes the migration hook, and the readiness probe of
> the new pod stops the rolling update. If a migration needs a new value, I ship it in two
> releases: first the config change, then the migration.

## Check yourself

1. Чому Job отримав правильний пароль, а новий pod API — `WRONG`?
2. Чому старі pods API продовжують працювати після зміни Secret?
3. Що станеться без annotation `checksum/secret`?
4. Новій міграції потрібна нова змінна з ConfigMap. Як це задеплоїти безпечно?

Related:
- [Helm release, revision, rollback](helm-release-revision-rollback.md)
- [Image tags and the migration Job](image-tags-and-migration-job.md)
