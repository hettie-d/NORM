/* This script must be executed after 'create_and_initialize_tables.sql'
 cd to the directory containing small example
\cd <your  directory containing small example>
*/

set search_path to norm_small,norm_gen;

--- compile JSON schema
\set  p_schema `cat user_account.json`
select prepare_transfer_schema(:'p_schema'::json);

\set  p_schema `cat user_account_em.json`
select prepare_transfer_schema(:'p_schema'::json);
/* 
The names of all generated database objects (functions and types) have a prefix 'acct'specified in the schema.

The statement above generated the following (and some other) functions:

 norm_small.acct_to_db
 norm_small.acct_select_by_ids
 norm_small.acct_from_db

These functions provide an easiest way to use NORM.

Files select_by_ids.sql, building_search_conditions_readme.sql, and to_db_examples.sql 
contain usage examples for acct_select_by_ids,  acct_from_db, and acct_to_db, respectively.
*/