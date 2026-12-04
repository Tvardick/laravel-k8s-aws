# День 5: Helm chart та Terraform `bootstrap/` — план реалізації

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.
> The author implements all tasks personally (learning project). Claude explains and reviews.

**Goal:** Одна команда `helm install` запускає API, PostgreSQL та міграції. S3 bucket готовий
зберігати Terraform state для днів 6-10.

**Architecture:** Chart `helm/notes-api/` замінює `k8s/manifests/`. Job міграцій стає Helm hook.
PostgreSQL вмикається через `postgres.enabled`, бо в EKS його замінить RDS. Модуль
`terraform/bootstrap/` створює bucket і зберігає свій state локально.

**Tech Stack:** Helm 4.3.0, Kubernetes 1.37 (kind 0.33), Terraform 1.15.9, AWS provider `~> 6.72`,
`azure/setup-helm@v5`, `hashicorp/setup-terraform@v4`.

**Spec:** `docs/specs/2026-10-14-laravel-k8s-aws-design.md` (секції 4.2, 4.5, 4.6, 8, 10 — день 5).
Терміни: `docs/specs/glossary.md`, секції 4 та 8.

**Перевірено:** Claude виконав Tasks 1-4 та команди CI 2026-11-05 в ізольованому кластері kind
(окремий `KUBECONFIG`, host-порти 18080/18443). Кластер видалено, ваш кластер `notes` не змінювався.
Очікувані результати нижче взято з цих запусків.

**Не перевірено:** Команди AWS у Task 5 не виконувались. Для Terraform Claude виконав тільки
`init -backend=false`, `validate` та `fmt -check`. Workflow у Task 6 не запускався на GitHub.

## Рішення

| Питання | Рішення | Чому не інший варіант |
|---|---|---|
| Що зробити з об'єктами з `k8s/manifests/` | Видалити їх, залишити namespace та PVC, потім `helm install` | Перенесення через labels та annotations зберігає роботу API, але для локального кластера це зайві кроки |
| Звідки беруться секрети | `--set-string` зі значеннями з `.env`. `secret.create: false` вимикає Secret у chart | `kubectl create secret` порушує умову дня «одна команда `helm install`» |
| Коли запускати міграції | `post-install,pre-upgrade` | `pre-install` не працює: Job стартує раніше за ConfigMap, Secret та PostgreSQL (перевірено в Task 2) |
| Який `selector` використовувати | Той самий короткий label `app` | Спільні labels `app.kubernetes.io/*` на всіх pods додали б pods PostgreSQL та міграцій у Service |
| `values-eks.yaml` | Не створювати сьогодні | Spec використовує цей файл у днях 7 та 9. Сьогодні достатньо перевірити рендер з `postgres.enabled: false` |

## Global Constraints

- Кластер: `kind-notes`. Не перестворюйте його: дані PostgreSQL живуть у PVC `data-postgres-0`.
- Release: `notes-api`, namespace `notes`.
- StatefulSet має ім'я `postgres`. Інше ім'я створить новий порожній PVC.
- `DB_PASSWORD` має збігатися зі значенням, з яким PostgreSQL ініціалізував PVC.
- Реальні секрети не потрапляють у `values*.yaml` та Git.
- Region: `eu-north-1`. Terraform: `>= 1.10`, бо `use_lockfile` з'явився у версії 1.10.
- `bootstrap/` зберігає state локально. Не додавайте сюди NAT, EKS, RDS або інші платні ресурси.
- Ваш shell — zsh. Аргументи з `[*]`, `{...}` або `$` беріть в одинарні лапки.
- Робота дня йде в гілці `day-05-helm-terraform`. У `main` зміни потрапляють лише через PR.
- Теорія: 2 складених питання у форматі A, по 50 хвилин (spec, секція 10).

## Review Focus

1. `kubectl delete -f k8s/manifests/` видаляє namespace `notes`, а разом з ним PVC та дані.
   Очікування: дані зберігаються. Перевірка в Task 3, Steps 1-4.
2. `helm upgrade` змінює тільки ConfigMap → pods зі старим `envFrom` не оновлюються. Очікування:
   нові pods отримують нове значення. Перевірка в Task 1, Step 8 та Task 4, Step 2.
3. Образ, якого немає → hook зависає, але API працює. Очікування: release має `failed`, а клієнти
   отримують `200`. Перевірка в Task 4, Step 4.
4. Неправильний `DB_PASSWORD` на існуючому PVC → нові pods не стають ready. Очікування: rolling
   update зупиняється, а старі pods відповідають `200`. Перевірка в Task 4, Step 5.
5. Секрети або `image.tag` не задані → API не повинен стартувати з порожніми значеннями.
   Очікування: `helm template` падає з помилкою. Перевірка в Task 1, Step 7.

---

### Task 1: Chart для застосунку

**Files:**
- Create: `helm/notes-api/Chart.yaml`, `values.yaml`, `values-local.yaml`
- Create: `helm/notes-api/templates/_helpers.tpl`, `configmap.yaml`, `secret.yaml`,
  `deployment.yaml`, `service.yaml`, `ingress.yaml`, `hpa.yaml`

