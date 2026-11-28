import os
import sys

from dotenv import load_dotenv
from sqlalchemy import create_engine, text
from sqlalchemy.orm import sessionmaker

# Ensure project root is in sys.path
sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from app.database import Base
from app.models import Category, Item, Location, ProductCache


def get_default_dest_url() -> str:
    load_dotenv(".env.local")
    load_dotenv(".env")
    dest_url = os.getenv("DATABASE_URL_UNPOOLED") or os.getenv("DATABASE_URL")
    if not dest_url:
        raise ValueError(
            "DATABASE_URL or DATABASE_URL_UNPOOLED not set in environment or .env.local"
        )
    if dest_url.startswith("postgres://"):
        dest_url = dest_url.replace("postgres://", "postgresql://", 1)
    return dest_url


def run_migration(
    source_url: str = "sqlite:///./mhd_tracker.db", dest_url: str | None = None
) -> dict[str, int]:
    if dest_url is None:
        dest_url = get_default_dest_url()

    print(f"Connecting to source SQLite DB: {source_url}")
    print(f"Connecting to destination DB: {dest_url[:35]}...")

    source_engine_kwargs = {}
    if source_url.startswith("sqlite"):
        source_engine_kwargs["connect_args"] = {"check_same_thread": False}
    source_engine = create_engine(source_url, **source_engine_kwargs)

    dest_engine_kwargs = {}
    if dest_url.startswith("sqlite"):
        dest_engine_kwargs["connect_args"] = {"check_same_thread": False}
    dest_engine = create_engine(dest_url, **dest_engine_kwargs)

    # 1. Create tables in destination database if they don't exist
    Base.metadata.create_all(bind=dest_engine)

    SourceSession = sessionmaker(bind=source_engine)
    DestSession = sessionmaker(bind=dest_engine)

    stats = {
        "locations": 0,
        "categories": 0,
        "product_cache": 0,
        "items": 0,
    }

    with SourceSession() as s_db, DestSession() as d_db:
        # Migrate Locations
        locations = s_db.query(Location).all()
        for loc in locations:
            existing = d_db.query(Location).filter_by(id=loc.id).first()
            if not existing:
                d_db.add(
                    Location(
                        id=loc.id,
                        name=loc.name,
                        created_at=loc.created_at,
                    )
                )
                stats["locations"] += 1

        # Migrate Categories
        categories = s_db.query(Category).all()
        for cat in categories:
            existing = d_db.query(Category).filter_by(id=cat.id).first()
            if not existing:
                d_db.add(
                    Category(
                        id=cat.id,
                        name=cat.name,
                        icon=cat.icon,
                        created_at=cat.created_at,
                    )
                )
                stats["categories"] += 1

        # Migrate ProductCache
        caches = s_db.query(ProductCache).all()
        for c in caches:
            existing = d_db.query(ProductCache).filter_by(ean=c.ean).first()
            if not existing:
                d_db.add(
                    ProductCache(
                        ean=c.ean,
                        name=c.name,
                        brand=c.brand,
                        category=c.category,
                        image_url=c.image_url,
                        fetched_at=c.fetched_at,
                    )
                )
                stats["product_cache"] += 1

        # Migrate Items
        items = s_db.query(Item).all()
        for item in items:
            existing = d_db.query(Item).filter_by(id=item.id).first()
            if not existing:
                d_db.add(
                    Item(
                        id=item.id,
                        ean=item.ean,
                        name=item.name,
                        brand=item.brand,
                        expiration_date=item.expiration_date,
                        quantity=item.quantity,
                        category=item.category,
                        location=item.location,
                        notes=item.notes,
                        image_url=item.image_url,
                        status=item.status,
                        created_at=item.created_at,
                        updated_at=item.updated_at,
                    )
                )
                stats["items"] += 1

        d_db.commit()

        # 2. Reset primary key sequences for PostgreSQL
        if "postgresql" in dest_url or "postgres" in dest_url:
            for table_name in ["locations", "categories", "items"]:
                try:
                    d_db.execute(
                        text(
                            f"SELECT setval(pg_get_serial_sequence('{table_name}', 'id'), "
                            f"COALESCE((SELECT MAX(id) FROM {table_name}), 1), "
                            f"(SELECT MAX(id) IS NOT NULL FROM {table_name}));"
                        )
                    )
                    d_db.commit()
                except Exception as e:
                    print(f"Warning: Could not reset sequence for {table_name}: {e}")

    print("Migration Summary:")
    for k, v in stats.items():
        print(f"  - {k}: {v} rows inserted")

    return stats


if __name__ == "__main__":
    try:
        run_migration()
    except Exception as err:
        print(f"Error during migration: {err}", file=sys.stderr)
        sys.exit(1)
