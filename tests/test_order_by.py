"""Sorting and paging options (build_order_clause.sql): select_options and build_order_by."""

import psycopg
import pytest
from psycopg.types.json import Json

from helpers import SHOP_JSON, column, compile_schema, generate_all, load_schema, scalar

# The shop root table and its embedded tier table, aliased the way build_order_by expects.
SHOP_FROM = "from norm_shop.customer top join norm_shop.tier t on t.tier_id = top.tier_id"


def order_by(db, options, *alias):
    """build_order_by's clause for `options`, with whitespace squashed and none before commas."""
    args = ", %s" * len(alias)
    sql = scalar(db, f"select norm_gen.build_order_by(%s{args})", (Json(options), *alias))
    return " ".join(sql.split()).replace(" ,", ",")


def customer_names(db, options):
    """Customer names, selected with the clause build_order_by builds for `options`."""
    clause = scalar(db, "select norm_gen.build_order_by(%s)", (Json(options),))
    return column(db, f"select top.name {SHOP_FROM} {clause}")


@pytest.mark.parametrize(
    "keyword, sql",
    [
        ("$Limit", "LIMIT "),
        ("$Offset", "OFFSET "),
        ("$limit", "UNKNOWN "),
        ("$OrderBy", "UNKNOWN "),
        (None, "UNKNOWN "),
    ],
)
def test_select_options(db, keyword, sql):
    assert scalar(db, "select norm_gen.select_options(%s)", (keyword,)) == sql


@pytest.mark.parametrize(
    "order, expected",
    [
        (["name"], "ORDER BY top.name"),
        (["name", "joined"], "ORDER BY top.name, top.joined"),
        ([{"name": "DESC"}], "ORDER BY top.name DESC"),
        ([{"name": "desc"}], "ORDER BY top.name DESC"),
        ([{"joined": "Desc nulls Last"}, "name"], "ORDER BY top.joined DESC NULLS LAST, top.name"),
        ([{"joined": "DESC NULLS LAST"}, "name"], "ORDER BY top.joined DESC NULLS LAST, top.name"),
        (["tier"], "ORDER BY t.tier_name"),
        (["nosuchkey"], "ORDER BY top.INVALID KEYnosuchkey"),
        ([], ""),
    ],
    ids=[
        "key",
        "keys-in-order",
        "direction",
        "direction-lowercase",
        "direction-and-nulls-mixed-case",
        "direction-and-nulls",
        "embedded-alias",
        "unknown-key",
        "empty",
    ],
)
def test_build_order_by(db, shop, order, expected):
    assert order_by(db, {"shop": {}, "$OrderBy": order}) == expected


def test_build_order_by_custom_alias(db, shop):
    options = {"shop": {}, "$OrderBy": ["name", "tier"]}
    assert order_by(db, options, "c") == "ORDER BY c.name, t.tier_name"


@pytest.mark.parametrize(
    "options, expected",
    [
        ({"shop": {}, "$Limit": 5}, "LIMIT 5"),
        ({"shop": {}, "$Offset": 10}, "OFFSET 10"),
        ({"shop": {}, "$Limit": 5, "$Offset": 10}, "LIMIT 5 OFFSET 10"),
        ({"shop": {}, "$Offset": 10, "$Limit": 5}, "OFFSET 10 LIMIT 5"),
        (
            {"shop": {"name": "Ann"}, "$OrderBy": [{"name": "DESC"}], "$Limit": 5, "$Offset": 10},
            "ORDER BY top.name DESC LIMIT 5 OFFSET 10",
        ),
        ({"shop": {"name": "Ann"}}, ""),
    ],
    ids=["limit", "offset", "limit-offset", "offset-limit", "everything", "nothing"],
)
def test_build_order_by_limit_offset(db, shop, options, expected):
    assert order_by(db, options) == expected


ACCOUNT_FILTER = {
    "username": "bobacct2",
    "last_name": "Smith",
    "email_address": "js@somewhere",
    "phone_type": "mobile",
}


