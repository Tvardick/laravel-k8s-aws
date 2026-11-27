---
tags: [terraform, aws, s3]
day: 5
---
# Terraform: блокування state в S3

> Study notes, written with Claude.

## Mechanism

Блокування не дає 2 процесам змінити state одночасно. З `use_lockfile = true` (Terraform 1.10+)
Terraform створює об'єкт `<key>.tflock` поруч зі state. Поки цей об'єкт існує, інший процес не
може виконати `plan` або `apply` з цим state.

### Умовний запис S3

Terraform створює `.tflock` запитом `PutObject` із заголовком `If-None-Match: *`. Заголовок означає
"створи об'єкт, тільки якщо такого ключа ще немає". S3 гарантує, що такий запис вдається тільки
одному процесу. Другий процес отримує `412 Precondition Failed`.

До Terraform 1.10 для блокування була потрібна окрема таблиця DynamoDB.

### Хід drill

```mermaid
sequenceDiagram
    participant T1 as Terminal 1 apply
    participant S3 as S3 bucket
    participant T2 as Terminal 2 plan
    T1->>S3: PUT drill/terraform.tfstate.tflock, If-None-Match
    S3-->>T1: 200 OK, lock acquired
    Note over T1: builds the plan, waits at Enter a value
    T2->>S3: PUT drill/terraform.tfstate.tflock, If-None-Match
    S3-->>T2: 412 Precondition Failed
    Note over T2: Error acquiring the state lock, Lock Info shows ID, Path, Who
    T1->>T1: you type no
    T1->>S3: DELETE drill/terraform.tfstate.tflock
    Note over S3: no .tflock, no state: apply was not confirmed
```

1. Термінал 1: `apply` створює `.tflock`, будує план і чекає на рішення.
2. Термінал 2: `plan` пробує створити `.tflock` та отримує помилку блокування.
3. Термінал 2: `aws s3 ls` показує `terraform.tfstate.tflock`.
4. Термінал 1: ви вводите `no`. Terraform видаляє `.tflock` та не записує state.
5. Термінал 2: `aws s3 ls` показує, що `.tflock` більше немає.

Навіть `plan` бере блокування. Plan читає state та оновлює його з AWS, тому він не повинен
працювати паралельно з `apply`.

### `-lock-timeout`

За замовчуванням Terraform завершується з помилкою одразу. З `-lock-timeout=5m` Terraform повторює
спробу створити `.tflock` протягом 5 хвилин. Коли інший процес знімає блокування, команда бере
власне блокування та виконується. Якщо блокування не зникло за 5 хвилин, команда завершується з
тією самою помилкою.

### Без блокування: перемагає останній запис

Без `use_lockfile` Terraform не перевіряє, чи інший процес змінив state. State є одним об'єктом
S3, і кожен `PUT` замінює його повністю. Обидва `apply` завершуються успішно. У state залишається
результат того процесу, який записав state **останнім**. Помилки "state вже існує" немає.

```mermaid
sequenceDiagram
    participant T1 as Terminal 1
    participant S3 as S3 base/terraform.tfstate
    participant AWS as AWS
    participant T2 as Terminal 2
    T1->>S3: read state, empty
    T2->>S3: read state, empty
    T1->>AWS: create VPC-A
    T2->>AWS: create VPC-B
    T1->>S3: PUT state with VPC-A
    T2->>S3: PUT state with VPC-B
    Note over S3: VPC-A is lost from state
    Note over AWS: 2 VPCs exist, VPC-A is orphaned and costs money
```

| Тип ресурсу | Приклад | Результат без блокування |
|---|---|---|
| Назва не мусить бути унікальною | VPC, subnet, security group (назва є тільки tag) | 2 копії. Одна стає orphaned |
| Назва мусить бути унікальною | S3 bucket, IAM role, ECR repository | AWS повертає `AlreadyExists`. `apply` зупиняється посередині, state оновлено частково |
| Зміна існуючого ресурсу | Правило security group | План 2 побудовано зі старого state. Його `apply` може скасувати зміну терміналу 1 |

Помилку в другому рядку повертає AWS API, а не Terraform.

