"""The p_norm_schema_name parameter: NORM's internal tables in a schema other than norm_gen."""

import re

import psycopg
import pytest
from psycopg.types.json import Json

from helpers import ROOT, SHOP_JSON, column, compile_schema, generate_all, load_schema, scalar
from test_helpers import columns, one_table_schema

OTHER = "Norm two"  # has to be quoted in SQL
TABLES = ["transfer_schema", "transfer_schema_object", "transfer_schema_key", "transfer_schema_order_by"]


def row_counts(db, schema):
    return [scalar(db, f'select count(*) from "{schema}".{table}') for table in TABLES]


@pytest.fixture
def other(db):
    """The four tables in the schema OTHER. NORM uses the types and functions in norm_gen."""
    db.execute(f'create schema "{OTHER}"')
    db.execute("call norm_gen.create_norm_gen_tables(%s)", (OTHER,))
    return OTHER


def test_procedure_creates_everything_in_the_given_schema(db):
    """The procedure names the schema in its SQL: search_path is neither used nor changed."""
    db.execute(f'create schema "{OTHER}"')
    db.execute("create schema elsewhere")
    db.execute("set search_path to elsewhere")
    objects = "select relname, oid from pg_class where relnamespace = 'norm_gen'::regnamespace order by 1"
    before = db.execute(objects).fetchall()
    db.execute("call norm_gen.create_norm_gen_tables(%s)", (OTHER,))
    assert scalar(db, "show search_path") == "elsewhere"
    assert db.execute(objects).fetchall() == before
    created = "select relname from pg_class where relnamespace = %s::regnamespace and relkind = 'r'"
    assert sorted(column(db, created, (f'"{OTHER}"',))) == sorted(TABLES)
    assert column(db, created, ("elsewhere",)) == []
    references = column(
        db,
        """select confrelid::regclass::text from pg_constraint
            where contype = 'f' and connamespace = %s::regnamespace order by 1""",
        (f'"{OTHER}"',),
    )
    assert references == [f'"{OTHER}".transfer_schema', f'"{OTHER}".transfer_schema_object']


def shop_schema():
    """The shop hierarchy, with its nested orders sorted by the mapping key order_by."""
    schema = load_schema(SHOP_JSON)
    orders = schema["definitions"]["customer"]["properties"]["orders"]
    orders.setdefault("db_mapping", {})["order_by"] = [{"order_id": "desc"}]
    return schema


def compile_in(db, schema, name):
    return scalar(db, "select norm_gen.ts_all(%s, %s)", (Json(schema), name))


def generate_in(db, title, name):
    for generator in [
        "create_generated_types",
        "generate_select_by_id",
        "generate_from_db",
        "generate_to_db_function",
    ]:
        result = scalar(db, f"select norm_gen.{generator}(%s, p_norm_schema_name => %s)", (title, name))
        assert result and not result.startswith("ERROR"), f"{generator}: {result}"


def test_every_function_using_the_tables_has_the_parameter(db):
    without = column(
        db,
        r"""select proname from pg_proc
            where pronamespace = 'norm_gen'::regnamespace
              and pg_get_functiondef(oid) ~ '(%%I|norm_gen)\.\s*transfer_schema'
              and not 'p_norm_schema_name' = any(coalesce(proargnames, '{}'))""",
        (),
    )
    assert without == []


def test_no_table_is_read_or_written_directly():
    """The schema name must not be fixed: only %I may qualify the tables."""
    for path in (ROOT / "sql").glob("*.sql"):
        if path.name == "create_norm_gen_tables.sql":
            continue
        code = re.sub(r"--[^\n]*|/\*.*?\*/", "", path.read_text(), flags=re.S)
        found = re.findall(r"(?<!setof )norm_gen\.\s*transfer_schema(?:_object|_key|_order_by)?(?![\w(])", code)
        assert found == [], path.name


