---
tags: [terraform, aws, s3]
day: 5
---
# Terraform: state, backend та S3 bucket

> Study notes, written with Claude.

## Mechanism

State є JSON-файлом, який зв'язує кожен ресурс у коді з реальним об'єктом в AWS. Backend є
поняттям Terraform, а не AWS. Backend визначає, де Terraform зберігає state.

### State

```
код:    aws_s3_bucket.state
state:  aws_s3_bucket.state -> id = "laravel-k8s-aws-tfstate-<account_id>", versioning, tags, ...
```

Terraform порівнює код тільки з ресурсами, які записано в state. Plan не шукає в AWS ресурси, яких
немає в state. Якщо state порожній, Terraform вважає, що ресурсів немає, і хоче створити їх.

### Backend

| Backend | Де state | Коли використовувати |
|---|---|---|
| `local` (за замовчуванням) | `terraform.tfstate` поруч із кодом | Один користувач, ресурси для bootstrap |
| `s3` | Об'єкт у bucket та `.tflock` для блокування | Команда, CI, модулі `base/` та `eks/` |

### Проблема курки та яйця

Backend `s3` потребує bucket. Bucket теж є ресурсом, і його state треба десь зберегти. Тому модуль
`bootstrap/` не має блоку `backend`. Він зберігає state локально.

```mermaid
flowchart TD
    B["bootstrap/"] -->|state| L["Local file terraform.tfstate<br/>only on the laptop, not in Git"]
    B -->|creates| S["S3 bucket<br/>laravel-k8s-aws-tfstate-account_id"]
    BA["base/ day 6"] -->|"backend s3"| S
    EK["eks/ day 8-9"] -->|"backend s3"| S
```

### S3 bucket та Hetzner

S3 є object storage. Hetzner Storage Box є file storage (мережевий диск). Аналог S3 у Hetzner
називається Hetzner Object Storage. Він сумісний з API S3.

