---
tags: [terraform]
day: 5
---
# Terraform: init, lockfile та plan

> Study notes, written with Claude.

## Mechanism

`terraform init` готує каталог до роботи: завантажує providers та налаштовує backend. Lockfile
фіксує точні версії providers, як `composer.lock`. `terraform plan` показує різницю між кодом,
state та реальним AWS і нічого не змінює.

### Що робить `terraform init`

```mermaid
flowchart TD
    R["Read required_providers:<br/>aws ~> 6.72"] --> L{".terraform.lock.hcl exists?"}
    L -->|yes| V1["Take the exact version from the lockfile"]
    L -->|no| V2["Take the newest version that matches ~> 6.72"]
    V1 --> D["Download the provider into .terraform/providers/"]
    V2 --> D
    D --> H{"Hash matches?"}
    H -->|no| X["Error: init stops"]
    H -->|yes| W["Write version and hashes to .terraform.lock.hcl"]
    W --> B["Configure the backend<br/>bootstrap/ uses local"]
```

Init не звертається до ваших ресурсів в AWS. Він працює тільки з registry та backend.

### Обмеження версії `~>`

`~> 6.72` дозволяє `6.72`, `6.74`, `6.80`. Воно не дозволяє `7.0`. Нова major-версія provider може
мати breaking changes.

### Lockfile

| Поле | Значення |
|---|---|
| `version` | Точна версія, яку вибрав init |
| `constraints` | Обмеження з коду |
| `hashes` | `h1:` для вашої платформи, `zh:` для архівів усіх платформ з registry |

Правила:

- Комітьте `.terraform.lock.hcl`. Тоді ви, CI та колега отримують ту саму версію provider.
- Не комітьте `.terraform/`. Там лежать бінарні файли providers.
- Не редагуйте lockfile вручну.
- Щоб оновити provider, виконайте `terraform init -upgrade`. Комітьте змінений lockfile окремим
  комітом.

> [!WARNING]
> Не видаляйте lockfile, якщо init показує, що hash не збігається. Спершу з'ясуйте причину. Hash
> захищає від підміненого provider.

### Як читати `terraform plan`

```mermaid
flowchart LR
    C["Code .tf"] --> P["terraform plan"]
    S["State"] --> P
    A["AWS API refresh"] --> P
    P --> O["Actions: +, ~, -/+, -"]
```

| Символ | Значення | Ризик |
|---|---|---|
| `+` | create | Безпечно |
| `~` | update in-place | Перевірте атрибути, що змінюються |
| `-/+` | destroy, потім create (replace) | Небезпечно: дані зникнуть |
| `-` | destroy | Небезпечно |
| `<=` | read data source | Безпечно |

Що перевірити:

1. Підсумковий рядок: `Plan: N to add, N to change, N to destroy.`
2. Кожен `-` та `-/+`. Фраза `# forces replacement` показує атрибут, через який ресурс буде
   видалено.
3. `(known after apply)`. AWS дає це значення тільки після створення ресурсу, наприклад `arn`. Це
   нормально.
4. Назви ресурсів. План не має містити ресурсів, яких ви не очікуєте.

> [!WARNING]
> Не вводьте `yes` в `apply`, якщо план має destroy або replace, якого ви не очікували. `apply`
> виконує саме те, що показує план.

## In this project

- Day 5, Task 5, Step 3: [plan](../plans/2026-11-05-day-05-helm-and-terraform-bootstrap.md)
- Lockfile: `terraform/bootstrap/.terraform.lock.hcl`

```hcl
provider "registry.terraform.io/hashicorp/aws" {
  version     = "6.74.0"
  constraints = "~> 6.72"
  hashes = [
    "h1:GX7SKlV247NJ8PMuI3qvO//dcXb6UZYTXxJhLB4Yx/g=",
    "zh:0195ddb9287fe55c791d473cb8f9d4a14652d3f355790ad8ad52d76636b21b3d",
    ...
  ]
}
```

Очікуваний план для `bootstrap/`: `Plan: 4 to add, 0 to change, 0 to destroy.` Data source
`aws_caller_identity` не рахується, бо він нічого не створює.

## Interview answer

> `terraform init` downloads the providers, verifies their hashes, and configures the backend. It
> records exact provider versions in `.terraform.lock.hcl`, which I commit, so CI and every engineer
> use the same build, like `composer.lock`. I upgrade providers on purpose with
> `terraform init -upgrade`. `terraform plan` compares code, state and the real infrastructure, and
> it changes nothing. Before every apply I read the summary line and look for every destroy and
> replace, especially "forces replacement".

## Check yourself

1. Колега видалив lockfile і виконав `init` через пів року. Чим його середовище може відрізнятися
   від вашого?
2. План показує `-/+ aws_s3_bucket.state` з `# forces replacement` біля `bucket`. Що ви зробите
   далі?
3. Чому init працює без credentials AWS для `bootstrap/`, а plan не працює?

Related:
- [Terraform: як provider під'єднується до AWS](terraform-aws-provider-auth.md)
- [Terraform state and backend](terraform-state-and-backend.md)
