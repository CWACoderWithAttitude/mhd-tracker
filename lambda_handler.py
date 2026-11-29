# lambda_handler.py
# Adapt FastAPI app for AWS Lambda using Mangum.

from mangum import Mangum

from app.main import app  # FastAPI instance defined in app/main.py

# The handler that AWS Lambda will invoke.
handler = Mangum(app)