**Interfaces:**
- Consumes: `k8s/manifests/20-24` (день 3-4), Traefik з IngressClass `traefik` (день 4).
- Produces (для Task 2-4 та днів 7, 9):
  - template `notes-api.labels` та `notes-api.image`;
  - values `image.{repository,tag,pullPolicy}`, `ingress.{className,host}`, `resources`,
    `hpa.{minReplicas,maxReplicas,targetCPUUtilization}`, `config`, `db.{host,port,name,username}`,
    `postgres.{enabled,image,storage}`, `secret.{create,name,appKey,dbPassword}`.

- [ ] **Step 1: Завершіть день 4 та створіть гілку**

Цей план ще не закомічений. Git переносить його на нову гілку.

```bash
cd ~/laravel-k8s-aws
git add docs/interview-notes.md docs/specs/glossary.md
git commit -m "docs: add day 4 interview notes (ingress, autoscaling, debugging)"
git push -u origin day-04-ingress-hpa
gh pr create --fill --base main
gh pr checks --watch
gh pr merge --merge --delete-branch
git switch main && git pull
git switch -c day-05-helm-terraform
git add docs/plans/2026-11-05-day-05-helm-and-terraform-bootstrap.md
git commit -m "docs: add day 5 plan"
```

- [ ] **Step 2: Створіть `Chart.yaml`, `values.yaml` та `values-local.yaml`**

`helm/notes-api/Chart.yaml`:

```yaml
apiVersion: v2
name: notes-api
description: Laravel notes API with an optional in-cluster PostgreSQL
type: application
version: 0.1.0
appVersion: "0.1.0"
```

`helm/notes-api/values.yaml`:

```yaml
# Defaults for every environment. values-local.yaml overrides them for kind.
image:
  repository: notes-api
  # Required: every environment sets its own tag.
  tag: ""
  pullPolicy: IfNotPresent

ingress:
  className: traefik
  host: ""

resources:
  requests:
    cpu: 100m
    memory: 128Mi
  limits:
    memory: 256Mi

hpa:
  minReplicas: 2
  maxReplicas: 5
  targetCPUUtilization: 70

# Non-secret settings for the ConfigMap.
config:
  APP_ENV: production
  APP_DEBUG: "false"
  LOG_CHANNEL: stderr
  SESSION_DRIVER: array
  CACHE_STORE: array
  QUEUE_CONNECTION: sync

db:
  host: postgres
  port: "5432"
  name: notes
  username: notes

# In-cluster PostgreSQL. Off by default: EKS uses RDS.
postgres:
  enabled: false
  image: postgres:17-alpine
  storage: 1Gi

secret:
  # true: the chart creates the Secret from the two values below.
  # false: the Secret must already exist in the namespace.
  create: true
  name: notes-secrets
  # Never put real values here. Pass them with --set-string.
  appKey: ""
  dbPassword: ""
```

`helm/notes-api/values-local.yaml`:

```yaml
# kind cluster: local image, PostgreSQL in the chart.
image:
  tag: local

ingress:
  host: notes.localhost

postgres:
  enabled: true
```

- [ ] **Step 3: Створіть `templates/_helpers.tpl`**

```yaml
{{/* Labels for every object. Selectors use only the short "app" label. */}}
{{- define "notes-api.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/* Image reference. Fails when the environment did not set a tag. */}}
{{- define "notes-api.image" -}}
{{ .Values.image.repository }}:{{ required "image.tag is required" .Values.image.tag }}
{{- end }}
```

- [ ] **Step 4: Створіть `templates/configmap.yaml` та `templates/secret.yaml`**

`configmap.yaml`:

```yaml
# Non-secret settings. Secrets (APP_KEY, DB_PASSWORD) live in the Secret.
apiVersion: v1
kind: ConfigMap
metadata:
  name: {{ .Release.Name }}
  labels:
    {{- include "notes-api.labels" . | nindent 4 }}
data:
  {{- range $key, $value := .Values.config }}
  {{ $key }}: {{ $value | quote }}
  {{- end }}
  DB_CONNECTION: pgsql
  DB_HOST: {{ .Values.db.host | quote }}
  DB_PORT: {{ .Values.db.port | quote }}
  DB_DATABASE: {{ .Values.db.name | quote }}
  DB_USERNAME: {{ .Values.db.username | quote }}
```

`quote` обов'язковий. ConfigMap приймає тільки рядки. Без `quote` команда
`--set config.APP_DEBUG=true` передає boolean, і Helm падає з `expected string`. Ця помилка
з'явилась у чернетці Claude під час перевірки.

`secret.yaml`:

```yaml
{{- if .Values.secret.create }}
apiVersion: v1
kind: Secret
metadata:
  name: {{ .Values.secret.name }}
  labels:
    {{- include "notes-api.labels" . | nindent 4 }}
type: Opaque
stringData:
  APP_KEY: {{ required "secret.appKey is required" .Values.secret.appKey | quote }}
  DB_PASSWORD: {{ required "secret.dbPassword is required" .Values.secret.dbPassword | quote }}
{{- end }}
```