def test_whole_cycle_in_another_schema(db, other):
    assert re.fullmatch(r"transfer_schema_id:\d+\s*", compile_in(db, shop_schema(), other))
    generate_in(db, "shop", other)
    assert row_counts(db, "norm_gen") == [0, 0, 0, 0]
    assert all(row_counts(db, other))

    found = scalar(
        db,
        "select to_json(norm_shop.shop_from_db(%s))",
        (Json({"shop": {"name": "Ann"}, "$OrderBy": ["name"], "$Limit": 1}),),
    )
    assert [c["name"] for c in found] == ["Ann"]
    order_ids = [o["order_id"] for o in found[0]["orders"]]
    assert len(order_ids) > 1 and order_ids == sorted(order_ids, reverse=True)
    customer = found[0]["customer_id"]
    by_id = "select to_json(norm_shop.shop_select_by_ids(array[%s]::int[]))"
    assert scalar(db, by_id, (customer,)) == found

    changed = [{"customer_id": customer, "name": "Anna"}]
    assert scalar(db, "select norm_shop.shop_to_db(%s)", (Json(changed),)) == [customer]
    assert scalar(db, by_id, (customer,))[0]["name"] == "Anna"


def test_prepare_transfer_schema_in_another_schema(db, other):
    call = "select norm_gen.prepare_transfer_schema(%s, %s)"
    result = scalar(db, call, (Json(shop_schema()), other))
    assert "norm_shop.shop_select_by_ids" in result and "ERROR" not in result
    assert row_counts(db, "norm_gen") == [0, 0, 0, 0]
    assert all(row_counts(db, other))
    found = scalar(db, "select to_json(norm_shop.shop_from_db(%s))", (Json({"shop": {"name": "Ann"}}),))
    assert [c["name"] for c in found] == ["Ann"]
    with pytest.raises(psycopg.errors.UndefinedTable, match="no_such.transfer_schema"):
        scalar(db, call, (Json(shop_schema()), "no_such"))


def test_output_is_the_same_in_both_schemas(db, other):
    schema = shop_schema()
    compile_schema(db, schema)
    compile_in(db, schema, other)
    condition = Json({"shop": {"name": "Ann", "orders": {"order_id": "1"}}, "$OrderBy": ["name"]})
    calls = [
        ("generate_types(%s", "shop"),
        ("nested_root(%s", "shop"),
        ("build_nested_select_clause(%s", "shop"),
        ("build_to_db(%s", "shop"),
        ("build_conditions(%s", condition),
        ("build_order_by(%s", condition),
        ("transfer_schema_alter_table(%s", "shop"),
        ("transfer_schema_drop_column(%s", "shop"),
    ]
    for call, argument in calls:
        default = scalar(db, f"select norm_gen.{call})", (argument,))
        named = scalar(db, f"select norm_gen.{call}, p_norm_schema_name => %s)", (argument, other))
        # The order of columns in the text can differ, except where NORM defines it.
        assert sorted(re.findall(r"\w+", named)) == sorted(re.findall(r"\w+", default)), call
    names = "select schema_title, transfer_object_name from norm_gen.transfer_schema_to_table({}) order by 1, 2"
    default = db.execute(names.format("")).fetchall()
    assert default
    assert db.execute(names.format("%s"), (other,)).fetchall() == default


def test_schemas_are_independent(db, other):
    """The same title can be compiled differently in two schemas."""
    compile_schema(db, SHOP_JSON)
    generate_all(db, "shop")
    broken = shop_schema()
    broken["definitions"]["customer"]["db_mapping"]["db_table"] = "nope"
    before = row_counts(db, "norm_gen")
    assert "Table in customer: norm_shop.nope does not exist" in compile_in(db, broken, other)
    assert "nope" in scalar(db, "select norm_gen.nested_root('shop', %s)", (other,))
    assert "nope" not in scalar(db, "select norm_gen.nested_root('shop')")
    assert row_counts(db, "norm_gen") == before
    assert column(db, "select error_msgs from norm_gen.transfer_schema_xref()") == []
    # Compiling again replaces the schema instead of adding another one.
    compile_in(db, shop_schema(), other)
    assert scalar(db, f'select count(*) from "{other}".transfer_schema') == 1


