create schema if not exists norm_gen;
set search_path to norm_gen;
\ir create_norm_gen_tables.sql;
call norm_gen.create_norm_gen_tables();
\ir build_order_clause.sql
\ir build_conditions_pkg.sql
\ir build_return_type_pkg.sql
\ir build_select_pkg.sql
\ir build_to_db.sql
\ir create_generated_types.sql
\ir generate_from_db.sql
\ir generate_select_by_ids.sql
\ir generate_to_db_function.sql
\ir process_schema_pkg.sql
\ir ts_all.sql
\ir helpers_pkg.sql