- [ ] **Step 5: Перенесіть Deployment, Service, Ingress та HPA у templates**

Скопіюйте файли та виконайте заміни:

| Звідки | Куди | Заміни |
|---|---|---|
| `k8s/manifests/21-app-deployment.yaml` | `templates/deployment.yaml` | diff нижче |
| `k8s/manifests/22-app-service.yaml` | `templates/service.yaml` | `metadata` як у diff нижче. `selector` без змін |
| `k8s/manifests/23-app-ingress.yaml` | `templates/ingress.yaml` | `metadata` як у diff нижче, `ingressClassName: {{ .Values.ingress.className }}`, `host: {{ required "ingress.host is required" .Values.ingress.host }}`, backend `name: {{ .Release.Name }}` |
| `k8s/manifests/24-app-hpa.yaml` | `templates/hpa.yaml` | `metadata` як у diff нижче, `scaleTargetRef.name: {{ .Release.Name }}`, значення з `.Values.hpa.*` |

У `templates/deployment.yaml`:

```diff
 metadata:
-  name: notes-api
-  namespace: notes
+  name: {{ .Release.Name }}
+  labels:
+    {{- include "notes-api.labels" . | nindent 4 }}
 spec:
+  # No replicas field: the HPA controls the pod count.
   selector:
     matchLabels:
       app: notes-api
   template:
     metadata:
       labels:
         app: notes-api
+      annotations:
+        # envFrom does not restart pods. A new hash changes the template and starts a rollout.
+        checksum/config: {{ include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}
+        {{- if .Values.secret.create }}
+        checksum/secret: {{ include (print $.Template.BasePath "/secret.yaml") . | sha256sum }}
+        {{- end }}
     spec:
@@
         - name: app
-          image: notes-api:local
-          imagePullPolicy: IfNotPresent
+          image: {{ include "notes-api.image" . }}
+          imagePullPolicy: {{ .Values.image.pullPolicy }}
@@
           resources:
-            requests:
-              cpu: 100m
-              memory: 128Mi
-            limits:
-              memory: 256Mi
+            {{- toYaml .Values.resources | nindent 12 }}
           envFrom:
             - configMapRef:
-                name: notes-api
+                name: {{ .Release.Name }}
             - secretRef:
-                name: notes-secrets
+                name: {{ .Values.secret.name }}
```

Вирівняйте також коментар перед `lifecycle`. У поточному файлі він має зайвий відступ.

Поле `namespace` приберіть з усіх templates. Helm бере namespace з `-n notes`. Об'єкт Namespace
не входить у chart: `helm uninstall` не повинен видаляти PVC разом з namespace.

- [ ] **Step 6: Перевірте рендер**

```bash
helm lint --strict helm/notes-api -f helm/notes-api/values-local.yaml \
  --set-string secret.appKey=x,secret.dbPassword=y
helm template notes-api helm/notes-api -n notes -f helm/notes-api/values-local.yaml \
  --set-string secret.appKey=x,secret.dbPassword=y | grep -E '^kind:' | sort | uniq -c
```

Очікуваний результат:
- `1 chart(s) linted, 0 chart(s) failed`. Рядок `[INFO] Chart.yaml: icon is recommended` не є помилкою;
- по одному `ConfigMap`, `Deployment`, `HorizontalPodAutoscaler`, `Ingress`, `Secret`, `Service`.

- [ ] **Step 7: Перевірте, що порожні значення зупиняють рендер**

```bash
helm template notes-api helm/notes-api -f helm/notes-api/values-local.yaml 2>&1 | head -1
helm template notes-api helm/notes-api --set-string secret.appKey=x,secret.dbPassword=y 2>&1 | head -1
```

Очікуваний результат: обидві команди друкують помилку `... is required`.

Запам'ятайте: `helm lint` не падає без цих значень. Claude перевірив це. Тому CI у Task 6 запускає
і `lint`, і `template`.

- [ ] **Step 8: Перевірте, що зміна config змінює template pod**

```bash
for v in false true; do
  helm template notes-api helm/notes-api -f helm/notes-api/values-local.yaml \
    --set-string secret.appKey=x,secret.dbPassword=y,config.APP_DEBUG=$v | grep checksum/config
done
```

Очікуваний результат: два різні hash. Новий hash змінює template, тому Deployment створює нові pods.

- [ ] **Step 9: Закомітьте**

```bash
git add helm/notes-api
git commit -m "feat(helm): add chart for the API"
```

---

### Task 2: PostgreSQL та міграції в chart

**Files:**
- Create: `helm/notes-api/templates/postgres-service.yaml`, `postgres-statefulset.yaml`,
  `migrate-job.yaml`

**Interfaces:**
- Consumes: values та templates з Task 1, `k8s/manifests/10, 11, 30`.
- Produces (для дня 7: ArgoCD PreSync, дня 9: RDS):
  - `postgres.enabled: false` не створює StatefulSet та Service `postgres`;
  - Job `<release>-migrate` з label `app: notes-api-migrate`, тобто `notes-api-migrate`.

- [ ] **Step 1: Перенесіть PostgreSQL**

