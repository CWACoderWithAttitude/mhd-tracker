.DEFAULT_GOAL := help

# ANSI color codes
CYAN   := \033[36m
GREEN  := \033[32m
YELLOW := \033[33m
RESET  := \033[0m

AWS_REGION ?= eu-central-1
DATABASE_URL ?= $(shell grep -E '^DATABASE_URL=' .env.local 2>/dev/null | cut -d '=' -f 2- | tr -d '"')

.PHONY: help install install-backend install-frontend build run run-ssl cert dev-backend dev-frontend test test-v seed clean clean-db ci ci-local ci-act sqlite2pgsql sam-requirements sam-build sam-package sam-deploy sam-local sam-test

help: ## Show this help message
	@echo ""
	@echo "  $(CYAN)MHD Tracker$(RESET) - Build & Execution Targets"
	@echo "  -------------------------------------------------"
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  $(GREEN)%-18s$(RESET) %s\n", $$1, $$2}'
	@echo ""

install: install-backend install-frontend lint_fix ## Install all backend (uv) and frontend (npm) dependencies
	@echo "$(GREEN)✓ All dependencies installed successfully!$(RESET)"

install-backend: ## Install Python dependencies using uv
	@echo "$(CYAN)Syncing Python virtualenv with uv...$(RESET)"
	uv sync

install-frontend: ## Install frontend npm packages
	@echo "$(CYAN)Installing npm packages for frontend...$(RESET)"
	cd frontend && npm install

build: install ## Build frontend assets into frontend/dist for production
	@echo "$(CYAN)Building frontend with Vite...$(RESET)"
	cd frontend && npm run build
	@echo "$(GREEN)✓ Frontend assets compiled to frontend/dist$(RESET)"

cert: ## Generate self-signed SSL certificate for local HTTPS (certs/)
	@echo "$(CYAN)Checking / generating SSL certificate...$(RESET)"
	@mkdir -p certs
	@if [ ! -f certs/cert.pem ] || [ ! -f certs/key.pem ]; then \
		openssl req -x509 -newkey rsa:2048 -nodes -keyout certs/key.pem -out certs/cert.pem -days 365 -subj "/CN=mhd-tracker" 2>/dev/null; \
		echo "$(GREEN)✓ New SSL certificate generated in certs/$(RESET)"; \
	else \
		echo "$(GREEN)✓ SSL certificates already exist in certs/$(RESET)"; \
	fi

run: code_check_format build ## Build frontend & run HTTP server (http://0.0.0.0:8000)
	@echo "$(GREEN)=====================================================$(RESET)"
	@echo "$(GREEN) Starting MHD Tracker on http://0.0.0.0:8000 $(RESET)"
	@echo "$(GREEN) Accessible on your local Wi-Fi from mobile devices  $(RESET)"
	@echo "$(GREEN)=====================================================$(RESET)"
	uv run uvicorn app.main:app --host 0.0.0.0 --port 8000

run-ssl: code_check_format build cert ## Build frontend & run HTTPS server (https://0.0.0.0:8000) for mobile live camera
	@echo "$(GREEN)=====================================================$(RESET)"
	@echo "$(GREEN) Starting HTTPS MHD Tracker on https://0.0.0.0:8000 $(RESET)"
	@echo "$(GREEN) Unlocks live camera scanning on iPhone & Android   $(RESET)"
	@echo "$(GREEN) (Accept self-signed certificate in mobile browser) $(RESET)"
	@echo "$(GREEN)=====================================================$(RESET)"
	uv run uvicorn app.main:app --reload --host 0.0.0.0 --port 8000 --ssl-keyfile certs/key.pem --ssl-certfile certs/cert.pem
	#uv run uvicorn app.main:app --host 0.0.0.0 --port 8000 --ssl-keyfile certs/key.pem --ssl-certfile certs/cert.pem


dev-backend: code_reformat ## Run FastAPI backend with live reload (http://localhost:8000)
	@echo "$(CYAN)Starting FastAPI backend with live reload...$(RESET)"
	uv run uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload

dev-frontend: ## Run Vite frontend development server (http://localhost:5173)
	@echo "$(CYAN)Starting Vite frontend dev server with HMR...$(RESET)"
	cd frontend && npm run dev

test: ## Run unit and integration tests with pytest and vitest
	@echo "$(CYAN)Running backend tests with pytest...$(RESET)"
	uv run pytest
	@echo "$(CYAN)Running frontend tests with vitest...$(RESET)"
	cd frontend && npm run test


test-v: ## Run pytest with verbose output
	@echo "$(CYAN)Running pytest with verbose details...$(RESET)"
	uv run pytest -v

seed: ## Populate SQLite database with sample groceries
	@echo "$(CYAN)Seeding sample grocery data...$(RESET)"
	uv run python seed_demo.py

clean: ## Clean build artifacts, temporary cache files
	@echo "$(YELLOW)Cleaning caches and temporary files...$(RESET)"
	rm -rf frontend/dist
	rm -rf .pytest_cache
	rm -rf .coverage coverage frontend/coverage site
	find . -type d -name "__pycache__" -exec rm -rf {} +
	@echo "$(GREEN)✓ Workspace cleaned.$(RESET)"

clean-db: ## Reset SQLite database (removes mhd_tracker.db)
	@echo "$(YELLOW)Removing mhd_tracker.db...$(RESET)"
	rm -f mhd_tracker.db
	@echo "$(GREEN)✓ Database reset. Next run will initialize a fresh database.$(RESET)"

ci: ci-local ## Alias for ci-local

ci-local: ## Run complete CI pipeline locally (lint, tests, coverage, build, site)
	@echo "$(CYAN)Running local CI pipeline...$(RESET)"
	uv run python scripts/run_ci_local.py

ci-act: ## Run GitHub Actions workflow locally via nektos/act in Docker
	@if command -v act >/dev/null 2>&1; then \
		echo "$(CYAN)Running GitHub Actions locally with act...$(RESET)"; \
		TOKEN_ARG=""; \
		if [ -n "$$GITHUB_TOKEN" ]; then \
			TOKEN_ARG="-s GITHUB_TOKEN=$$GITHUB_TOKEN"; \
		fi; \
		act pull_request $$TOKEN_ARG --container-architecture linux/amd64; \
	else \
		echo "$(YELLOW)act is not installed.$(RESET)"; \
		echo "To run GitHub Actions locally with Docker, install 'act':"; \
		echo "  macOS (Homebrew): brew install act"; \
		echo "  Linux: curl -s https://raw.githubusercontent.com/nektos/act/master/install.sh | sudo bash"; \
		echo "  Windows (Scoop): scoop install act"; \
		echo "Or run the fast local native pipeline with:"; \
		echo "  make ci-local"; \
		exit 1; \
	fi

build-fe-image: ## Build Docker image for frontend (mhd-tracker-frontend)
	@echo "$(CYAN)Building Docker image for frontend...$(RESET)"
	docker build -t mhd-tracker-frontend ./frontend

now=$(shell date +%Y-%m-%d_%H_%M)
db_dump:
	sqlite3 mhd_tracker.db .dump > $(now)_mhd_tracker.db.dump

db_import:
	sqlite mhd_tracker.db < mhd_tracker.db.dump

#
# https://www.google.com/search?client=safari&rls=en&q=uv+python+3.14+baseimage&ie=UTF-8&oe=UTF-8
#
build-be-image:
	@echo "$(CYAN)Building Docker image for backend...$(RESET)"
	docker build --rm=true -t mhd-tracker-backend -f Dockerfile.backend .
run-be-image:
	@echo "$(CYAN)Running Docker image for backend...$(RESET)"
	docker run -i --rm -p 9000:8000 -t mhd-tracker-backend

sqlite2pgsql: ## Migrate SQLite database (mhd_tracker.db) to Neon PostgreSQL
	@echo "$(CYAN)Migrating SQLite database to Neon PostgreSQL...$(RESET)"
	uv run python scripts/migrate_sqlite_to_pg.py
	@echo "$(GREEN)✓ Migration completed successfully!$(RESET)"

dev_mode:
	DATABASE_URL="sqlite:///./mhd_tracker.db" make run-ssl

lint:
	uv run ruff check .
lint_fix:
	uv run ruff check --fix .

code_check_format:
	uv run black --check .

code_reformat:
	uv run black .

# ---- SAM deployment targets ----

sam-requirements: ## Generate requirements.txt from uv for SAM packaging
	@echo "$(CYAN)Generating requirements.txt with uv...$(RESET)"
	uv export --format requirements-txt --no-dev --no-hashes -o requirements.txt

sam-build: build sam-requirements ## Build frontend and package SAM application
	@echo "$(CYAN)Running SAM build in container...$(RESET)"
	SAM_CLI_TELEMETRY=0 sam build --use-container

sam-package: sam-build ## Package SAM app using managed S3 bucket
	@echo "$(CYAN)Packaging SAM app ($(AWS_REGION))...$(RESET)"
	SAM_CLI_TELEMETRY=0 sam package --output-template-file packaged.yaml --resolve-s3 --region $(AWS_REGION)


sam-deploy: sam-build ## Deploy SAM stack to AWS Lambda
	@echo "$(CYAN)Deploying SAM stack to AWS ($(AWS_REGION))...$(RESET)"
	SAM_CLI_TELEMETRY=0 sam deploy \
		--template-file .aws-sam/build/template.yaml \
		--stack-name mhd-tracker-prod \
		--resolve-s3 \
		--capabilities CAPABILITY_IAM \
		--parameter-overrides DatabaseUrl='$(DATABASE_URL)' \
		--region $(AWS_REGION) \
		--no-fail-on-empty-changeset

sam-local: ## Run SAM local API gateway on http://127.0.0.1:3000
	@echo "$(CYAN)Starting SAM local API on http://127.0.0.1:3000 ...$(RESET)"
	SAM_CLI_TELEMETRY=0 AWS_ACCESS_KEY_ID=mock AWS_SECRET_ACCESS_KEY=mock AWS_DEFAULT_REGION=eu-central-1 sam local start-api --warm-containers EAGER

sam-test: test ## Run test suite before deployment
	@echo "$(GREEN)✓ Pre-deployment tests passed!$(RESET)"

sam-delete-failed-deploy:
	aws cloudformation delete-stack --stack-name mhd-tracker-prod --region $(AWS_REGION)

sam-describe:
	aws cloudformation describe-stacks --stack-name mhd-tracker-prod --region $(AWS_REGION)

run-pre-commit:
	 uv run pre-commit run gitleaks --all-files || true