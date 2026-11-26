import pytest
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

from app.database import Base
from app.models import Category, Item, Location, ProductCache


def test_migration_script(tmp_path):
    # 1. Create a temporary SQLite database with test data
    sqlite_db_file = tmp_path / "test_source.db"
    source_url = f"sqlite:///{sqlite_db_file}"
    source_engine = create_engine(source_url)
    Base.metadata.create_all(bind=source_engine)

    SourceSession = sessionmaker(bind=source_engine)
    with SourceSession() as db:
        db.add(Location(name="Test Fridge"))
        db.add(Category(name="Test Dairy", icon="🥛"))
        db.add(
            ProductCache(
                ean="1234567890123", name="Test Butter", brand="Test Brand"
            )
        )
        db.commit()

    # 2. Destination in-memory database
    dest_url = f"sqlite:///{tmp_path / 'test_dest.db'}"

    # Import migration function (this should fail initially before implementation)
    from scripts.migrate_sqlite_to_pg import run_migration

    stats = run_migration(source_url=source_url, dest_url=dest_url)

    assert stats["locations"] == 1
    assert stats["categories"] == 1
    assert stats["product_cache"] == 1

    # Verify destination database contents
    dest_engine = create_engine(dest_url)
    DestSession = sessionmaker(bind=dest_engine)
    with DestSession() as db:
        assert db.query(Location).filter_by(name="Test Fridge").first() is not None
        assert db.query(Category).filter_by(name="Test Dairy").first() is not None
        assert (
            db.query(ProductCache).filter_by(ean="1234567890123").first() is not None
        )
