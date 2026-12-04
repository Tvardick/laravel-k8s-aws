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

### Чому state не можна зберігати в Git

State змінює не розробник, а команда `apply`. Код проходить через commit та review. State
змінюється в момент `apply` і має одразу стати доступним для всіх.

Централізоване зберігання не забороняє колегам змінювати ресурси. Воно дає дві речі:

- кожен `plan` читає ту саму останню версію state;
- два `apply` не можуть працювати одночасно.

| Причина | Що відбувається з Git | Що дає backend S3 |
|---|---|---|
| Секрети | State містить атрибути відкритим текстом, наприклад пароль RDS. Історія Git зберігає секрет назавжди | Encryption, IAM, public access block |
| Застаріла копія | Колега забув `git pull`, або ви забули `git push` після `apply` | Terraform читає state з S3 на кожному `plan` та `apply` |
| Немає блокування | Два `apply` одночасно, потім merge conflict у JSON | `.tflock` зупиняє другий процес |

```mermaid
sequenceDiagram
    participant Y as You
    participant G as Git
    participant C as Colleague
    participant A as AWS
    Y->>A: apply: create RDS
    Note over Y: state serial 6, commit без push
    C->>G: git pull: state serial 5, RDS немає
    C->>A: apply: Terraform не бачить RDS у state
    A-->>C: друга RDS або помилка already exists
```

`serial` та `lineage` у state захищають від запису старої версії. Але цей захист працює
тільки тоді, коли всі процеси пишуть в одне місце. Дві копії в двох клонах Git його
обходять.

#### `sensitive = true` не захищає state

`sensitive = true` ховає значення тільки у виводі CLI: `plan`, `apply`, `terraform output`.
У state значення лежить відкритим текстом. Read-доступ до state bucket дає read-доступ до
всіх секретів: `terraform state pull` або завантаження об'єкта з S3.

Доступ до state є доступом до секретів. Є два способи це врахувати:

| Спосіб | Як працює |
|---|---|
| Обмежити IAM на bucket | Читати state можуть тільки ті, кому можна знати секрети |
| Не класти пароль у state | RDS: `manage_master_user_password = true`, AWS генерує пароль і зберігає його в Secrets Manager. Або write-only аргумент `password_wo` (Terraform 1.11+): значення йде в API, але не в state |

Для RDS (день 8-9) варто обрати другий спосіб.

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

Правильна дія для того самого акаунта: імпорт усіх 4 ресурсів (див. нижче), а не новий
bucket.

### Що лежить у bucket, а що на ноутбуці

Файл `bootstrap/terraform.tfstate` не лежить у bucket. Він описує **сам** bucket. У bucket
лежать state інших модулів.

| Модуль | Де state | Дія колеги після клонування |
|---|---|---|
| `bootstrap/` | Тільки на вашому ноутбуці | Зазвичай нічого: bucket уже існує, зміни рідкісні |
| `base/`, `eks/` | Об'єкти в S3 bucket | `terraform init`. Terraform читає блок `backend "s3"` і запам'ятовує, де state. Кожен `plan` та `apply` читає state прямо з S3. Нічого «забирати» вручну не треба |

Файл `bootstrap/terraform.tfstate` потрібен і після першого `apply`. Terraform використовує
його кожного разу, коли ви змінюєте `bootstrap/`, наприклад додаєте lifecycle rule.

### Як зберегти state `bootstrap/`

| Варіант | Плюси | Мінуси |
|---|---|---|
| A. Локальний файл + backup (зараз) | Просто. Немає залежності від bucket | Тільки ви можете змінювати `bootstrap/`. Ноутбук є єдиним місцем зберігання |
| B. Перенести state у той самий bucket | Колеги та CI можуть працювати з `bootstrap/` | Курка та яйце повертаються: щоб відновити bucket, треба state з цього bucket |

Варіант B: додайте `backend "s3"` з key `bootstrap/terraform.tfstate`, потім виконайте
`terraform init -migrate-state`.

Для цього проєкту обрано варіант A: один розробник, 4 дешеві ресурси. Копію файлу тримайте
в безпечному місці, наприклад у менеджері паролів, не в Git. Варіант B варто обрати, якщо
з'являється команда або CI має змінювати `bootstrap/`.

### Відновлення після втрати `bootstrap/terraform.tfstate`

Модуль `base/` не постраждав. Його state лежить у S3, `plan` та `apply` працюють. Втрачено
тільки керування bucket через `bootstrap/`.

Імпортуйте **всі 4 ресурси**, не тільки bucket. Кожен `aws_s3_bucket_*` є окремим ресурсом
Terraform. Якщо імпортувати тільки bucket, `plan` покаже `3 to add`.

1. Склонуйте репозиторій та виконайте `terraform init` у `terraform/bootstrap/`.
2. Імпортуйте 4 ресурси. Для всіх чотирьох ID є назвою bucket.
3. Виконайте `terraform plan` та перевірте результат `No changes`.

```bash
B=laravel-k8s-aws-tfstate-<account_id>
terraform import aws_s3_bucket.state "$B"
terraform import aws_s3_bucket_versioning.state "$B"
terraform import aws_s3_bucket_server_side_encryption_configuration.state "$B"
terraform import aws_s3_bucket_public_access_block.state "$B"
terraform plan
```

Альтернатива (Terraform 1.5+): блоки `import { to = ... id = ... }` у коді. Тоді `plan`
показує імпорт до виконання, і його можна переглянути як звичайну зміну.

> [!WARNING]
> Не застосовуйте наосліп зміни, які `plan` показує після імпорту. Вони означають, що код
> та реальний bucket різняться. Спочатку знайдіть причину, наприклад ручну зміну в консолі.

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
> він зникне, імпортуйте всі 4 ресурси (розділ «Відновлення після втрати»).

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

> State must not be in Git for three reasons. It stores attributes in plain text,
> including passwords, and `sensitive` hides them only in CLI output, not in state. Git
> copies get stale: a colleague who did not pull applies against an old state and creates
> duplicates. And Git has no locking, so two applies can run at once. A remote backend
> gives one current copy, encryption, versioning and locking. If the local bootstrap state
> is lost, I import all four bucket resources and expect `plan` to show no changes.

## Check yourself

1. Колега клонує репозиторій і виконує `plan` у `bootstrap/` після вашого `apply`. Що він побачить
   і чому? (Частина помилки: plan нічого не створює. Причина `4 to add` у тому, що state не в
   Git.)
2. Ви видаляєте `prevent_destroy` і змінюєте назву bucket. Що станеться з `base/` та `eks/`?
   (Частина помилки: модулі не видаляються. Під загрозою їхні файли state, а ресурси в AWS стають
   orphaned.)
3. Чому S3 підходить для state краще, ніж Hetzner Storage Box?
4. Два процеси одночасно виконують `apply` у `base/`. Що їх зупиняє?
5. Пароль RDS має `sensitive = true`. Колега має read-доступ до state bucket. Чи бачить він
   пароль? Як зробити, щоб пароль не потрапив у state взагалі?
6. Файл `bootstrap/terraform.tfstate` зник. Чи працює `plan` у `base/`? Що саме треба
   імпортувати? (Частина помилки: імпорт тільки bucket дає `3 to add`.)
7. Назвіть три причини, чому state не зберігають у Git. Яка з них не пов'язана з секретами?

Related:
- [Terraform: блокування state в S3](terraform-state-locking.md)
- [Terraform: як provider під'єднується до AWS](terraform-aws-provider-auth.md)
- [Terraform init, lockfile and plan](terraform-init-lockfile-plan.md)
