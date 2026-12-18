# Покрокова інструкція

## 0. Акаунт та інструменти
1. Увімкніть MFA на root. Створіть IAM-користувача `terraform` з `AdministratorAccess` та access key; під root далі не працюйте.
   Цей користувач є винятком із правила «все в Terraform» (без нього Terraform не запуститься). Узгодьте це з викладачем.
2. Встановіть Git, Docker (має бути запущений), AWS CLI v2, Terraform ≥ 1.9. У Windows виконуйте все у WSL2 (потрібен bash).
3. `aws configure` (ключ користувача terraform, регіон `eu-central-1`), перевірка: `aws sts get-caller-identity`.

## 1. Локальна перевірка
    cp .env.example .env
    docker compose up --build -d
    curl http://localhost:8000/rivers
    docker compose down && docker compose up -d    # дані залишаються у volume pgdata

## 2. GitHub
Створіть порожній репозиторій, потім:

    git init -b main && git add . && git commit -m "Lab 1"
    git remote add origin https://github.com/OWNER/REPO.git
    git push -u origin main

Перший запуск виконає лише `test`: деплой пропускається, поки немає змінної `AWS_ROLE_ARN`.

## 3. Змінні Terraform
    cd infra
    cp terraform.tfvars.example terraform.tfvars

Впишіть email і `github_repo`. **Увага:** репозиторії, створені після 15.07.2026, мають в OIDC формат `owner@ID/repo@ID`.
ID можна взяти так (для приватного репозиторію потрібен `gh auth login`):

    gh api repos/OWNER/REPO --jq '"\(.owner.login)@\(.owner.id)/\(.name)@\(.id)"'

## 4. Розгортання
    terraform init
    terraform apply -target=aws_budgets_budget.monthly   # спочатку бюджет
    terraform apply                                      # ~10–15 хв
    terraform output

`-target` тут потрібен лише для порядку; попередження Terraform про нього очікуване.

## 5. Увімкнення CD
GitHub → Settings → Secrets and variables → Actions → **Variables** → `AWS_ROLE_ARN` = значення `github_role_arn`.
Вставте `url` у README, зробіть commit і push: запуститься повний деплой.

## 6. Перевірка
    URL=$(terraform -chdir=infra output -raw url)
    curl $URL/health
    curl -X POST $URL/cities -H 'Content-Type: application/json' -d '{"name":"Черкаси","country":"Україна"}'
    curl $URL/cities
    ./scripts/db-query.sh          # дані прямо з RDS

## 7. На захисті: зміна коду
Змініть `version="1.0"` на `"1.1"` в `app/main.py`, commit, push. Дочекайтеся зеленого workflow і відкрийте `$URL/docs`.

Відкат: `aws ecs update-service --cluster rivers --service rivers --task-definition rivers:N` (N: попередня ревізія).

## 8. Після захисту
    cd infra && terraform destroy

## Вартість і проблеми
- NAT Gateway, ALB, RDS, Fargate та публічні IPv4 платні: орієнтовно $3 на добу, з кредитів або грошима. Перевірте умови свого Free Tier у Billing.
- `Not authorized to perform sts:AssumeRoleWithWebIdentity`: неправильний `github_repo` (формат з ID чи без).
- OIDC provider `already exists`: `terraform import aws_iam_openid_connect_provider.github <ARN>`.
- Сервіс не стає healthy: `aws logs tail /ecs/rivers --since 15m`.
- State зберігається локально і містить пароль БД: не комітьте і не губіть його до `destroy`.

# Виконання вимог

| Вимога | Доказ у коді | Як показати |
|---|---|---|
| 1. Зафіксований базовий образ, шари, не root | `app/Dockerfile`: `python:3.13-slim-bookworm`, requirements до коду, `USER appuser` | `docker compose exec app id` |
| 1. Compose і volume | `compose.yaml`: `db`, `app`, `pgdata` | крок 1 |
| 2. ECR, RDS, Fargate в Terraform | `infra/app.tf`, `infra/data.tf` | `terraform state list` |
| 2. Секрет поза репозиторієм | `random_password` → SSM SecureString → `secrets` у task definition | `git grep postgresql://` (лише compose зі змінною) |
| 2. destroy без залишку | `force_delete`, `skip_final_snapshot`, `task_cleanup` | `terraform destroy`, далі перевірити консоль |
| 3. Приватна БД | підмережі 2–3, `publicly_accessible = false` | консоль RDS |
| 3. БД лише від SG застосунку | правило `db_from_app` | консоль Security Groups |
| 3. Мінімум портів | ззовні лише ALB:80; задача без публічного IP | `curl` на порт 8000 не відповідає |
| 4. ALB і health check | `aws_lb`, target group з `path = "/health"` | Target Group: healthy |
| 5. push → build → ECR (SHA) → ECS | `deploy.yml` | крок 7 |
| 5. OIDC без ключів | `infra/cicd.tf`, `id-token: write` | у GitHub Secrets порожньо |
| Обмеження: бюджет | `aws_budgets_budget` | AWS Budgets |

Бонус, отриманий побіжно: Swagger UI на `/docs` (завдання 8). Логи вже йдуть у CloudWatch, але для завдання 7 бракує дашборда й алерта.