Огорніть кожен файл у `{{- if .Values.postgres.enabled }}` ... `{{- end }}`.

| Звідки | Куди | Заміни |
|---|---|---|
| `k8s/manifests/10-postgres-service.yaml` | `templates/postgres-service.yaml` | Без `namespace`, додайте `labels`. Ім'я `postgres` не змінюйте |
| `k8s/manifests/11-postgres-statefulset.yaml` | `templates/postgres-statefulset.yaml` | Diff нижче |

```diff
 metadata:
+  # Fixed name: the PVC name comes from it (data-postgres-0). A new name means an empty DB.
   name: postgres
-  namespace: notes
+  labels:
+    {{- include "notes-api.labels" . | nindent 4 }}
@@
-          image: postgres:17-alpine
+          image: {{ .Values.postgres.image }}
@@
             - name: POSTGRES_DB
-              value: notes
+              value: {{ .Values.db.name | quote }}
             - name: POSTGRES_USER
-              value: notes
+              value: {{ .Values.db.username | quote }}
@@
                 secretKeyRef:
-                  name: notes-secrets
+                  name: {{ .Values.secret.name }}
@@
-              command: ["pg_isready", "-U", "notes", "-d", "notes"]
+              command: ["pg_isready", "-U", {{ .Values.db.username | quote }}, "-d", {{ .Values.db.name | quote }}]
@@
-  # One PVC per pod (data-postgres-0). It survives pod deletion and StatefulSet deletion.
+  # One PVC per pod (data-postgres-0). helm uninstall does not delete it.
@@
-            storage: 1Gi
+            storage: {{ .Values.postgres.storage }}
```

- [ ] **Step 2: Перенесіть Job як hook**

Скопіюйте `k8s/manifests/30-migrate-job.yaml` у `templates/migrate-job.yaml`. Замініть образ,
`configMapRef`, `secretRef` та `resources` так само, як у Deployment (Task 1, Step 5). Змініть
початок файлу:

```diff
-# Runs migrations once. A Job is immutable: to run it again, delete it first.
+# First install: runs after all objects exist (the Job needs the ConfigMap, Secret and DB).
+# Upgrade: runs before the Deployment changes, so new code meets the new schema.
 apiVersion: batch/v1
 kind: Job
 metadata:
-  name: notes-api-migrate
-  namespace: notes
+  name: {{ .Release.Name }}-migrate
+  labels:
+    {{- include "notes-api.labels" . | nindent 4 }}
+  annotations:
+    "helm.sh/hook": post-install,pre-upgrade
+    # Deletes the old Job before a new run. The last Job stays, so its logs stay readable.
+    "helm.sh/hook-delete-policy": before-hook-creation
```

Hook не є частиною release. Helm запускає його окремо на визначеному етапі. Тому:
- `--wait` чекає на завершення Job;
- `before-hook-creation` вирішує проблему незмінного Job з дня 4;
- `helm rollback` цей Job не запускає, бо annotation не має `pre-rollback`;
- `helm uninstall` не видаляє цей Job.

Чому не `pre-install`: на першому встановленні Job стартує раніше за ConfigMap та Secret. Claude
перевірив цей варіант: pod мав `CreateContainerConfigError` і текст `configmap "notes-api" not
found`, а `helm install` завершився за timeout.

Ціна `pre-upgrade`: Job читає ще **старі** ConfigMap та Secret, бо Helm оновлює їх після hook. Це
важливо, якщо міграції потребують нове значення з ConfigMap.

- [ ] **Step 3: Перевірте обидва режими**

```bash
helm template notes-api helm/notes-api -f helm/notes-api/values-local.yaml \
  --set-string secret.appKey=x,secret.dbPassword=y | grep -E '^kind:' | sort | uniq -c
helm template notes-api helm/notes-api --set image.tag=abc,ingress.host=example.test \
  --set-string secret.appKey=x,secret.dbPassword=y | grep -cE 'kind: StatefulSet|name: postgres$'
helm template notes-api helm/notes-api --set image.tag=abc,ingress.host=example.test,secret.create=false \
  | grep -cE 'kind: Secret|checksum/secret'
```

Очікуваний результат:
- перша команда: `Job` та `StatefulSet` по 1, `Service` 2, інші типи по 1;
- друга команда: `0`;
- третя команда: `0`.

- [ ] **Step 4: Закомітьте**

```bash
git add helm/notes-api
git commit -m "feat(helm): add PostgreSQL and migration hook"
```

---

### Task 3: Перенесення кластера на Helm

**Files:**
- Delete: `k8s/manifests/` (усі файли)

**Interfaces:**
- Consumes: chart з Tasks 1-2, `.env`, PVC `data-postgres-0`.
- Produces (для Task 4 та днів 6-8): release `notes-api` з `STATUS: deployed`, масив `SECRETS`
  у shell.

- [ ] **Step 1: Зробіть backup та перевірте пароль**

```bash
kubectl -n notes exec postgres-0 -- pg_dump -U notes notes > ~/notes-backup-day5.sql
grep -c 'COPY public.notes' ~/notes-backup-day5.sql
[ "$(kubectl -n notes get secret notes-secrets -o jsonpath='{.data.DB_PASSWORD}' | base64 -d)" = \
  "$(grep '^DB_PASSWORD=' .env | cut -d= -f2-)" ] && echo same || echo DIFFERENT
```

