# Deploy **MHD Tracker** to AWS Lambda with SAM

This guide walks you through deploying the FastAPI + Vue application to AWS Lambda using the AWS Serverless Application Model (SAM).

---

## 1. Add a Lambda‑compatible entry point

1. **Add the Mangum dependency** (adapter for FastAPI → Lambda):
   ```bash
   uv add mangum
   ```
2. **Create `lambda_handler.py`** at the repository root:
   ```python
   # lambda_handler.py
   from mangum import Mangum
   from app.main import app  # FastAPI instance

   # The SAM handler
   handler = Mangum(app)
   ```
   This file will be referenced as `lambda_handler.handler` in the SAM template.

---

## 2. Create a SAM template (`template.yaml`)
```yaml
AWSTemplateFormatVersion: '2010-09-09'
Transform: AWS::Serverless-2016-10-31
Description: >-
  MHD Tracker – FastAPI backend packaged as a Lambda function behind API Gateway.
  Front‑end assets are served from the same Lambda for simplicity.

Globals:
  Function:
    Timeout: 30
    Runtime: python3.12
    MemorySize: 256
    Environment:
      Variables:
        DATABASE_URL: !Ref DatabaseUrl

Parameters:
  DatabaseUrl:
    Type: String
    Description: PostgreSQL connection string (Neon, RDS, etc.).
    NoEcho: true

Resources:
  MhdTrackerApi:
    Type: AWS::Serverless::Function
    Properties:
      CodeUri: .
      Handler: lambda_handler.handler
      Runtime: python3.12
      Architectures:
        - x86_64
      Events:
        Api:
          Type: Api
          Properties:
            Path: /{proxy+}
            Method: ANY

Outputs:
  ApiUrl:
    Description: "Invoke URL for the API"
    Value: !Sub "https://${ServerlessRestApi}.execute-api.${AWS::Region}.amazonaws.com/Prod/"
  LambdaArn:
    Description: "ARN of the Lambda function"
    Value: !GetAtt MhdTrackerApi.Arn
```

**Why these pieces?**
- `Mangum` turns API‑Gateway events into ASGI calls for FastAPI.
- `DatabaseUrl` is a CloudFormation parameter marked `NoEcho` so the connection string never appears in logs.
- The `{proxy+}` route forwards *all* HTTP paths to FastAPI, replicating the behaviour of `uvicorn`.

---

## 3. Generate a `requirements.txt` for SAM
SAM expects a plain `requirements.txt`. Generate it from the UV lock file:
```bash
uv pip compile -r pyproject.toml -o requirements.txt
```
Commit the generated file (it contains only package names & versions, no secrets).

---

## 4. Build the Vue front‑end
The FastAPI app statically serves the compiled SPA. Build it **before** packaging:
```bash
make build            # or cd frontend && npm run build
```
After this `frontend/dist/` contains `index.html`, JS bundles, etc.

---

## 5. SAM build → package → deploy
### Prerequisites
* Install SAM CLI (`brew install aws-sam-cli`).
* Configure AWS credentials (`aws configure`).
* Ensure the PostgreSQL URL is reachable from the region you will deploy to.

### a) Build the SAM artefacts
```bash
sam build
```
### b) Package and upload to S3 (one‑time bucket creation)
```bash
aws s3api create-bucket --bucket mhd-tracker-sam-artifacts --region us-east-1   # if the bucket does not exist
sam package \
    --output-template-file packaged.yaml \
    --s3-bucket mhd-tracker-sam-artifacts
```
### c) Deploy the stack
```bash
sam deploy \
    --template-file packaged.yaml \
    --stack-name mhd-tracker-prod \
    --capabilities CAPABILITY_IAM \
    --parameter-overrides DatabaseUrl="${DATABASE_URL}" \
    --region us-east-1 \
    --no-fail-on-empty-changeset
```
Replace `${DATABASE_URL}` with your Neon/Postgres connection string (or any PostgreSQL endpoint).

After a successful deploy you’ll see an output like:
```
Outputs
Key                 MhdTrackerApi.ApiUrl
Description         Invoke URL for the API
Value               https://xxxxx.execute-api.us-east-1.amazonaws.com/Prod/
```
Visit that URL – it serves the Vue SPA and forwards API calls to the same Lambda.

---

## 6. (Optional) Host the SPA separately on S3 + CloudFront
If you prefer a smaller Lambda bundle:
1. Build the frontend (`make build`).
2. Sync the static assets to an S3 bucket:
   ```bash
   aws s3 sync frontend/dist/ s3://mhd-tracker-spa/ --delete
   ```
3. Enable static website hosting on the bucket and attach a CloudFront distribution for HTTPS.
4. Update the SPA to point to the API URL (environment variable at build time).
The SAM template remains unchanged – only the API function is deployed.

---

## 7. Local testing of the packaged Lambda
```bash
sam local start-api   # runs a local API‑Gateway proxy on http://127.0.0.1:3000
```
You can also invoke a single function with a saved event file:
```bash
sam local invoke MhdTrackerApi -e events/api-gateway-event.json
```

---

## 8. Clean‑up
```bash
sam delete --stack-name mhd-tracker-prod
aws s3 rm s3://mhd-tracker-sam-artifacts --recursive   # optional
```

---

## 9. (Optional) Makefile shortcuts
Add these targets to your existing `Makefile` for one‑command deployment:
```make
sam-build:
	make build
	sam build

sam-package:
	aws s3api create-bucket --bucket mhd-tracker-sam-artifacts --region us-east-1 || true
	sam package --output-template-file packaged.yaml --s3-bucket mhd-tracker-sam-artifacts

sam-deploy:
	sam deploy \
		--template-file packaged.yaml \
		--stack-name mhd-tracker-prod \
		--capabilities CAPABILITY_IAM \
		--parameter-overrides DatabaseUrl="${DATABASE_URL}" \
		--region us-east-1

sam-clean:
	sam delete --stack-name mhd-tracker-prod
```
Now you can run:
```bash
make sam-build && make sam-package && make sam-deploy
```

---

**You now have a fully documented, reproducible workflow to push MHD Tracker to AWS Lambda using SAM.**
