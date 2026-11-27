---
tags: [terraform, aws]
day: 5
---
# Terraform: як provider під'єднується до AWS

> Study notes, written with Claude.

## Mechanism

Terraform core нічого не знає про AWS. З AWS працює plugin `hashicorp/aws` (provider). Provider
надсилає HTTPS-запити до AWS API та підписує кожен запит вашими credentials.

### Частини

| Частина | Роль |
|---|---|
| Terraform core | Читає `.tf`, будує граф ресурсів, порівнює код зі state |
| Provider `aws` | Окремий бінарний файл у `.terraform/providers/`. Перетворює `resource "aws_s3_bucket"` на виклики API (`CreateBucket`, `PutBucketVersioning`) |
| Credentials | Access key, secret key та session token. Вони доводять AWS, хто робить запит |
| Region | Адреса API, наприклад `s3.eu-north-1.amazonaws.com` |

### Як provider шукає credentials

```mermaid
flowchart TD
    T["terraform plan"] -->|gRPC| P["Provider aws"]
    P --> E{"Env variables<br/>AWS_ACCESS_KEY_ID,<br/>AWS_SECRET_ACCESS_KEY,<br/>AWS_SESSION_TOKEN?"}
    E -->|yes| A["HTTPS request with SigV4 signature<br/>to AWS API in eu-north-1"]
    E -->|no| F{"Profile in ~/.aws/config<br/>or ~/.aws/credentials?"}
    F -->|yes| A
    F -->|no| R{"SSO or role metadata?"}
    R -->|yes| A
    R -->|no| X["Error: no valid credential sources"]
```

Provider бере перше джерело, яке знайшов. Це стандартний ланцюжок AWS SDK, той самий, що в AWS CLI.

### Чому потрібен `eval`

`aws login` зберігає тимчасові credentials у кеші AWS CLI. Provider може не прочитати цей кеш.
Команда `aws configure export-credentials --format env` друкує credentials як `export ...`. `eval`
виконує ці рядки, і credentials потрапляють у змінні середовища. Це перше джерело в ланцюжку.

> [!WARNING]
> Виконайте `aws login` та `eval` ще раз, якщо Terraform показує `ExpiredToken`. Credentials
> тимчасові.

> [!WARNING]
> Виконайте `eval` у кожному новому терміналі. Змінні середовища живуть тільки в терміналі, де їх
> створено.

## In this project

- Day 5, Task 5, Step 1: [plan](../plans/2026-11-05-day-05-helm-and-terraform-bootstrap.md)
- Правило про `eval`: [spec, секція 5](../specs/2026-10-14-laravel-k8s-aws-design.md)
- Блок `provider "aws"` з `region = var.region`: `terraform/bootstrap/`

```bash
aws login
eval "$(aws configure export-credentials --format env)"
aws sts get-caller-identity --query Arn --output text   # ARN містить assumed-role
```

## Interview answer

> Terraform core is provider-agnostic. The AWS provider is a separate plugin that turns resources
> into AWS API calls signed with SigV4. It finds credentials through the standard AWS SDK chain:
> environment variables first, then profiles, SSO, or an instance role. I use only short-lived
> credentials from `aws login`, exported into the shell, so there are no long-term access keys on
> disk.

## Check yourself

1. Ви відкрили новий термінал і виконали `terraform plan`. Ви бачите помилку про credentials. Чому,
   якщо в першому терміналі все працює?
2. У CI немає `aws login`. Звідки provider візьме credentials у GitHub Actions (день 6, OIDC)?
3. Що зміниться, якщо видалити `region` з блоку `provider`, а змінна `AWS_REGION` не задана?

Related:
- [Terraform state and backend](terraform-state-and-backend.md)
- [Terraform init, lockfile and plan](terraform-init-lockfile-plan.md)
