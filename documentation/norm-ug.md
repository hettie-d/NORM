# NORM User Guide

This guide describes how to define NORM hierarchies, map them to a PostgreSQL database, and generate the functions an application calls to read and modify them. It replaces the 2023 guide in [norm-ug.pdf](norm-ug.pdf), which is kept for reference.

**New since the 2023 guide**

- [Sorting and paging](#73-sorting-and-paging): search specifications accept `$OrderBy`, `$Limit` and `$Offset`, and the generated `*_from_db` functions apply them. The new function `norm_gen.build_order_by` builds the clauses.
- [Sorting nested arrays](#45-sorting-nested-arrays): the new mapping key `order_by` defines the order of the elements of a nested array.
- [Alias of the root table](#74-the-alias-of-the-root-table): conditions on the root object are qualified with the root table's alias (`top` by default), so they are no longer ambiguous when an embedded table has a column with the same name.
- [Generating the functions](#8-generating-the-functions): the generators are now `generate_select_by_id` and `generate_from_db` (the guide used to name `generate_select_by_id_function` and `generate_search_generic_function`), and `create_generated_types` creates the output types in one call.
- `ts_all` now returns the schema id together with any errors found when checking the mapping against the database.
- [Helper functions](#10-helper-functions) that create a single-table hierarchy from a table, or table definitions from a hierarchy.

## Contents

1. [Introduction](#1-introduction)
2. [Defining Hierarchies with JSON Schemas](#2-defining-hierarchies-with-json-schemas)
3. [Designing Hierarchies](#3-designing-hierarchies)
4. [Mapping Hierarchies to the Database](#4-mapping-hierarchies-to-the-database)
5. [Installing NORM](#5-installing-norm)
6. [Compiling a Schema](#6-compiling-a-schema)
7. [Queries](#7-queries)
8. [Generating the Functions](#8-generating-the-functions)
9. [Modifications](#9-modifications)
10. [Helper Functions](#10-helper-functions)
11. [Known Issues](#11-known-issues)
12. [Conclusions](#12-conclusions)
13. [References](#references)

## 1 Introduction

This section briefly outlines the NORM approach and the problems that it addresses. More detailed descriptions can be found in numerous conference talks, blogs, posts, and a book on PostgreSQL query optimization.

The origin of NORM is not clear, as it goes back to the dark ages. Some sources insist it stands for "No ORM," where ORM is "an object-relational mapper," but this looks doubtful even though the authors insist.

It is more likely that NORM addresses the impedance mismatch, first identified in the dark ages (before the Internet) when powerful database query languages started becoming practical.

The models and languages widely used in the database world differ significantly from the application models and languages. Consequently, the interactions between an information system's database and application parts result in severe problems affecting development, maintenance, and performance. Several attempts were made to resolve this, but they have failed. Any attempt to adjust one of the models to the needs of the other results in poor design on the adjusted side. For example, ORMs attempt to enforce application models on the database side, effectively turning off the powerful capabilities of database management systems.

Thus, any serious attempt to resolve the impedance mismatch must accept that models differ. The approach of NORM is to leave both interacting sides with their favorite models and define yet another model for their interaction. Thus, NORM requires two mappings instead of one: the intermediate transfer model must be mapped to both the application and the database.

The advantages are not so obvious. Neither of the mappings must be complete in any sense. The model and language used for the interaction can be tailored to data transfer. Both mappings may preserve (map) complex data structures on both sides.

NORM improves application performance by transferring as much data as possible in any interaction, and thus reducing the number of network round trips.

The data transfer unit in NORM is a hierarchical document, called a *hierarchy* for brevity. An example of a hierarchy is an airfare booking that includes some header information, a list of passengers, and a list of booking legs linking the booking to scheduled flights. Another example is a manifest, which contains information on a flight and everything loaded onto the aircraft (passengers and/or cargo).

A hierarchy is the most straightforward data structure that is more complex than flat files (like CSV or plain SQL output). At the same time, it is the most complex structure that can be easily represented sequentially. That is why it is widely accepted for formats used to transfer data over the network (SGML, XML, JSON).

## 2 Defining Hierarchies with JSON Schemas

NORM hierarchies are built from typed objects. Any object in the hierarchy may have child objects of other types. Any single instance of the parent object may have exactly one child object, or an array of child objects of the same type, as an attribute, and may have multiple types of child objects as its attributes.

For example, the `booking` object has an array of `booking_leg` objects and an array of `passenger` objects as its child objects. The `booking_leg` object has a single `flight` object as its attribute.

NORM hierarchies are formally specified with JSON schemas. Many features of the JSON schema language are not used in NORM. A hierarchy is defined as an array. Table 1 describes the keys that NORM interprets.

**Table 1: JSON schema keys for NORM hierarchies**

| key | description |
|---|---|
| `title` | Name identifying the hierarchy. |
| `description` | Informal description of the hierarchy. |
| `items` | Contains the reference to the root object type. |
| `definitions` | Contains definitions of all objects in the hierarchy (including the root object). |

An example of a hierarchy definition header:

```json
{"type": "array",
 "title": "booking_hierarchy",
 "description": "all booking details",
 "items": {"$ref": "#/definitions/booking"},
 "definitions": { . . . } }
```

All objects in the `definitions` key are defined at the same level. The hierarchical structure is specified with references to other objects, using the `$ref` key and relative addressing within the JSON schema.

The `definitions` key of the JSON schema contains a list of objects, where the object type name is represented as a key. The value of this key is a complex JSON object. Table 2 describes the keys used in object definitions.

**Table 2: JSON schema keys for NORM objects**

| key | description |
|---|---|
| `type` | The value for a defined object is usually `object`. |
| `properties` | A list of object attributes. The JSON key specifies the name of an attribute. |

The attribute specification can contain the key `type`. The type of an attribute can be scalar (`string` or `number`), `object`, or `array`. For attributes that are not scalar, a key `items` must reference another object's definition. The syntax of JSON schemas allows sub-objects to be specified in-line, but NORM currently does not accept this option. NORM uses `"format": "date"` and `"format": "date-time"` only when it adds columns to tables from a hierarchy (see [Helper Functions](#10-helper-functions)); it ignores other additional specifications.

The definition of the `booking` object is included below as an example.

```json
"booking": {
    "type": "object",
    "properties": {
        "booking_id": {
            "type": "number"
        },
        "passengers": {
            "type": "array",
            "items": {
                "$ref": "#/definitions/passenger"
            }
        },
        "booking_legs": {
            "type": "array",
            "items": {
                "$ref": "#/definitions/booking_leg"
            }
        },
        "booking_reference": {
            "type": "string"
        }
    }
},
```

The above definition specifies that the `booking` object has `booking_id`, `passengers`, `booking_legs`, and `booking_reference` as its attributes. The attributes `passengers` and `booking_legs` are arrays of objects of types `passenger` and `booking_leg`, respectively. These objects are defined as separate keys under the `definitions` key.

The definition of `booking_leg` includes the attribute `flight` of type `object` that refers to the `flight` object definition:

```json
"booking_leg": {
    "type": "object",
    "properties": {
        "flight_id": {
            "type": "number"
        },
        "flight": {
            "type": "object",
            "items": {
                "$ref": "#/definitions/flight"
            }
        },
        "leg_num": {
            "type": "number"
        },
        "booking_leg_id": {
            "type": "number"
        }
    }
}
```

The complete booking hierarchy schemas and more examples can be found in the [examples](../examples) directory of the NORM repository. The [small example](../small_example) contains a short hierarchy, `user_account`, used for the examples in sections 7 to 9 of this guide.

## 3 Designing Hierarchies

All data transfers between an application and a database operate on sets of hierarchically structured objects. In terms of old classical database textbooks (does anyone read them?), NORM provides a hierarchical data model, although the data structures in the database itself can be more complex.

Typically, an application needs multiple hierarchies supporting different business functions, which might be implemented as different microservices and still share some parts of the stored data.

In order to enable NORM performance benefits, each hierarchy should include all data needed for a specific business function. For example, the booking service includes complete flight information. The same flight information is also included in the timetable service.

The designer should remember that hierarchies are assembled when requested rather than stored anywhere in the database. Consequently, there is no need to avoid redundancy in the definitions of hierarchies. Using hierarchies that only partially meet application needs, and combining data from different hierarchies on the application side, is a bad idea. A new hierarchy that perfectly meets application requirements should be defined instead. Of course, an application function may require data from different hierarchies. For example, to re-book a passenger to another flight, access to the timetable is needed to find a new flight, as the booking hierarchy includes the flights of the booking rather than a complete timetable.

However, the number of hierarchies and data transfers must be kept reasonably small. A proven method to get extremely poor performance with NORM is to define a hierarchy for each database table and transfer only one row in each request.

## 4 Mapping Hierarchies to the Database

The mapping of the JSON schema (contract) to the database is specified with an additional JSON key, `db_mapping`.

The JSON schema language does not specify this key, so, hopefully, third-party validators of JSON schemas will ignore it. Mapping is defined at different levels: the hierarchy, objects, and components. The mapping definition can use several keys under the `db_mapping` key.

### 4.1 Mapping the Hierarchy

The following keys can be used at the hierarchy level:

- **`db_schema`** specifies the PostgreSQL schema where the tables containing data for the hierarchy are stored. This value is a default and can be overridden for any object.
- **`db_prefix`** specifies the character string that is concatenated with the names of generated database objects (type definitions and functions). This key is optional; the default value is the hierarchy title. The prefix is needed to ensure that objects generated for different hierarchies have different names.
- **`norm_schema`** is the PostgreSQL schema where the generated objects will be stored. The default is the same schema as for the tables.

### 4.2 Mapping Objects

The following keys can be specified at the object level:

- **`db_schema`** specifies the PostgreSQL schema where the table is located. Needed only if it differs from the schema specified for the hierarchy.
- **`db_table`** is this object's base table name.
- **`pk_col`** is the column that child objects use to reference this object. Typically, it is the primary key of the base table.
- **`parent_fk_col`** is the column referencing the parent object. Usually, it is a foreign key, but NORM does not check that.
- **`db_expression`** specifies that the value of `db_table` is a table expression. The correct values of this key are `"Y"` and `"N"` only; the default is `"N"`.
- **`record_type`** is the name of the generated type definition. It is used for outgoing types only and is needed for historical reasons.
- **`embedded`** contains a JSON array of specifications of additional tables used as data sources for this object. The format of these specifications is described below.

An object may include fields extracted from tables other than the base table. The mapping relies on aliases to identify these additional tables. Each table is defined as a separate JSON object in the `embedded` key and includes the following keys:

- **`alias`** identifies the additional data source.
- **`db_schema`** is the schema name, needed if it differs from the schema of the base table for this object.
- **`db_table`** is the name of the table or table expression.
- **`pk_col`** is the column identifying the row, typically the primary key.
- **`fk_col`** is the column in the base table referencing the row of the additional table.
- **`db_expression`** should be `"Y"` if `db_table` is a table expression. The default is `"N"`.

The design of the `embedded` key may look overcomplicated. However, the same additional table may be needed multiple times. For example, the `flight` object contains `departure_city` and `arrival_city`. Both reside in the `airport` table, but in different rows. For this reason, the mapping for `flight` contains the aliases `departure` and `arrival`, which provide links to the `airport` table with different `fk_col` columns.

### 4.3 Mapping Object Attributes

The mapping at the property (field) level may include the following keys:

- **`db_col`** is the column name of the base table, or a scalar expression. This key is optional. It is unnecessary if the JSON property's name coincides with the table column's name.
- **`db_type`** is the PostgreSQL type of the value of `db_col`. NORM uses this value only if it cannot find the type automatically (from the PostgreSQL catalog).
- **`db_expression`** should be `"Y"` if the value of `db_col` is an expression. The default is `"N"`.
- **`db_source_alias`** is the alias of an additional table from the object's `embedded` list.
- **`order_by`** defines the order of the elements of a nested array. It is used only for fields of JSON type `array` (see [section 4.5](#45-sorting-nested-arrays)).

Mapping of composite JSON fields (that is, objects and arrays) requires additional clarification. If a JSON field is an array, it refers to another object and its mapping. In contrast, for fields of JSON type `object`, the key `db_col` specifies the column that refers to a single object instance (that is, to a row in the base table of the object), and `fk_col` specifies the matching column of that table.

The inclusion of objects is similar to the inclusion of columns from additional tables. The differences are:

- The data of the composite object is surrounded with braces (so that it is a JSON object), while the data from additional tables resides on the same level as other scalar fields.
- The nested object may have a complex structure, e.g., containing arrays and objects.

Several examples of mappings can be found in the [examples](../examples) and [small_example](../small_example) directories of the NORM repository.

### 4.4 Expressions

An application may require data that are not stored in the database but can be calculated from the stored data. For example, a booking includes a departure date and time in the local time zone of the departure airport. However, the `flight` table contains only the departure timestamp in UTC. The calculation of the departure date also requires a time zone from the `airport` table. The following mapping specifies the calculation on the database side:

```json
"departure_date": {
    "type": "text",
    "db_mapping": {
        "db_type": "text",
        "db_expression": "Y",
        "db_col": "to_char(
           scheduled_departure
               at time zone departure.airport_tz,
           'YYYY-MM-DD')"
     }
 },
```

Note that `scheduled_departure` and `airport_tz` are extracted from different tables: the timestamp `scheduled_departure` is a column of the `flight` table (the base table of the object), while `airport_tz` comes from the `airport` table specified with the alias `departure`.

The mappings for departure time, arrival date, and arrival time are similar.

Table expressions can be specified instead of table names as values of `db_table`, either at the object level or in the list of embedded tables. For example, if the `flight` object includes the following object definition, an application can receive summary values for a flight.

```json
"summary": {
       "type": "object",
       "db_mapping": {
           "db_table": "(
               select flight_id, count(*) as passenger_cnt
               from boarding_pass
               group by flight_id)",
           "db_expression": "Y",
           "pk_col": "flight_id",
           "parent_fk_col": "flight_id",
           "record_type": "pass_summary"
       }, ...}
```

However, such inclusion of table expressions may cause poor performance of generated queries. The problem is that generated filtering criteria are applied to the table expression. Pushing the filtering conditions inside the table expression can resolve this issue, but the generator cannot do it. In some cases, this issue can be resolved by using database views instead of table expressions in the mapping.

### 4.5 Sorting Nested Arrays

*New in this version of the guide.*

By default, the elements of a nested array are returned in no particular order. To define their order, add the key `order_by` to the `db_mapping` of the array field. The following field of the `account` object returns the emails of each account sorted by priority, and then by `email_id`:

```json
"emails": {
    "type": "array",
    "db_mapping": {
        "order_by": ["email_priority", {"email_id": "asc"}]
    },
    "items": {
        "$ref": "#/definitions/email"
    }
}
```

The value is an array of sort items in the same two forms as in `$OrderBy` ([section 7.3](#73-sorting-and-paging)): `"<attribute>"` or `{"<attribute>": "<direction>"}`, with the same directions. The attributes are JSON keys of the array's object (here, `email`), including those taken from its embedded tables; here, `email_priority` comes from the embedded table with the alias `ep`. NORM adds the order to the aggregate that builds the array:

```sql
array_agg( ... ::norm_small.acctem_email_record order by ep.email_priority ,emails.email_id ASC )
```

An attribute that does not exist in the array's object produces `INVALID_KEY_<name>` in the SQL. NORM does not check the attributes itself: neither `ts_all` nor the generators report the problem, and the error comes from PostgreSQL when the query is executed.

The order is a part of the mapping. It applies to every query generated for the hierarchy, both `*_select_by_ids` and `*_from_db`, and cannot be changed in a search specification. After changing `order_by`, compile the schema again and re-run the generators ([section 8](#8-generating-the-functions)). `order_by` sorts the elements inside each hierarchy; to sort the hierarchies themselves, use `$OrderBy`.

The complete example is in [user_account_em.json](../small_example/user_account_em.json).

## 5 Installing NORM

All needed components (type definitions, tables, and functions) are placed in the `norm_gen` database schema. Currently, this schema name is hard-coded. The repository contains a `psql` script, [sql/_load_all.sql](../sql/_load_all.sql), that creates the schema and all required database objects:

```sh
cd sql
psql -d <your database> -f _load_all.sql
```

The script drops and recreates NORM's internal tables. Running it again on an existing installation (for example, to upgrade NORM) deletes all compiled schemas, so compile them again afterwards (section 6). The functions generated for your hierarchies are not affected.

## 6 Compiling a Schema

Any JSON schema defining a NORM hierarchy must be compiled into NORM's internal tables using the `norm_gen.ts_all` function:

```sql
norm_gen.ts_all(p_schema json) returns text
```

The following `psql` script compiles the JSON schema stored in the file `user_account.json`:

```sql
\set p_schema `cat user_account.json`
select norm_gen.ts_all(:'p_schema'::json);
```

The function returns the surrogate key assigned to the compiled schema, in the form `transfer_schema_id:<id>`, followed by any errors found when cross-checking the mapping against the database: database schemas, tables, and columns named in the mapping that do not exist. When there are no errors, the second part is empty.

Note that the value of the surrogate key changes after re-compilation and, therefore, can hardly be used for identification. It is safe to use the schema title instead. Compiling a schema with a title that already exists replaces the earlier version. The internal NORM tables can store multiple hierarchies with different titles simultaneously.

## 7 Queries

All NORM queries follow the same pattern. Any query returns a single value: an array of complete hierarchies satisfying the contract. Filtering conditions can be specified for attributes of nested objects at any level of the hierarchy. If at least one instance of a nested object satisfies the condition, then the whole hierarchy is included in the output.

For example, suppose the conditions specify a passenger's last name, departure date, and departure airport. In that case, the query will return all bookings that contain such a passenger and a flight on that date from the specified airport, including all passengers and all flights of these bookings.

NORM queries should not use explicit joins, because all object relationships should be represented in the hierarchical structure.

The query output is produced as a PostgreSQL array of composite values that can contain other composite values and arrays as attributes. The structure of these values is defined with PostgreSQL types generated from the JSON schema. The purpose of these types is twofold:

- to enforce the correct structure of the output;
- to provide proper JSON key names.

The examples in this section use the `user_account` hierarchy from the [small example](../small_example): an `account` with arrays of `emails` and `phones`. Its `db_prefix` is `acct` and its tables are in the `norm_small` schema.

### 7.1 Building Query Output

The function

```sql
norm_gen.generate_types(p_schema_title text) returns text
```

returns an SQL script containing `CREATE TYPE` statements for the contract (JSON schema) identified by its title. The types are created in bottom-up order. Each type is named `<norm_schema>.<db_prefix>_<record_type>`:

```sql
drop type if exists norm_small.acct_email_record cascade;
create type norm_small.acct_email_record as (
    email_address  text,
    email_id  int8,
    email_priority  text,
    email_priority_id  int4
);
...
create type norm_small.acct_account_record as (
    account_id  int8,
    username  text,
    last_name  text,
    first_name  text,
    dob  date,
    emails  norm_small.acct_email_record[],
    phones  norm_small.acct_phone_record[]
);
```

`norm_gen.create_generated_types(p_schema_name text)` runs this script, creating the types in the database (see [section 8](#8-generating-the-functions)).

The function

```sql
norm_gen.build_nested_select_clause(
  p_hierarchy text,
  p_agg text default 'array_agg',
  p_top_alias text default 'top')
returns text
```

returns the SELECT and FROM clauses of a query. These clauses depend only on the JSON schema, since any NORM query returns an array of full hierarchical objects of the same (root) type. To produce a complete query, the output of this function must be followed by a WHERE clause.

- `p_agg` is the aggregate applied to the root rows. With the default, `array_agg`, the query returns one array. With `' '` (a blank), the query returns one row per root object, aliased `top_row`, which is useful when the rows must be sorted or paged before they are aggregated (see [section 7.3](#73-sorting-and-paging)).
- `p_top_alias` is the alias of the root table (see [section 7.4](#74-the-alias-of-the-root-table)).

`norm_gen.nested_root(p_hierarchy text)` returns the same clauses without the aggregate; it is equivalent to `build_nested_select_clause(p_hierarchy, ' ')`.

The following code is built for the `user_account` hierarchy:

```sql
 /* selecting user_account account */
 select  array_agg(
    /* Entering account_record */
    row(top.account_id  ,
    top.username  ,
    top.last_name  ,
    top.first_name  ,
    top.dob  ,
       (
          select array_agg(  /* Entering email_record */
    row(emails.email  ,
    emails.email_id  ,
    ep.email_priority  ,
    emails.email_priority_id)::norm_small.acct_email_record) /* closing array_agg */  emails_row
from  norm_small.email  emails
   join norm_small.email_priority ep on  ep.email_priority_id = emails.email_priority_id
where  top.account_id = emails.account_id
)  /* close subquery */
  ,
       (
          select array_agg(  /* Entering phone_record */
    row(phones.phone_id  ,
    pt.phone_type  ,
    phones.phone  ,
    phones.phone_type_id)::norm_small.acct_phone_record) /* closing array_agg */  phones_row
from  norm_small.phone  phones
   join norm_small.phone_type pt on  pt.phone_type_id = phones.phone_type_id
where  top.account_id = phones.account_id
)  /* close subquery */
)::norm_small.acct_account_record) /* closing array_agg */  top_row
from  norm_small.account  top
```

Each nested object becomes a sub-select on its base table, joined to its embedded tables (here `ep` and `pt`) and correlated with its parent.

### 7.2 Specifying Filtering Conditions

NORM generates filtering conditions from a search specification, expressed in JSON, that consists of simple conditions on attributes of any object in the hierarchy. A simple condition can take one of two forms:

```
{"<object-key>": {"<predicate>": "<value>"}}
{"<object-key>": "<value>"}
```

The available predicates are listed in Table 3. In the second form of the simple condition, `$eq` is the predicate.

**Table 3: Binary predicates**

| key | SQL op | description |
|---|---|---|
| `$eq` | `=` | equal to |
| `$lt` | `<` | less than |
| `$le` | `<=` | less than or equal to |
| `$ne` | `<>` | not equal to |
| `$ge` | `>=` | greater than or equal to |
| `$gt` | `>` | greater than |
| `$like` | `LIKE` | SQL LIKE predicate |
| other | `UNKNOWN` | forces an SQL error |

Simple conditions are placed into a hierarchy defined by the JSON schema of the query. The top key is the schema title; other keys represent the objects for which simple conditions are set. These object keys are needed only to resolve ambiguities (the same attribute name in different object types); otherwise, an attribute of a nested object can be given directly under the schema title.

An example of a search specification:

```json
{
  "user_account": {
    "last_name": "johns",
    "emails": {"email_priority": "primary"},
    "phones": {"phone_type": "cell"}
  }
}
```

This specification is converted into the following SQL conditions, which can be placed in a WHERE clause appended to a generated SELECT-FROM and, potentially, combined with hand-crafted conditions:

```sql
top. account_id IN (
   select account_id from norm_small.email where
     email_priority_id IN (
   select email_priority_id from norm_small.email_priority where
     email_priority  =  ('primary'::text) ) )
AND top. account_id IN (
   select account_id from norm_small.phone where
     phone_type_id IN (
   select phone_type_id from norm_small.phone_type where
     phone_type  =  ('cell'::text) ) )
AND top. last_name  =  ('johns'::text)
```

The function `build_conditions` converts a JSON specification into SQL conditions:

```sql
norm_gen.build_conditions(
  p_in json,
  p_top_alias text default 'top')
returns text
```

`p_top_alias` is the alias of the root table in the query; pass `NULL` if the root table has no alias (see [section 7.4](#74-the-alias-of-the-root-table)). The keys `$OrderBy`, `$Limit` and `$Offset` in the specification are ignored by `build_conditions`; they are handled by `build_order_by` (section 7.3).

Note that, although the NORM search specification may resemble other languages designed for querying JSON documents, no attempt is made in NORM to implement any of these languages or any subset of them.

### 7.3 Sorting and Paging

*New in this version of the guide.*

A search specification may contain three more keys next to the schema title. They control the order of the returned hierarchies and which of them are returned:

| key | value | SQL |
|---|---|---|
| `$OrderBy` | an array of sort items (see below) | `ORDER BY ...` |
| `$Limit` | the maximum number of hierarchies to return | `LIMIT n` |
| `$Offset` | the number of hierarchies to skip | `OFFSET n` |

Each item of the `$OrderBy` array has one of two forms:

| form | example | generated SQL |
|---|---|---|
| `"<attribute>"` | `"username"` | `top.username` |
| `{"<attribute>": "<direction>"}` | `{"dob": "desc"}` | `top.dob DESC` |

- An attribute is given by its JSON key. NORM replaces it with the mapped column, qualified with the alias of the table that holds it: the root table's alias (`top`) for columns of the root table, or the embedded table's alias for columns taken from an embedded table.
- Only two kinds of attributes can be used for sorting: attributes of the root object, and attributes taken from the root object's embedded tables. Hierarchies are sorted as whole units, by their root; the order of elements inside nested arrays is defined in the mapping (see [section 4.5](#45-sorting-nested-arrays)). Unlike filtering conditions, any other attribute, such as an attribute of a nested object (`phone_type` of `phones`), makes the query fail. NORM does not check the attributes itself: the error comes from PostgreSQL when the query is executed (for example, *column top.order_name does not exist* or *missing FROM-clause entry for table "pt"*).
- The direction is `asc` or `desc`, `nulls first` or `nulls last`, or a combination such as `desc nulls last`. It is not case-sensitive; the generated SQL is always in upper case. NORM looks only for the words `asc`, `desc`, `first` and `last` in the value and ignores any other text, so a misspelled direction does not cause an error: PostgreSQL's default order is used instead.
- An attribute that does not exist in the hierarchy produces `INVALID KEY<name>` in the SQL, which makes the query fail.

The items are sorted in the order in which they appear in the array. Values of `$Limit` and `$Offset` can be given as numbers or as strings.

An example:

```json
{
  "user_account": {"first_name": "alice"},
  "$OrderBy": [{"dob": "desc"}, "username"],
  "$Limit": 1
}
```

With the [small example](../small_example) data, `acct_from_db` called with this specification returns only `smithalice`, the younger of the two accounts whose first name is `alice`. Without `$Limit`, it returns `smithalice` followed by `aliceacct1`.

The function

```sql
norm_gen.build_order_by(
  p_in json,
  p_top_alias text default 'top')
returns text
```

returns the ORDER BY, LIMIT and OFFSET clauses for a search specification, each on its own line, or an empty string if the specification has none of these keys. For the example above, it returns:

```sql
ORDER BY top.dob DESC , top.username
LIMIT 1
```

The ORDER BY clause applies to the root rows. To sort and page whole hierarchies, sort the root rows first and aggregate them afterwards. This is what the generated `*_from_db` functions do:

```sql
select array_agg(top_row) from (
   <build_nested_select_clause(<hierarchy>, ' ')>
   where <build_conditions(p_cond)>
   <build_order_by(p_cond)>
) pre_agg
```

The helper `norm_gen.select_options(jkw text)` maps `$Limit` to `LIMIT ` and `$Offset` to `OFFSET `; any other value gives `UNKNOWN `.

> **Caution.** The values of `$Limit` and `$Offset` are copied into the generated SQL without any checks. Never pass these values to NORM directly from untrusted input; validate them in the application first.

### 7.4 The Alias of the Root Table

*New in this version of the guide.*

In the generated SELECT-FROM, the base table of the root object has the alias `top` by default. Conditions on attributes of the root object, and the ORDER BY clause, are qualified with this alias (`top.last_name`). Qualifying the columns prevents errors when an embedded table of the root object has a column with the same name as the root table (for example, a lookup table joined on a column of the same name).

Conditions on nested objects are generated as `IN` sub-selects on their own tables; inside these sub-selects, columns are not qualified.

`build_nested_select_clause`, `build_conditions`, `build_order_by` and `generate_from_db` accept the alias as their last parameter, `p_top_alias`. When combining their outputs into one query, pass the same alias to all of them. `build_conditions` also accepts `NULL`, which produces unqualified columns, as in earlier versions of NORM.

## 8 Generating the Functions

NORM promotes the use of stored functions. For each hierarchy, NORM generates functions that the application calls to read and modify it. The usual sequence, after the schema is compiled with `ts_all`, is:

```sql
select norm_gen.create_generated_types('user_account');   -- the output types
select norm_gen.generate_select_by_id('user_account');    -- <prefix>_select_by_ids
select norm_gen.generate_from_db('user_account');         -- <prefix>_from_db
select norm_gen.generate_to_db_function('user_account');  -- <prefix>_to_db
```

The generated functions are created in the hierarchy's `norm_schema` (by default, its `db_schema`), and their names start with its `db_prefix`. For the `user_account` hierarchy, they are `norm_small.acct_select_by_ids`, `norm_small.acct_from_db`, and `norm_small.acct_to_db`. The types must be created first, because the other functions return them. Re-run the generators after re-compiling a schema.

The output of the generated functions is a PostgreSQL array of composite values. Convert it to JSON with `to_json` or `to_jsonb`, either in the database or in the application:

```sql
select jsonb_pretty(to_jsonb(norm_small.acct_select_by_ids(array[2])));
```

```json
[
    {
        "dob": "1989-04-01",
        "emails": [
            {
                "email_id": 2,
                "email_address": "johnsonbs@hotmail.com",
                "email_priority": "primary",
                "email_priority_id": 1
            }
        ],
        "phones": null,
        "username": "bobacct2",
        "last_name": "johnson",
        "account_id": 2,
        "first_name": "bob"
    }
]
```

Note that a nested array without any elements is returned as `null` rather than as an empty array.

### 8.1 create_generated_types

```sql
norm_gen.create_generated_types(p_schema_name text) returns text
```

runs the script produced by `generate_types` and returns the schema name.

### 8.2 generate_select_by_id

```sql
norm_gen.generate_select_by_id(p_schema_name text) returns text
```

generates and stores in the database a function that combines the generated SELECT and FROM clauses with a filter on an array of primary key values of the root object, and executes the resulting SQL dynamically:

```sql
<norm_schema>.<db_prefix>_select_by_ids(p_ids <root key type>[])
returns <norm_schema>.<db_prefix>_<root record_type>[]
```

`generate_select_by_id` returns the name of the generated function, or a text starting with `ERROR:` if the generation failed.

### 8.3 generate_from_db

```sql
norm_gen.generate_from_db(
  p_schema_name text,
  p_top_alias text default 'top')
returns text
```

generates and stores in the database a search function that combines the generated SELECT-FROM with the search conditions, sorting, and paging of a search specification (sections 7.2 and 7.3), and executes the resulting SQL dynamically:

```sql
<norm_schema>.<db_prefix>_from_db(p_cond json)
returns <norm_schema>.<db_prefix>_<root record_type>[]
```

`generate_from_db` returns the name and the return type of the generated function, for example:

```
Function: norm_small.acct_from_db, Return type: norm_small.acct_account_record []
```

or `ERROR:Invalid schema name: <name>` if no schema with this title is compiled.

The generated function checks that the top key of the specification (other than `$OrderBy`, `$Limit` and `$Offset`) is the title of its hierarchy, and raises an exception otherwise. A specification without conditions, such as `{"user_account": {}}`, returns all hierarchies. Some examples:

```sql
-- accounts with a cell phone
select norm_small.acct_from_db('{"user_account": {"phones": {"phone_type": "cell"}}}');

-- the second and third accounts, ordered by username
select norm_small.acct_from_db(
  '{"user_account": {}, "$OrderBy": ["username"], "$Limit": 2, "$Offset": 1}');
```

## 9 Modifications

NORM provides the means for automatic modification under the assumption that all base tables of the objects in the hierarchy have automatically assigned surrogate primary keys (selected from a database sequence or produced by a trigger).

An application forms an update request as an array of JSON hierarchies. The structure of these hierarchies follows the JSON schema, with some additions. The following rules guide the interpretation of an update request:

- If an object at any level of the hierarchy contains a value of the attribute mapped to the base table's primary key, this object is updated with the values of the other attributes specified in the request. Only attributes mapped to the object's base table may be updated.
- If an object contains a value of the attribute mapped to the primary key and the additional key `"cmd"` with the value `"DELETE"` (in any case), then this object and all its descendants are deleted from the database.
- If an object does not contain a value mapped to the primary key, then none of its descendants should contain values for primary keys, and the object is inserted together with its descendants. New surrogate values of primary keys are assigned to inserted objects.

An example of an update request is shown below:

```json
[
    {
        "booking_id": 556470,
        "cmd": "DELETE"
    },
    {
        "passengers": [
            {
                "last_name": "Jones",
                "account_id": 238648,
                "first_name": "Lucy"
            }
        ],
        "booking_legs": [
            {
                "leg_num": 1,
                "flight_id": 558238
            },
            {
                "leg_num": 2,
                "flight_id": 563410
            }
        ],
        "booking_reference": "IYZI42"
    },
    {
        "booking_id": 3974917,
        "passengers": [
            {
                "cmd": "DELETE",
                "passenger_id": 11479596
            },
            {
                "last_name": "SCOTT",
                "first_name": "MILES",
                "passenger_id": 11479599
            }
        ],
        "booking_legs": [
            {
                "flight_id": 432724,
                "booking_leg_id": 11453272
            },
            {
                "flight_id": 427273,
                "booking_leg_id": 11453273
            }
        ]
    },
    {
        "booking_id": 2733047,
        "booking_reference": "Q8JX22"
    }
]
```

All modifications are performed with bulk operations. For any update request, NORM executes at most one DELETE, one UPDATE, and two INSERT SQL statements for each object type in the JSON schema, no matter how many instances of the objects are included in the update request.

The following function generates the PostgreSQL types and functions needed to modify the hierarchies defined in a JSON schema, and returns them as an SQL script:

```sql
norm_gen.build_to_db(p_hierarchy text) returns text
```

NORM also provides a high-level function that executes the script generated by `build_to_db`:

```sql
norm_gen.generate_to_db_function(p_schema_name text) returns text
```

It returns the name of the main generated function, or a text starting with `ERROR:` if the generation failed. The generated function is:

```sql
<norm_schema>.<db_prefix>_to_db(p_in json) returns <root key type>[]
```

It takes an update request and returns the primary key values of the root objects it inserted, updated, or deleted. For example:

```sql
select norm_small.acct_to_db('[{"account_id": 1, "last_name": "jones"}, {"username": "new4"}]');
```

updates account 1 and inserts a new account, returning both keys.

## 10 Helper Functions

The functions in [sql/helpers_pkg.sql](../sql/helpers_pkg.sql) generate table definitions from a hierarchy, or a hierarchy from a table definition. They cover only the most basic cases, and this is intentional: more complicated mappings and database design should be done in the database. Their output must be either tailored manually or used as is, in extremely simple cases, for rapid prototyping.

| function | returns |
|---|---|
| `table_to_transfer_schema(db_schema text, db_table text, transfer_schema_title text default null)` | A JSON schema for a single-object hierarchy containing all columns of one table. The title defaults to the table name. |
| `transfer_schema_to_table()` | One row per object of every compiled hierarchy, with columns `schema_title`, `transfer_object_name`, `table_def` (a `CREATE TABLE` statement), and `pk_constraint` (an `ALTER TABLE ... ADD CONSTRAINT ... PRIMARY KEY` statement). Filter the rows with a WHERE clause. |
| `transfer_schema_alter_table(p_schema_title text)` | `ALTER TABLE ... ADD COLUMN` statements for attributes of the hierarchy that have no column in their tables yet. |
| `transfer_schema_alter_table_exec(p_schema_title text)` | Executes the statements of `transfer_schema_alter_table`. |
| `transfer_schema_drop_column(p_schema_title text)` | `ALTER TABLE ... DROP COLUMN` statements for columns of the hierarchy's tables that no attribute is mapped to. |
| `transfer_schema_drop_column_exec(p_schema_title text)` | Executes the statements of `transfer_schema_drop_column`, and returns them. |

In the generated column definitions, `number` attributes become `numeric`. `transfer_schema_to_table` makes all other attributes `text`; `transfer_schema_alter_table` makes `string` attributes with `"format": "date"` or `"format": "date-time"` `timestamptz`, and other `string` attributes `text`.

For example, a hierarchy for a single lookup table can be created, compiled, and used in a few statements:

```sql
select norm_gen.ts_all(
  norm_gen.table_to_transfer_schema('norm_small', 'phone_type', 'phone_types'));
select norm_gen.create_generated_types('phone_types');
select norm_gen.generate_from_db('phone_types');
```

> **Caution.** The `_exec` functions change table definitions without asking. `transfer_schema_drop_column_exec` drops every column that is not mapped in the hierarchy, including columns used by other applications. Review the output of `transfer_schema_alter_table` and `transfer_schema_drop_column` before executing it.

## 11 Known Issues

- **Key names.** JSON keys are case-sensitive but are derived from PostgreSQL type attribute names, which are case-insensitive. As a result, the keys in the outgoing JSON objects may differ from those specified in the contract. The fix is easy, but the repository owner hates double-quoted names in SQL.
- **`norm_gen`.** The schema name `norm_gen` is hard-coded.
- **`$cmd`.** The delete marker in update requests is `cmd`; it probably should be `$cmd`, like other NORM keywords.
- **Sorting.** In `build_order_by`:
  - passing `NULL` as the alias drops the whole ORDER BY clause, instead of producing unqualified columns;
  - attributes mapped to expressions (`"db_expression": "Y"`) are qualified like columns, producing invalid SQL such as `top.upper(name)`, so `$OrderBy` cannot sort on them;
  - an attribute name used by more than one object of the hierarchy gets an ORDER BY entry for each of these objects. When one of them is the root object, sorting on that root attribute fails, although it is allowed;
  - sorting on an attribute of a nested object does not fail, as it should (see [section 7.3](#73-sorting-and-paging)), when the root table happens to have a column with the same name as the attribute's column: the hierarchies are then sorted by the root table's column.

  Attributes mapped to expressions cannot be used in the mapping key `order_by` either, for the same reason (see [section 4.5](#45-sorting-nested-arrays)).

  The test suite tracks the first three issues as expected failures in `tests/test_order_by.py`.
- **Unchecked values.** The values of `$Limit` and `$Offset` are copied into the generated SQL as written (see [section 7.3](#73-sorting-and-paging)).

## 12 Conclusions

NORM provides functionality similar to ORMs but avoids several pitfalls, due to its implementation on the database rather than the application side of the interaction. The generated code is sufficient for the most common kinds of interactions between an application and a database.

In contrast with ORMs, NORM encourages bulk operations on the database and thus provides unbeatable performance benefits.

## References

1. Henrietta Dombrovskaya, Jeff Czaplewski, and Boris Novikov. Connecting galaxies: Bridging the gap between databases and applications. In *SOFSEM 2020: Theory and Practice of Computer Science*, volume 12011 of Lecture Notes in Computer Science, pages 648–656. Springer, 2020. [doi:10.1007/978-3-030-38919-2_54](https://doi.org/10.1007/978-3-030-38919-2_54)
2. Henrietta Dombrovskaya, Boris Novikov, and Anna Bailliekova. *PostgreSQL Query Optimization*. Apress, 2021. [doi:10.1007/978-1-4842-6885-8](https://doi.org/10.1007/978-1-4842-6885-8)
3. NORM on GitHub: <https://github.com/hettie-d/NORM>
4. The [presentations](../presentations) directory of the repository: SOFSEM 2020 and Swiss PG Day 2022.