Очікуваний результат: `1`, потім `same`.

Якщо команда друкує `DIFFERENT`, зупиніться. Новий Secret не підійде до існуючої бази.

- [ ] **Step 2: Побачте конфлікт власності**

```bash
SECRETS=(--set-string "secret.appKey=$(grep '^APP_KEY=' .env | cut -d= -f2-)"
         --set-string "secret.dbPassword=$(grep '^DB_PASSWORD=' .env | cut -d= -f2-)")
LOCAL=(-n notes -f helm/notes-api/values-local.yaml)
helm install notes-api helm/notes-api "${LOCAL[@]}" "${SECRETS[@]}" --wait --timeout 3m 2>&1 | cut -c1-120
```

Очікуваний результат: `INSTALLATION FAILED ... exists and cannot be imported into the current
release`.

Helm не бере чужі об'єкти без labels та annotations власника. Так він захищає об'єкти, які створив
не він. Масиви `SECRETS` та `LOCAL` живуть тільки в цьому терміналі. У новому терміналі створіть їх
знову.

- [ ] **Step 3: Видаліть об'єкти, але не namespace та не PVC**

Не використовуйте `kubectl delete -f k8s/manifests/`. Цей каталог містить `00-namespace.yaml`.
Видалення namespace видаляє PVC, а StorageClass `standard` має reclaim policy `Delete`. Дані
зникнуть.

```bash
kubectl -n notes delete deploy/notes-api statefulset/postgres hpa/notes-api ingress/notes-api \
  svc/notes-api svc/postgres configmap/notes-api job/notes-api-migrate secret/notes-secrets
kubectl -n notes get pvc
```

Очікуваний результат: PVC `data-postgres-0` має `STATUS Bound`.

- [ ] **Step 4: Встановіть chart**

```bash
helm install notes-api helm/notes-api "${LOCAL[@]}" "${SECRETS[@]}" --wait --timeout 5m
kubectl -n notes get pods,job,pvc
kubectl -n notes logs job/notes-api-migrate
curl -s -H 'Accept: application/json' http://notes.localhost/api/notes; echo
```

Очікуваний результат:
- `STATUS: deployed`, `REVISION: 1`, команда триває ~10 секунд;
- 2 pods `notes-api` мають `1/1`, `postgres-0` має `1/1`, Job має `Complete`;
- PVC має той самий `VOLUME`, що й у Step 3;
- лог Job: `INFO  Nothing to migrate.`;
- API повертає вашу нотатку з дня 3 (`"id":1`).

Це головна умова дня: одна команда запускає все.

На порожній БД той самий Job виконує 4 міграції. Claude перевірив це в окремому namespace.

- [ ] **Step 5: Видаліть маніфести**

Chart тепер єдине джерело правди. Дві копії швидко стають різними.

```bash
git rm -r k8s/manifests
git commit -m "refactor(k8s): replace raw manifests with the Helm chart"
```

---

### Task 4: Releases, rollback та drills

**Files:** немає. Цей task дає матеріал для теорії (Q1).

**Interfaces:**
- Consumes: release `notes-api`, масиви `SECRETS` та `LOCAL` (Task 3, Step 2).
- Produces: нічого. В кінці release має `STATUS: deployed`, а API відповідає `200`.

Номери ревізій нижче правильні, якщо ви не запускали інших `helm upgrade` після Task 3. Якщо ви
запускали, беріть номери з `helm history`.

- [ ] **Step 1: Подивіться, де Helm зберігає release**

```bash
helm -n notes history notes-api
kubectl -n notes get secret -l owner=helm,name=notes-api
helm -n notes get values notes-api | grep -c dbPassword
```

Очікуваний результат:
- одна ревізія, `Install complete`;
- Secret `sh.helm.release.v1.notes-api.v1`;
- `1`: Helm зберігає ваш пароль у release.

Тому право `get secrets` у namespace дає доступ і до цих значень. Значення `--set-string` також
видно в `ps` під час роботи команди. Production-практика — `secret.create: false` та External
Secrets Operator (spec, секція 7).

- [ ] **Step 2: Змініть config без зміни образу**

Термінал 2:

```bash
end=$((SECONDS+25)); while [ $SECONDS -lt $end ]; do
  curl -s -o /dev/null -m 5 -w '%{http_code}\n' -H 'Accept: application/json' http://notes.localhost/api/notes
done | sort | uniq -c
```

Термінал 1:

```bash
helm upgrade notes-api helm/notes-api "${LOCAL[@]}" "${SECRETS[@]}" \
  --set-string config.APP_DEBUG=true --wait --timeout 5m
kubectl -n notes exec deploy/notes-api -- printenv APP_DEBUG
```

Очікуваний результат:
- `REVISION: 2`, `printenv` друкує `true`;
- термінал 2: тільки `200` (~1000 запитів). `preStop` з дня 4 працює і в chart.