### Блокування та CI

Попередня помилкова думка: "з блокуванням CI буде падати, тому блокування не підходить для CI".
Правильна модель протилежна.

| | З блокуванням | Без блокування |
|---|---|---|
| 2 `apply` одночасно | Другий завершується з помилкою блокування | Обидва завершуються успішно |
| Що бачить CI | Червоний job, проблему видно одразу | Зелений job, проблема з'являється пізніше в Billing |
| State | Цілий | Записи втрачено |

Червоний job із чіткою помилкою є безпечним результатом. Щоб CI не падав через блокування,
використовуйте 2 інструменти:

- `concurrency:` у GitHub Actions. Він запускає jobs одного модуля по черзі.
- `-lock-timeout=5m`. Terraform чекає на блокування, а не падає одразу.

Блокування залишається останнім захистом, якщо `apply` з ноутбука та з CI стартують одночасно.

### Пастки

> [!WARNING]
> Підставте назву bucket у `main.tf` drill вручну. Heredoc `<<'EOF'` з лапками не підставляє
> змінні, і в новому терміналі змінної `B` немає.

```bash
B=$(terraform -chdir=$HOME/laravel-k8s-aws/terraform/bootstrap output -raw state_bucket_name)
sed -i "s/<B>/$B/" main.tf
grep bucket main.tf
```

> [!WARNING]
> Виконайте `eval` у терміналі 2. Без credentials ви побачите помилку credentials, а не помилку
> блокування.

> [!WARNING]
> Завершуйте `apply` тільки через `no`. Якщо процес загине (`kill -9`, закритий термінал),
> `.tflock` залишиться в bucket. Тоді виконайте `terraform force-unlock <ID>` з `ID` із
> `Lock Info`. Перед цим переконайтеся, що жоден інший процес не працює.

Bucket має versioning. Після видалення `.tflock` S3 залишає його стару версію та delete marker.
`aws s3 ls` їх не показує. Ціна цих об'єктів практично нульова.

## In this project

- Day 5, Task 5, Step 6: [plan](../plans/2026-11-05-day-05-helm-and-terraform-bootstrap.md)
- Модуль drill: тимчасовий каталог `/tmp/tf-lock-drill`, поза репозиторієм
- Ресурс `terraform_data` вбудований у Terraform. Він нічого не створює в AWS
- Той самий механізм захищає state `base/` (день 6: VPC, subnets, ECR, IAM role для OIDC) та
  `eks/`

Очікуваний результат у терміналі 2:

```
Error acquiring the state lock
  Path:      <bucket>/drill/terraform.tfstate
  Who:       <user>@<host>
```

## Interview answer

> Since Terraform 1.10 the S3 backend can lock state without DynamoDB. With `use_lockfile = true`,
> Terraform creates a `.tflock` object next to the state with a conditional write, `If-None-Match`,
> so S3 lets only one process create it. A second plan or apply fails with "Error acquiring the
> state lock" and shows who holds the lock. Without locking, two applies both succeed and the last
> state write wins, which leaves orphaned resources. In CI I serialize runs with a concurrency group
> and `-lock-timeout`, and I use `terraform force-unlock` only after I confirm nothing else is
> running.

## Check yourself

1. Термінал 2 виконує `terraform plan -lock-timeout=5m`. Що станеться після `no` в терміналі 1?
2. Ви видалили `use_lockfile = true` та запустили 2 `apply` одночасно. Хто "перемагає" і яка
   помилка з'явиться? (Частина помилки: Terraform не показує помилки, обидва `apply` успішні,
   перемагає останній запис.)
3. Чому червоний CI job через блокування кращий, ніж зелений job без блокування?
4. Ноутбук вимкнувся під час `apply` у `base/`. Наступний `plan` показує помилку блокування. Які
   дії ви виконаєте і в якому порядку?

Related:
- [Terraform state and backend](terraform-state-and-backend.md)
- [Terraform init, lockfile and plan](terraform-init-lockfile-plan.md)
- [Terraform: як provider під'єднується до AWS](terraform-aws-provider-auth.md)
