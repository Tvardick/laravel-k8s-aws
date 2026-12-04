---
tags: [kubernetes, docker, helm, laravel]
day: 5
---
# Image tags and the migration Job

> Study notes, written with Claude.

## Mechanism

### Що таке image

Image — архів з файловою системою: PHP, nginx, код Laravel та **файли міграцій**. Ім'я
image має дві частини: `repository:tag`. Image містить тільки код. Паролі та
налаштування приходять з ConfigMap та Secret, коли контейнер стартує.

У кластері kind image потрапляє на node через `kind load docker-image notes-api:local`.
Ця команда копіює image з локального Docker на node. Registry не використовується.

### Як pod отримує image

```mermaid
flowchart TD
    A["Pod spec: image notes-api:TAG<br/>imagePullPolicy: IfNotPresent"] --> B{"kubelet: is the image<br/>on the node?"}
    B -->|"yes, TAG = local"| C["Container starts"]
    B -->|"no, TAG = does-not-exist"| D["Pull from docker.io/library/notes-api"]
    D --> E["Not found: ErrImagePull"]
    E --> F["ImagePullBackOff<br/>retry with a longer pause"]
    F --> D
```

- `IfNotPresent`: спочатку шукати image на node, і тільки потім завантажувати з registry.
- Ім'я без адреси registry Kubernetes читає як `docker.io/library/notes-api`.
- `backoffLimit` Job не рахує `ImagePullBackOff`, бо контейнер не стартував. Такий pod
  чекає вічно.

### Змінний тег проти унікального

| Ситуація | Тег `local` (змінний) | Тег SHA коміту (унікальний) |
|---|---|---|
| Новий image не завантажили на node | Kubelet бере **старий** вміст під тим самим тегом. Job: `Nothing to migrate`. Deployment не змінився, rolling update немає. Release `deployed`, а нового коду немає | `ImagePullBackOff`, hook не завершується, Helm зупиняється з помилкою |
| Результат | Тиха помилка | Явна помилка |

Тому `release.yml` (день 6) тегує image SHA коміту.

### Як працює міграція

Job міграцій запускає **той самий image**, що й API. Різниця тільки в команді:

| | Deployment (API) | Job (міграції) |
|---|---|---|
| Image | `notes-api:<tag>` | `notes-api:<tag>` |
| Команда | nginx + php-fpm (з image) | `php artisan migrate --force` |
| Скільки працює | Постійно | Кілька секунд, потім завершується |
| Перезапуск | Завжди | `restartPolicy: Never` |

Laravel записує в таблицю `migrations` кожну виконану міграцію.

```mermaid
flowchart TD
    A["Migration pod starts"] --> B["Connect to PostgreSQL<br/>DB_HOST, DB_PASSWORD from ConfigMap and Secret"]
    B --> C{"Files in the image<br/>vs rows in the migrations table"}
    C -->|"no new files"| D["Nothing to migrate."]
    C -->|"new files"| E["Run SQL of each new file<br/>add a row to the migrations table"]
    D --> F["Exit code 0<br/>pod Completed, Job Complete"]
    E --> F
```

### Що відбувається з pod після успіху

Pod лишається в стані `Completed`, Job — у стані `Complete`. Pod не займає CPU та
пам'ять, але лог доступний через `kubectl logs job/notes-api-migrate`.

| Спосіб прибрати Job | Коли видаляє | Мінус |
|---|---|---|
| `before-hook-creation` (у проєкті) | Перед наступним запуском hook | Job лишається до наступного upgrade |
| `hook-succeeded` | Одразу після успіху | Логи успішної міграції зникають |
| `hook-failed` | Одразу після помилки | Зникають логи, потрібні для діагностики |
| `ttlSecondsAfterFinished` | Через N секунд (TTL controller) | З ArgoCD (день 7) Job зникає, і ArgoCD бачить розбіжність з Git |

### Чому неправильний image зупиняє upgrade

Job і Deployment беруть тег з одного значення `image.tag` через шаблон `notes-api.image`.
Hook `pre-upgrade` — це ворота: Helm не оновлює основні об'єкти, поки Job не завершився
успішно.

```mermaid
sequenceDiagram
    participant H as helm upgrade
    participant J as Migration Job
    participant D as Deployment
    H->>J: delete the old Job (before-hook-creation)
    H->>J: create a Job with image does-not-exist
    J->>J: ErrImagePull, ImagePullBackOff
    Note over J: the container never starts
    H-->>H: 60 s timeout: pre-upgrade hooks failed
    Note over H,D: Helm stops here. The Deployment keeps notes-api:local
```

Hook нічого не перевіряє навмисно. Він захищає API завдяки порядку: Job використовує той
самий image і стоїть перед Deployment. Якщо image зламаний, Job падає першим.

Без hook Helm одразу змінив би Deployment. Readiness і `maxUnavailable` зберегли б старі
pods, але Deployment завис би в незавершеному rolling update.

### Відновлення

```bash
helm rollback notes-api <last good revision> -n notes --wait --timeout 3m
kubectl -n notes delete job notes-api-migrate
```

Rollback не запускає і не видаляє hooks. Тому завислий Job видаляють вручну.

## In this project

- Day 5, Task 4, Step 4: [plan](../plans/2026-11-05-day-05-helm-and-terraform-bootstrap.md)
- Міграції: `app/database/migrations/` (4 файли)
- Job: `helm/notes-api/templates/migrate-job.yaml`

## Interview answer

> Migrations run as a Helm pre-upgrade hook. The Job uses the same image as the API. If
> the new image does not exist, the hook Job fails first, and Helm stops before it
> changes the Deployment. The old pods keep serving traffic. I roll back to the last good
> revision and delete the stuck Job by hand, because rollback does not run or clean up
> hooks. In CI I tag images with the commit SHA, because a mutable tag can silently run
> old code.

## Check yourself

1. Ви додали нову міграцію, але забули `kind load`. Тег `local`. Що покаже лог Job?
   Чи з'явиться новий код у pods API?
2. Те саме, але тег — SHA коміту. Де зупиниться Helm?
3. Чому `backoffLimit: 4` не зупиняє pod з `ImagePullBackOff`?
4. Звідки Laravel знає, які міграції вже виконано?

Related:
- [Helm release, revision, rollback](helm-release-revision-rollback.md)
- [Helm hook order and Secrets](helm-hook-order-and-secrets.md)
