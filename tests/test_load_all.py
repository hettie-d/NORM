"""Running sql/_load_all.sql again on a database that already has NORM."""

from conftest import norm_sources
from helpers import SHOP_JSON, column, compile_schema, generate_all


def test_load_all_can_be_run_again(db):
    # A database loaded by an earlier version also has a one-argument generate_from_db.
    db.execute(
        """create function norm_gen.generate_from_db(p_schema_name text) returns text
           language sql as $$ select 'old version' $$"""
    )
    for _ in range(2):
        for _, sql in norm_sources():
            db.execute(sql)
    db.execute("reset search_path")

    # No function is left with an extra, outdated signature.
    overloaded = column(
        db,
        """select proname from pg_proc where pronamespace = 'norm_gen'::regnamespace
           group by proname having count(*) > 1""",
    )
    assert overloaded == []
    compile_schema(db, SHOP_JSON)
    generate_all(db, "shop")