def test_helpers_change_tables_of_a_schema_compiled_elsewhere(db, other):
    properties = {
        "product_id": {"type": "number"},
        "product_name": {"type": "string"},
        "weight": {"type": "number"},
    }
    compile_in(db, one_table_schema("product_v2", "norm_shop", "product", properties), other)
    db.execute("select norm_gen.transfer_schema_alter_table_exec('product_v2', %s)", (other,))
    db.execute("select norm_gen.transfer_schema_drop_column_exec('product_v2', %s)", (other,))
    assert columns(db, "norm_shop", "product") == {
        "product_id": "integer",
        "product_name": "text",
        "weight": "numeric",
    }


def test_xref_checks_one_transfer_schema_or_all(db, other):
    ids = []
    for title in ("one", "two"):
        broken = shop_schema()
        broken["title"] = title
        broken["definitions"]["customer"]["db_mapping"]["db_table"] = "nope"
        ids.append(int(compile_in(db, broken, other).split()[0].split(":")[1]))
    xref = "select transfer_schema_id from norm_gen.transfer_schema_xref(%s, %s) order by 1"
    assert column(db, xref, (ids[0], other)) == ids[:1]
    assert column(db, xref, (None, other)) == ids


def test_missing_schema_fails_only_when_a_function_runs(db, other):
    """Generated functions do not depend on the schema either."""
    compile_in(db, shop_schema(), other)
    generate_in(db, "shop", other)
    db.execute(f'alter schema "{other}" rename to renamed')
    search = "select norm_shop.shop_from_db(%s)"
    condition = (Json({"shop": {"name": "Ann"}}),)
    with pytest.raises(psycopg.errors.UndefinedTable), db.transaction():
        db.execute(search, condition)
    db.execute(f'alter schema renamed rename to "{other}"')
    assert len(scalar(db, search, condition)) > 0


def test_save_functions_return_the_rows_they_saved(db, other):
    schema = Json(load_schema(SHOP_JSON))
    ts_id = scalar(db, "select norm_gen.save_transfer_schema(%s, true, %s)", (schema, other))
    for function, table in [
        ("save_schema_object", "transfer_schema_object"),
        ("save_schema_object_key", "transfer_schema_key"),
        ("update_db_type", "transfer_schema_key"),
    ]:
        saved = scalar(db, f"select count(*) from norm_gen.{function}(%s, %s)", (ts_id, other))
        assert saved == scalar(db, f'select count(*) from "{other}".{table}') > 0, function


@pytest.mark.parametrize("name", ["O'Neil", "100% %I %L %%", r"a\b\'c", "$1 $sql$ $$", 'say "hi"'])
def test_special_characters_in_a_search_value(db, shop, name):
    """Values become part of the dynamic SQL, so they have to be quoted correctly."""
    db.execute("update norm_shop.customer set name = %s where name = 'Ann'", (name,))
    found = scalar(db, "select to_json(norm_shop.shop_from_db(%s))", (Json({"shop": {"name": name}}),))
    assert [c["name"] for c in found] == [name]


def test_create_tables_in_another_schema_keeps_the_default_one(db, shop, other):
    before = row_counts(db, "norm_gen")
    assert all(before[:3])
    compile_in(db, shop_schema(), other)
    db.execute("call norm_gen.create_norm_gen_tables(%s)", (other,))  # starts over
    assert row_counts(db, other) == [0, 0, 0, 0]
    assert row_counts(db, "norm_gen") == before


def test_unknown_schema(db):
    with pytest.raises(psycopg.errors.UndefinedTable, match="no_such.transfer_schema"):
        compile_in(db, load_schema(SHOP_JSON), "no_such")
