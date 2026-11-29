# AWS SAM Build & Local Testing – Analysis, Findings & Verification

This document summarizes the root-cause analysis, configuration fixes, and local verification results for running **MHD Tracker** in AWS SAM locally prior to cloud deployment.

---

## 1. Executive Summary & Status

| Area | Status | Notes |
|---|---|---|
| **Container Runtime** | ✅ Fixed | OrbStack (`/Applications/OrbStack.app`) launched; Docker API reachable at `~/.orbstack/run/docker.sock`. |
| **AWS Credentials / Botocore** | ✅ Fixed | Mock AWS credentials and `SAM_CLI_TELEMETRY=0` injected in `sam-local` to bypass expired SSO token. |
| **Dependency Resolution** | ✅ Fixed | Pinned compatible dependencies in `pyproject.toml` and exported clean `requirements.txt` with `uv`. |
| **Linux Wheel Compatibility** | ✅ Fixed | Switched Lambda runtime to `python3.12` (Amazon Linux 2023 with glibc 2.34) and arm64 Graviton. Built with `--use-container`. |
| **Database Fallback & Writable FS** | ✅ Fixed | `app/database.py` handles empty `DATABASE_URL` and uses `/tmp/mhd_tracker.db` in Lambda read-only environment. |
| **Makefile & Tooling** | ✅ Fixed | Eliminated duplicate/malformed Makefile targets; added `.aws-sam` to ignore lists for Black and Ruff. |
| **Local SAM Invoke Verification** | ✅ Verified | Direct invocation returns `HTTP 200` for `/docs` (Swagger UI) and `/api/items` (JSON). |

---

## 2. Issues Encountered & Root Causes

```mermaid
flowchart TD
    A["make sam-local / make sam-test"] --> B{"Issue 1: Docker/Finch Missing"}
    B -->|Fix: Start OrbStack| C{"Issue 2: Expired SSO Token in Botocore"}
    C -->|Fix: Inject mock env & disable telemetry| D{"Issue 3: Pip / manylinux glibc mismatch"}
    D -->|Fix: Python 3.12 + sam build --use-container| E{"Issue 4: Empty DATABASE_URL in Lambda"}
    E -->|Fix: app/database.py fallback to /tmp/mhd_tracker.db| F["✅ Successful Local Container Execution"]
```

### Issue 1: No Container Runtime Running
* **Symptom:** `Error: Running AWS SAM projects locally requires a container runtime. Do you have Docker or Finch installed and running?`
* **Root Cause:** The host uses **OrbStack** as its Docker engine, but the application was stopped (`connect: no such file or directory: /Users/volki/.orbstack/run/docker.sock`).
* **Resolution:** Started OrbStack (`open -a OrbStack`).

---

### Issue 2: Expired AWS SSO Refresh Token (`botocore` Crash)
* **Symptom:**
  ```text
  botocore.errorfactory.AccessDeniedException: An error occurred (AccessDeniedException)
  when calling the CreateOAuth2Token operation: The refresh token has expired.
  ```
* **Root Cause:** `samcli` runs on host Python and uses `botocore` for account resolution and telemetry. It found an expired AWS SSO session in `~/.aws/` and failed during request dispatching.
* **Resolution:**
  1. Updated `Makefile` to pass `AWS_ACCESS_KEY_ID=mock AWS_SECRET_ACCESS_KEY=mock AWS_DEFAULT_REGION=us-east-1` when running `sam local`.
  2. Set `SAM_CLI_TELEMETRY=0` to disable background telemetry and eliminate the Python 3.14 `metadata.json` write error.

---

### Issue 3: Wheel Compilation & glibc Mismatch (`psycopg-binary 3.3.9`)
* **Symptom:** `Error: PythonPipBuilder:ResolveDependencies - {psycopg-binary==3.3.9(wheel)}`
* **Root Cause:**
  1. Native macOS builds produced macOS arm64 wheels which are rejected by SAM for Linux Lambda targets.
  2. `psycopg-binary 3.3.9` requires `manylinux_2_28` (glibc 2.28+). Python 3.11 Lambda images use Amazon Linux 2 (glibc 2.26) which cannot load this wheel.
