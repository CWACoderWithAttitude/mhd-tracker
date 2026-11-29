import os

from dotenv import load_dotenv
from sqlalchemy import create_engine
from sqlalchemy.orm import declarative_base, sessionmaker

load_dotenv(".env.local")
load_dotenv(".env")


def get_database_url() -> str:
    url = os.getenv("DATABASE_URL")
    if not url:
        if os.getenv("AWS_LAMBDA_FUNCTION_NAME"):
            url = "sqlite:////tmp/mhd_tracker.db"
        else:
            url = "sqlite:///./mhd_tracker.db"
    if url.startswith("postgres://"):
        url = url.replace("postgres://", "postgresql://", 1)
    print(f"DATABASE_URL: {url}")
    return url


DATABASE_URL = get_database_url()

engine_kwargs = {}
if DATABASE_URL.startswith("sqlite"):
    engine_kwargs["connect_args"] = {"check_same_thread": False}

engine = create_engine(DATABASE_URL, **engine_kwargs)

SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

Base = declarative_base()


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