Ви бачите різницю з днем 4. Там після зміни треба було запускати `rollout restart`. Тут нові pods
створює annotation `checksum/config`.

Це демонстрація. Не вмикайте `APP_DEBUG=true` у реальному середовищі: застосунок показує деталі
помилок клієнтам.

- [ ] **Step 3: Поверніться до ревізії 1**

```bash
helm rollback notes-api 1 -n notes --wait --timeout 5m
kubectl -n notes exec deploy/notes-api -- printenv APP_DEBUG
helm -n notes history notes-api
```

Очікуваний результат: `false`. Історія має 3 ревізії, а остання має опис `Rollback to 1`.

Rollback не повертається назад в історії. Він створює **нову** ревізію зі змістом старої. Rollback
також не змінює схему БД: Helm не знає про міграції.

- [ ] **Step 4: Спробуйте образ, якого немає**

```bash
helm upgrade notes-api helm/notes-api "${LOCAL[@]}" "${SECRETS[@]}" \
  --set image.tag=does-not-exist --wait --timeout 60s 2>&1 | cut -c1-140
kubectl -n notes get pods
kubectl -n notes get deploy notes-api -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}'
curl -s -o /dev/null -w '%{http_code}\n' http://notes.localhost/health
helm -n notes history notes-api | tail -1 | cut -c1-90
```

Очікуваний результат:
- через 60 секунд помилка `pre-upgrade hooks failed`;
- pod `notes-api-migrate-...` має `ErrImagePull` або `ImagePullBackOff`;
- Deployment досі має `notes-api:local`, а `/health` повертає `200`;
- ревізія 4 має `failed`.

Hook спрацював як запобіжник: Helm зупинився ще до зміни Deployment.

Поверніть стан. Rollback не запускає hook, тому завислий Job треба видалити вручну:

```bash
helm rollback notes-api 3 -n notes --wait --timeout 3m
kubectl -n notes delete job notes-api-migrate
```

Прапорець `--rollback-on-failure` робить rollback автоматично. Claude перевірив і його: завислий
Job у цьому випадку теж залишається.

- [ ] **Step 5: Спробуйте неправильний пароль БД**

```bash
helm upgrade notes-api helm/notes-api "${LOCAL[@]}" --set-string "${SECRETS[2]}" \
  --set-string secret.dbPassword=WRONG --wait --timeout 60s 2>&1 | cut -c1-140
kubectl -n notes get pods
curl -s -o /dev/null -w '%{http_code}\n' -H 'Accept: application/json' http://notes.localhost/api/notes
```

Очікуваний результат:
- через 60 секунд помилка `Deployment/notes/notes-api not ready`;
- новий pod має `0/1`, два старі мають `1/1`, API повертає `200`;
- Job має `Completed`: він запускався зі старим Secret.

Readiness probe зупинила rolling update. Але Secret уже містить неправильний пароль. Якщо старий pod
зараз перезапуститься, він теж не підключиться до БД. Тому виправте стан одразу:

```bash
helm rollback notes-api 5 -n notes --wait --timeout 3m
curl -s -o /dev/null -w '%{http_code}\n' -H 'Accept: application/json' http://notes.localhost/api/notes
```

Очікуваний результат: `200`, pod з `0/1` зникає.

- [ ] **Step 6: Перевірте `helm uninstall` та повторне встановлення**

```bash
helm uninstall notes-api -n notes
sleep 20
kubectl -n notes get pods,job,pvc,secret
helm install notes-api helm/notes-api "${LOCAL[@]}" "${SECRETS[@]}" --wait --timeout 5m
curl -s -H 'Accept: application/json' http://notes.localhost/api/notes; echo
helm -n notes history notes-api
```

Очікуваний результат:
- після `uninstall` залишаються тільки PVC та завершений Job з його pod. Secret зник;
- після `install` API повертає нотатку `"id":1`;
- історія знову починається з ревізії 1.

PVC створює StatefulSet через `volumeClaimTemplates`, а не Helm. Тому Helm його не видаляє. Job є
hook, тому Helm теж його не видаляє. Історія зникла разом з release Secret.

---

### Task 5: Terraform `bootstrap/`

**Files:**
- Create: `terraform/bootstrap/versions.tf`, `variables.tf`, `main.tf`, `outputs.tf`
- Create: `terraform/bootstrap/.terraform.lock.hcl` (генерує `terraform init`)

**Interfaces:**
- Consumes: `aws login` (день 1), region `eu-north-1`.
- Produces (для днів 6, 8, 9):
  - bucket `laravel-k8s-aws-tfstate-<account_id>` з versioning, encryption та public access block;
  - output `state_bucket_name`. Його значення йде в блок `backend "s3"` модулів `base/` та `eks/`.

Claude не створював ці ресурси. Звіряйте результат особливо уважно й покажіть помилки, якщо вони є.
Ціна bucket з кількома KB state близька до $0.

- [ ] **Step 1: Встановіть Terraform та увійдіть в AWS**

```bash
sudo pacman -S terraform
terraform version
aws login
eval "$(aws configure export-credentials --format env)"
aws sts get-caller-identity --query Arn --output text
```