* **Resolution:**
  1. Updated `template.yaml` to `Runtime: python3.12` (Amazon Linux 2023 with glibc 2.34) and `Architectures: [arm64]`.
  2. Updated `sam-build` in `Makefile` to use `sam build --use-container`.
  3. Generated `requirements.txt` using `uv export --format requirements-txt --no-dev --no-hashes -o requirements.txt` to avoid hash conflicts across host and container architectures.

---

### Issue 4: Empty `DATABASE_URL` and Read-Only Filesystem in Lambda
* **Symptom:**
  ```text
  ArgumentError: Could not parse SQLAlchemy URL from given URL string
  ```
* **Root Cause:**
  1. `template.yaml` passed `DATABASE_URL: !Ref DatabaseUrl`, which defaulted to an empty string `""`.
  2. In `app/database.py`, `os.getenv("DATABASE_URL", "sqlite:///./mhd_tracker.db")` evaluates to `""` when the variable is set to an empty string.
  3. In AWS Lambda, the root filesystem (`/var/task`) is strictly **read-only**; only `/tmp` is writable.
* **Resolution:**
  Updated `get_database_url()` in `app/database.py`:
  ```python
  def get_database_url() -> str:
      url = os.getenv("DATABASE_URL")
      if not url:
          if os.getenv("AWS_LAMBDA_FUNCTION_NAME"):
              url = "sqlite:////tmp/mhd_tracker.db"
          else:
              url = "sqlite:///./mhd_tracker.db"
      if url.startswith("postgres://"):
          url = url.replace("postgres://", "postgresql://", 1)
      return url
  ```

---

### Issue 5: Broken Targets in `Makefile` and Linter Noise
* **Symptom:** Duplicate `sam-deploy` blocks, broken `.PHONY` comments, and Black checking inside `.aws-sam/build`.
* **Root Cause:** Partial string edits from previous commands.
* **Resolution:**
  1. Fixed `.PHONY` and cleaned all SAM targets in `Makefile`.
  2. Added `.aws-sam/` to `.gitignore` and to `[tool.black]` and `[tool.ruff]` exclude lists in `pyproject.toml`.

---

## 3. Verification & Test Results

### A. Local Container Invocation via SAM
A synthesized API Gateway proxy event was passed to `sam local invoke MhdTrackerApi`:

```bash
# Test 1: Swagger UI Documentation Endpoint (/docs)
Status: 200 OK
Body: Full Swagger UI HTML
Duration: 1.74s (cold start inside container)

# Test 2: Items API Endpoint (/api/items)
Status: 200 OK
Body: [] (Empty inventory initialized in /tmp/mhd_tracker.db)
Duration: 1.51s
```

### B. Automated Test Suite & Linters
* **`uv run pytest`**: 15 / 15 tests passed (100%).
* **`uv run ruff check .`**: All checks passed.
* **`uv run black --check .`**: 19 files checked, 0 reformats needed.

---

## 4. Usage Guide for Local SAM Testing & Deployment

### Step 1: Ensure OrbStack / Docker is Running
```bash
open -a OrbStack
docker ps   # verify daemon is active
```

### Step 2: Build the Container Image & Package Artifacts
```bash
make sam-build
```
* Compiles Vue frontend via Vite (`frontend/dist/`).
* Generates clean `requirements.txt` from `uv.lock`.
* Mounts into the official `public.ecr.aws/sam/build-python3.12:latest-arm64` container to compile native Linux dependencies.

### Step 3: Run the Local API Server
```bash
make sam-local
```
* Starts local API Gateway at `http://127.0.0.1:3000`.
* Test in browser or via curl:
  * Documentation: `curl -i http://127.0.0.1:3000/docs`
  * API Items: `curl -i http://127.0.0.1:3000/api/items`
  * Frontend SPA: `http://127.0.0.1:3000/`

### Step 4: Deploy to AWS Lambda
```bash
# With Neon PostgreSQL URL injected:
DATABASE_URL="postgresql://user:pass@ep-xyz.neon.tech/mhd_tracker?sslmode=require" make sam-deploy
```