| | Hetzner Storage Box | AWS S3 |
|---|---|---|
| Тип | File storage | Object storage |
| Доступ | SFTP, SMB, rsync, mount | HTTP API (`PUT`, `GET` об'єкта) |
| Структура | Справжні каталоги та файли | Плоский простір ключів. `drill/terraform.tfstate` є одним ключем |
| Зміна файлу | Можна змінити частину файлу | Об'єкт записується тільки повністю |
| Права та налаштування | Користувач і пароль | IAM policies, versioning, encryption, public access block |

Bucket є контейнером для об'єктів. Його назва має бути унікальною серед усіх акаунтів AWS. Тому
назва містить account ID.

S3 добре підходить для state з 3 причин:

- State є одним JSON-файлом, який Terraform записує повністю.
- Versioning зберігає старі версії state.
- Умовний запис "створи, тільки якщо не існує" дає блокування через `.tflock`.

### Пастка 1: state не в Git

`.gitignore` блокує `*.tfstate`. Колега клонує репозиторій і виконує `terraform plan` у
`bootstrap/`. Його Terraform не має state, тому план показує `4 to add`. Plan при цьому нічого не
створює.

```mermaid
flowchart LR
    subgraph Me["Your laptop"]
        M1["code + terraform.tfstate"] --> M2["plan: No changes"]
    end
    subgraph Col["Colleague laptop"]
        C1["code from Git, no state"] --> C2["plan: 4 to add"]
    end
```

| Акаунт колеги | Назва bucket | Результат `apply` |
|---|---|---|
| Той самий | Та сама | Помилка `BucketAlreadyOwnedByYou` |
| Інший | Інша (інший account ID) | Успіх, окремий bucket |

Правильна дія для того самого акаунта: `terraform import aws_s3_bucket.state <name>`, а не новий
bucket.

### Пастка 2: зміна назви bucket

Назву bucket не можна змінити в AWS. Тому зміна назви в коді дає `-/+` (replace) з позначкою
`# forces replacement`.

Модулі `base/` та `eks/` при цьому не видаляються. `bootstrap/` керує тільки своїми 4 ресурсами.
Під загрозою файли state модулів `base/` та `eks/` всередині bucket.

```mermaid
flowchart TD
    A["apply: -/+ aws_s3_bucket.state"] --> P{"prevent_destroy = true?"}
    P -->|yes| E1["Error before apply:<br/>Instance cannot be destroyed"]
    P -->|no| D["DeleteBucket"]
    D --> F{"force_destroy = true?"}
    F -->|no| E2["AWS error: BucketNotEmpty<br/>apply stops"]
    F -->|yes| L["Bucket and all state versions deleted"]
    L --> O["VPC, EKS, RDS keep running and cost money<br/>Terraform does not know them: orphaned resources"]
```

| Що | Стан після видалення bucket з `force_destroy` |
|---|---|
| VPC, EKS, RDS в AWS | Працюють далі та коштують гроші |
| State модулів `base/` та `eks/` | Видалено разом з усіма версіями |
| `terraform plan` у `base/` | Помилка backend: bucket не існує |
| Після виправлення backend | Terraform хоче створити все ще раз, бо state порожній |

> [!WARNING]
> Не змінюйте назву state bucket. Якщо назву треба змінити, перенесіть state спершу:
>
> 1. Створіть новий bucket.
> 2. Скопіюйте в нього state.
> 3. Змініть `backend` у `base/` та `eks/`.
> 4. Виконайте `terraform init -migrate-state` у кожному модулі.
> 5. Видаліть старий bucket тільки після цього.

> [!WARNING]
> Не видаляйте `terraform/bootstrap/terraform.tfstate`. Він існує тільки на вашому ноутбуці. Якщо
> він зникне, поверніть керування bucket через `terraform import`.

## In this project

- Day 5, Task 5: [plan](../plans/2026-11-05-day-05-helm-and-terraform-bootstrap.md)
- Ресурси: `terraform/bootstrap/main.tf`
- Output для backend: `terraform/bootstrap/outputs.tf` (`state_bucket_name`)
- `.gitignore` блокує `.terraform/`, `*.tfstate`, `*.tfstate.*`

Ресурси модуля:

| Ресурс | Навіщо |
|---|---|
| `aws_s3_bucket` з `prevent_destroy` | Bucket. `terraform destroy` його не видалить |
| `aws_s3_bucket_versioning` | Старі версії state можна відновити |
| `aws_s3_bucket_server_side_encryption_configuration` | SSE-S3 (`AES256`), безкоштовно |
| `aws_s3_bucket_public_access_block` | State може містити паролі. Він не може стати публічним |

## Interview answer

> Terraform state maps every resource in code to a real object, and Terraform plans only against
> that state. The backend defines where the state lives: a local file by default, or an S3 bucket
> with versioning, encryption and native locking through a `.tflock` object. The state bucket
> itself is created by a small bootstrap module with local state, because a backend cannot store
> state in a bucket that does not exist yet. I protect that bucket with `prevent_destroy`, and I
> never rename it without `terraform init -migrate-state`, because losing state leaves real
> resources running but unmanaged.

## Check yourself

1. Колега клонує репозиторій і виконує `plan` у `bootstrap/` після вашого `apply`. Що він побачить
   і чому? (Частина помилки: plan нічого не створює. Причина `4 to add` у тому, що state не в
   Git.)
2. Ви видаляєте `prevent_destroy` і змінюєте назву bucket. Що станеться з `base/` та `eks/`?
   (Частина помилки: модулі не видаляються. Під загрозою їхні файли state, а ресурси в AWS стають
   orphaned.)
3. Чому S3 підходить для state краще, ніж Hetzner Storage Box?
4. Два процеси одночасно виконують `apply` у `base/`. Що їх зупиняє?

Related:
- [Terraform: блокування state в S3](terraform-state-locking.md)
- [Terraform: як provider під'єднується до AWS](terraform-aws-provider-auth.md)
- [Terraform init, lockfile and plan](terraform-init-lockfile-plan.md)
