---
tags: [helm, kubernetes]
day: 5
---
# Helm: release, revision, rollback

> Study notes, written with Claude.

## Mechanism

Helm — менеджер пакетів для Kubernetes. Він працює з трьома поняттями:

| Поняття | Що це | У проєкті |
|---|---|---|
| **Chart** | Пакет шаблонів YAML з параметрами | `helm/notes-api/` |
| **Values** | Значення параметрів для шаблонів | `values.yaml`, `values-local.yaml`, `--set-string` |
| **Release** | Один встановлений екземпляр chart у кластері, з ім'ям | `notes-api` у namespace `notes` |

Chart + values = готові маніфести. Helm надсилає їх у Kubernetes і запам'ятовує, що
саме надіслав.

Без Helm (день 4) було 9 окремих файлів і `kubectl apply`. Kubernetes не знав, що ці
об'єкти належать до одного застосунку. Helm групує їх у release і веде історію змін.

### Revision

Revision — знімок release після кожної операції. `install`, `upgrade` та `rollback`
створюють нову revision з номером на 1 більше.

| Статус | Значення |
|---|---|
| `deployed` | Поточна revision. Вона завжди одна |
| `superseded` | Стара revision, яку замінила новіша |
| `failed` | Операція не вдалася |

Кожна revision зберігається в namespace як Secret `sh.helm.release.v1.<release>.v<N>`. У
ньому лежать готові маніфести, values та метадані chart. Окрема база даних Helm не
потрібна.

> [!WARNING]
> Не давайте право `get secrets` у namespace тим, кому не можна бачити паролі. Release
> Secret містить усі values, також `secret.dbPassword` з `--set-string`.

### Як читається команда rollback

```bash
helm rollback notes-api 1 -n notes --wait --timeout 5m
```

| Частина | Значення |
|---|---|
| `helm rollback` | Повернути release до попереднього стану |
| `notes-api` | Ім'я release |
| `1` | Номер revision, стан якої треба повернути |
| `-n notes` | Namespace, де живе release та Secrets з історією |
| `--wait` | Не завершувати команду, поки всі pods не стануть ready |
| `--timeout 5m` | Якщо за 5 хвилин pods не готові, позначити revision як `failed` |

Без `--wait` Helm завершується одразу після надсилання маніфестів. Тоді невідомо, чи
нові pods справді запустились.

### Як відбувається rollback

```mermaid
sequenceDiagram
    participant U as helm rollback 1
    participant S as Release Secrets
    participant K as Kubernetes
    U->>S: read revision 1 manifests
    U->>K: send changes, ConfigMap gets APP_DEBUG=false
    K->>K: checksum/config changed, rolling update
    U->>K: --wait, all pods ready?
    K-->>U: ready
    U->>S: write revision 3 "Rollback to 1"
```

1. Helm читає Secret revision 1 і бере з нього готові маніфести. Шаблони не
   рендеряться знову, файли chart на диску не потрібні.
2. Helm порівнює ці маніфести з поточною revision і надсилає зміни.
3. Шаблон Deployment змінився (annotation `checksum/config`), тому Kubernetes запускає
   rolling update. `preStop` з дня 4 захищає клієнтів від 502.
4. `--wait` чекає, поки нові pods стануть ready.
5. Helm створює **нову** revision з описом `Rollback to 1`.

Rollback не повертається назад по історії. Він створює нову revision зі змістом старої.
Історія тільки росте, тому видно, хто і коли робив rollback.

### Чого rollback не робить

- **Не відкочує схему БД.** Helm не знає про міграції. Старий код має працювати з новою
  схемою, тому міграції мають бути зворотно сумісні (expand/contract).
- **Не запускає hook міграцій.** Annotation має `post-install,pre-upgrade`, а
  `pre-rollback` немає.
- **Не видаляє hook-об'єкти.** Hook не входить у release. Завислий Job після невдалого
  upgrade треба видаляти вручну.
- **Не змінює дані в PVC.** PVC створює StatefulSet, а не Helm.

## In this project

- Day 5, Task 4, Steps 1-3: [plan](../plans/2026-11-05-day-05-helm-and-terraform-bootstrap.md)
- Реальна історія після Step 3:

```
REVISION  STATUS      DESCRIPTION
1         superseded  Install complete   <- helm install (Task 3)
2         superseded  Upgrade complete   <- APP_DEBUG=true (Task 4, Step 2)
3         deployed    Rollback to 1      <- helm rollback (Task 4, Step 3)
```

## Interview answer

> A Helm release is an installed instance of a chart. Each install, upgrade or rollback
> creates a new revision. Helm stores every revision as a Secret in the release
> namespace. A rollback takes the manifests of an old revision and applies them as a new
> revision, so the history only grows. It does not roll back the database schema, so
> migrations must stay backward compatible.

## Check yourself

1. Де Helm зберігає історію release? Що станеться з історією після `helm uninstall`?
2. Після `rollback` до revision 1 яку revision показує `helm history` як `deployed`?
3. Чому rollback не повертає схему БД?
4. Чому файли chart на диску не потрібні для rollback?

Related:
- [Image tags and the migration Job](image-tags-and-migration-job.md)
- [Helm hook order and Secrets](helm-hook-order-and-secrets.md)