@pytest.mark.parametrize(
    "options, expected",
    [
        (
            {
                "user_account": ACCOUNT_FILTER,
                "$OrderBy": [
                    "phone_type",
                    "first_name",
                    "last_name",
                    {"username": "desc"},
                ],
                "$Limit": "20",
                "$Offset": "100",
            },
            "ORDER BY top.INVALID KEYphone_type, top.first_name, top.last_name, top.username DESC"
            " LIMIT 20 OFFSET 100",
        ),
        ({"user_account": ACCOUNT_FILTER, "$Limit": "20", "$Offset": "100"}, "LIMIT 20 OFFSET 100"),
        ({"user_account": ACCOUNT_FILTER, "$Offset": "100"}, "OFFSET 100"),
        ({"user_account": ACCOUNT_FILTER}, ""),
    ],
    ids=["order-limit-offset", "limit-offset", "offset", "filter-only"],
)
def test_build_order_by_user_account(db, user_account, options, expected):
    # phone_type is a key of the nested phone object, so it is not a valid key for sorting accounts.
    assert order_by(db, options) == expected


def test_build_order_by_without_a_compiled_schema(db):
    """Keys are looked up in the compiled schema; without one, every key is unknown."""
    options = {"shop": {}, "$OrderBy": ["name"], "$Limit": 3}
    assert order_by(db, options) == "ORDER BY top.INVALID KEYname LIMIT 3"


@pytest.mark.parametrize(
    "options, expected",
    [
        ({"shop": {}, "$OrderBy": ["name"]}, ["Ann", "Bob"]),
        ({"shop": {}, "$OrderBy": [{"name": "DESC"}]}, ["Bob", "Ann"]),
        ({"shop": {}, "$OrderBy": [{"joined": "DESC"}]}, ["Bob", "Ann"]),
        ({"shop": {}, "$OrderBy": [{"tier": "DESC"}]}, ["Bob", "Ann"]),  # standard > gold
        ({"shop": {}, "$OrderBy": ["name"], "$Limit": 1}, ["Ann"]),
        ({"shop": {}, "$OrderBy": ["name"], "$Limit": 1, "$Offset": 1}, ["Bob"]),
        ({"shop": {}, "$OrderBy": ["name"], "$Offset": 2}, []),
    ],
    ids=["asc", "desc", "date", "embedded", "limit", "limit-offset", "past-the-end"],
)
def test_build_order_by_sorts_and_pages_rows(db, shop, options, expected):
    assert customer_names(db, options) == expected


@pytest.mark.parametrize("key", ["order_name", "product_id", "buyer"])
def test_order_by_a_nested_key_fails_in_the_query(db, key):
    """Only keys of the root object can be used, even if the root table has a column of that name."""
    schema = load_schema(SHOP_JSON)
    schema["definitions"]["order"]["properties"]["buyer"] = {
        "type": "number",
        "db_mapping": {"db_col": "customer_id"},  # also a column of the root table
    }
    compile_schema(db, schema)
    generate_all(db, "shop")
    options = {"shop": {}, "$OrderBy": [key]}
    assert order_by(db, options) == f"ORDER BY top.INVALID KEY{key}"
    with pytest.raises(psycopg.errors.SyntaxError):
        db.execute("select norm_shop.shop_from_db(%s)", (Json(options),))


def test_order_by_a_root_key_whose_name_a_nested_object_also_uses(db):
    schema = load_schema(SHOP_JSON)
    schema["definitions"]["line"]["properties"]["joined"] = {
        "type": "number",
        "db_mapping": {"db_col": "qty"},
    }
    compile_schema(db, schema)
    options = {"shop": {}, "$OrderBy": [{"joined": "desc"}]}
    assert order_by(db, options) == "ORDER BY top.joined DESC"
    assert customer_names(db, options) == ["Bob", "Ann"]


# Known bugs, kept as strict xfails so each one shows up as XPASS (and fails the run) once it is fixed.


@pytest.mark.xfail(
    strict=True,
    reason="a NULL alias makes coalesce(db_source_alias, p_top_alias) || '.' NULL, "
    "which drops every root-level key and with it the whole ORDER BY",
)
def test_build_order_by_null_alias(db, shop):
    assert order_by(db, {"shop": {}, "$OrderBy": ["name", "tier"]}, None) == "ORDER BY name, t.tier_name"


@pytest.mark.xfail(
    strict=True,
    reason="db_expression keys are prefixed like columns, giving top.upper(name)",
)
def test_build_order_by_expression_key(db, shop):
    assert order_by(db, {"shop": {}, "$OrderBy": ["name_upper"]}) == "ORDER BY upper(top.name)"