Очікуваний результат: `Terraform v1.15.9` або новіша, а ARN містить `assumed-role`.

`eval` потрібен, бо Terraform може не прочитати credentials `aws login` (spec, секція 5). Ці змінні
живуть тільки в цьому терміналі.

- [ ] **Step 2: Створіть модуль**

`terraform/bootstrap/versions.tf`:

```hcl
terraform {
  # 1.10: first version with S3 native locking (use_lockfile).
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.72"
    }
  }

  # No backend block: this module keeps its state in a local file (chicken-and-egg).
}

provider "aws" {
  region = var.region
}
```

`terraform/bootstrap/variables.tf`:

```hcl
variable "region" {
  description = "AWS region for the state bucket"
  type        = string
  default     = "eu-north-1"
}
```

`terraform/bootstrap/main.tf`:

```hcl
data "aws_caller_identity" "current" {}

# Bucket names are global. The account ID makes this name unique.
resource "aws_s3_bucket" "state" {
  bucket = "laravel-k8s-aws-tfstate-${data.aws_caller_identity.current.account_id}"

  # terraform destroy must not delete the state of base/ and eks/.
  lifecycle {
    prevent_destroy = true
  }
}

# Old state versions stay available: a broken state can be restored.
resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# State can contain passwords. It must never become public.
resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}
```

`terraform/bootstrap/outputs.tf`:

```hcl
output "state_bucket_name" {
  description = "Bucket for the backend block of base/ and eks/"
  value       = aws_s3_bucket.state.id
}
```

- [ ] **Step 3: Перевірте код та подивіться план**

```bash
cd ~/laravel-k8s-aws/terraform/bootstrap
terraform init
terraform fmt -check
terraform validate
terraform plan
```

Очікуваний результат: `Success! The configuration is valid.`, `Plan: 4 to add, 0 to change, 0 to
destroy.`

Прочитайте план до наступного кроку. Він має створити тільки ці 4 ресурси.

- [ ] **Step 4: Застосуйте план**

```bash
terraform apply
B=$(terraform output -raw state_bucket_name); echo $B
aws s3api get-bucket-versioning --bucket $B --query Status --output text
aws s3api get-bucket-encryption --bucket $B \
  --query 'ServerSideEncryptionConfiguration.Rules[0].ApplyServerSideEncryptionByDefault.SSEAlgorithm' --output text
aws s3api get-public-access-block --bucket $B --query PublicAccessBlockConfiguration
```

Введіть `yes`, коли Terraform запитає підтвердження.

Очікуваний результат: `Apply complete! Resources: 4 added`, ім'я bucket, `Enabled`, `AES256`, а всі
4 поля public access block мають `true`.

- [ ] **Step 5: Перевірте захист від видалення**

```bash
terraform plan -destroy 2>&1 | grep -E 'Instance cannot be destroyed|prevent_destroy' | head -2
```

Очікуваний результат: `Instance cannot be destroyed`.

- [ ] **Step 6: Подивіться на блокування state**

Цей drill використовує тимчасовий каталог поза репозиторієм. Він не створює ресурсів.

Термінал 1 (підставте ім'я bucket замість `<B>`):

```bash
mkdir -p /tmp/tf-lock-drill && cd /tmp/tf-lock-drill
cat > main.tf <<'EOF'
terraform {
  backend "s3" {
    bucket       = "<B>"
    key          = "drill/terraform.tfstate"
    region       = "eu-north-1"
    encrypt      = true
    use_lockfile = true
  }
}

resource "terraform_data" "drill" {
  input = "lock"
}
EOF
terraform init
terraform apply
```

Коли команда запитає `Enter a value`, нічого не вводьте. Вона тримає блокування.

Термінал 2 (спершу виконайте `eval` зі Step 1):

```bash
cd /tmp/tf-lock-drill
terraform plan -input=false 2>&1 | grep -E 'Error acquiring the state lock|Path:|Who:'
aws s3 ls s3://<B>/drill/
```

Очікуваний результат: `Error acquiring the state lock` та файл `terraform.tfstate.tflock` у bucket.

Термінал 1: введіть `no`. Потім виконайте в терміналі 2:

```bash
aws s3 ls s3://<B>/drill/
rm -rf /tmp/tf-lock-drill
```

Очікуваний результат: `.tflock` більше немає. State не створено, бо ви не підтвердили `apply`.

Це той самий механізм, який захистить `base/` та `eks/`. Умовний запис S3 дозволяє створити
`.tflock` тільки одному процесу.

- [ ] **Step 7: Перевірте, що state не потрапить у Git, та закомітьте**

```bash
cd ~/laravel-k8s-aws
git status --short terraform/
git add terraform/bootstrap
git diff --cached --name-only
git commit -m "feat(terraform): add bootstrap module for the state bucket"
```

Очікуваний результат: 5 файлів (`.terraform.lock.hcl` та 4 файли `.tf`). Файлів `terraform.tfstate`
та каталогу `.terraform/` немає.

`.terraform.lock.hcl` має бути в Git: він фіксує точні версії providers. Файл
`terraform/bootstrap/terraform.tfstate` існує тільки на вашому ноутбуці. Не видаляйте його. Якщо він
зникне, поверніть керування bucket через `terraform import`.

---

### Task 6: CI для chart та Terraform

**Files:**
- Modify: `.github/workflows/ci.yml`

**Interfaces:**
- Consumes: chart (Tasks 1-2), `terraform/bootstrap/` (Task 5).
- Produces (для днів 6, 8): jobs `chart` та `terraform`. Модулі `base/` та `eks/` додають кроки в
  job `terraform`.

- [ ] **Step 1: Додайте jobs у кінець `.github/workflows/ci.yml`**

```yaml
  chart:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v5

      - uses: azure/setup-helm@v5
        with:
          version: v4.3.0

      # Dummy secrets: the chart fails without them, and CI has no real values.
      - name: Lint chart
        run: >-
          helm lint --strict helm/notes-api -f helm/notes-api/values-local.yaml
          --set-string secret.appKey=ci,secret.dbPassword=ci

      # helm lint ignores "required". Only a real render catches a missing value.
      - name: Render with local values
        run: >-
          helm template notes-api helm/notes-api -f helm/notes-api/values-local.yaml
          --set-string secret.appKey=ci,secret.dbPassword=ci

      - name: Render without PostgreSQL and Secret (EKS mode)
        run: >-
          helm template notes-api helm/notes-api
          --set image.tag=ci,ingress.host=example.test,secret.create=false

  terraform:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v5

      - uses: hashicorp/setup-terraform@v4
        with:
          terraform_version: 1.15.9

      - name: Format
        run: terraform fmt -check -recursive terraform

      # -backend=false: CI has no AWS access and does not need it for validate.
      - name: Validate bootstrap
        run: |
          terraform -chdir=terraform/bootstrap init -backend=false -input=false
          terraform -chdir=terraform/bootstrap validate
```

- [ ] **Step 2: Перевірте команди локально**

```bash
helm template notes-api helm/notes-api --set image.tag=ci,ingress.host=example.test,secret.create=false >/dev/null && echo ok
terraform fmt -check -recursive terraform && echo ok
```

Очікуваний результат: `ok` двічі.

- [ ] **Step 3: Закомітьте**

```bash
git add .github/workflows/ci.yml
git commit -m "ci: check Helm chart and Terraform on pull requests"
```

---

### Task 7: Теорія та pull request

**Files:**
- Modify: `docs/interview-notes.md`

- [ ] **Step 1: Додайте розділ дня 5**

Додайте після розділу Day 4 у `docs/interview-notes.md`:

```markdown
## Day 5: Helm and Terraform state

1. What is a Helm release and where does Helm store its history (Task 4, Step 1)?
   What does `helm rollback` do, and what does it not undo (Task 4, Step 3)?
   Why does the migration hook use `post-install,pre-upgrade` and not `pre-install`?
2. What is Terraform state and why must it not be in Git?
   How does locking protect it (Task 5, Step 6)? How does `use_lockfile` differ from DynamoDB?
   Why does `bootstrap/` keep its own state locally?
```

- [ ] **Step 2: Дайте відповіді**

- Q1-Q2: формат A, по 50 хвилин. Напишіть у сесії Claude: "Поясни Q1 дня 5 у форматі A".
- Відповідь — 3-5 речень, які ви скажете вголос за 1 хвилину. Деталі — у підрозділ «Deeper».

Після кожної відповіді попросіть review.

- [ ] **Step 3: Закомітьте та відкрийте pull request**

```bash
git add docs/interview-notes.md
git commit -m "docs: add day 5 interview notes (Helm, Terraform state)"
git push -u origin day-05-helm-terraform
gh pr create --fill --base main
gh pr checks --watch
```

Очікуваний результат: jobs `app`, `docker`, `chart` та `terraform` зелені.

Якщо хоча б один job червоний, не виконуйте наступну команду. Спершу виправте причину.

```bash
gh pr merge --merge --delete-branch
git switch main && git pull
```

---

## Результат дня 5

- [ ] Одна команда `helm install` запускає API, PostgreSQL та міграції.
- [ ] Нотатка `"id":1` з дня 3 пережила перехід на Helm та `helm uninstall`.
- [ ] `helm rollback` повертає конфігурацію, а історія показує нову ревізію.
- [ ] Образ, якого немає, та неправильний пароль не зупинили API.
- [ ] `k8s/manifests/` видалено. `k8s/kind-config.yaml` та values для Traefik і metrics-server
      залишились.
- [ ] Bucket state має versioning, encryption та public access block. Terraform не дає видалити
      bucket.
- [ ] Ви бачили `Error acquiring the state lock` та файл `.tflock`.
- [ ] CI запускає `helm lint`, `helm template`, `terraform fmt -check` та `terraform validate`.
- [ ] `docs/interview-notes.md` має розділ "Day 5" з 2 відповідями.
- [ ] PR дня 5 змерджений, гілку видалено.

Кластер не видаляйте. Дні 6-8 працюють у ньому. Файл `~/notes-backup-day5.sql` містить ваші дані.
Видаліть його, коли переконаєтесь, що все працює.
