--delete from norm_gen.transfer_schema_object

drop type if exists norm_gen.json_schema_top cascade;
create type norm_gen.json_schema_top as (
  title text,
  type text,
  description text,
  db_mapping json,
  items json,
  definitions json
  );

drop type if exists norm_gen.json_schema_mapping cascade;
create type norm_gen.json_schema_mapping as (
  db_schema text,
  db_prefix  text,
  norm_schema text
  );

drop type if exists norm_gen.t_d_object cascade;
create type norm_gen.t_d_object as (
  db_schema text,
  db_table text,
  db_expression text,
  pk_col text,
  parent_fk_col text,
  t_parent_object text,
  t_parent_object_id int,
  record_type text,
  embedded norm_gen.t_d_link[],
  properties json
  );
drop type if exists norm_gen.json_schema_object cascade;
create type norm_gen.json_schema_object as (
  "type" text,
  db_mapping json,
  properties json
  );

drop type if exists norm_gen.json_schema_key;
create type norm_gen.json_schema_key as (
  "type"text,
  items json,
  "format" text,
  db_mapping json
 );

drop type if exists norm_gen.td_key_mapping cascade;
create type  norm_gen.td_key_mapping as (
  db_table text,
  db_source_alias text,
  db_col text,
  db_expression text,
  db_type text,
  fk_col text,
  ref_object text,
  ref_object_id int   --- useless, cannot come from json
  );

drop function if exists norm_gen.save_transfer_schema (p_schema json,
 p_delete boolean) cascade;

create or replace function norm_gen.save_transfer_schema (p_schema json,
p_delete boolean default false,
p_norm_schema_name text = 'norm_gen')
returns int
language plpgsql
as
$body$
declare 
v_transfer_schema_id int;
v_sql text;
begin
if p_delete is true
then
v_sql:=format($sql$
delete from %I.transfer_schema where transfer_schema_name=(
   select title from json_populate_record (NULL::norm_gen.json_schema_top,
            %L))
$sql$,
   p_norm_schema_name,
   p_schema);
execute v_sql;
end if;
v_sql:=format($sql$
insert into %I.transfer_schema (
     transfer_schema_name,
     transfer_schema_type,
     transfer_schema_description,
     transfer_schema_root_object,
     definitions,
     db_schema,
     db_prefix,
     norm_schema)
(select
      p.title,
      p.type,
      p.description,
      split_part(p.items->>'$ref', '/',3) as root_object,
      p.definitions,
      m.db_schema,
      coalesce(m.db_prefix, p.title) as db_prefix,
      coalesce(m.norm_schema, m.db_schema) as norm_schema
      from  json_populate_record (NULL::norm_gen.json_schema_top,%L) p,
        json_populate_record (NULL::norm_gen.json_schema_mapping,p.db_mapping) m)
    ON CONFLICT (transfer_schema_name)
    DO UPDATE SET 
     transfer_schema_type = excluded.transfer_schema_type,
     transfer_schema_description=excluded.transfer_schema_description,
     transfer_schema_root_object=excluded.transfer_schema_root_object,
     definitions=excluded.definitions,
     db_schema=excluded.db_schema,
     db_prefix=excluded.db_prefix,
     norm_schema=excluded.norm_schema
  returning transfer_schema_id
$sql$,
   p_norm_schema_name,
   p_schema);
execute v_sql into v_transfer_schema_id;
      return v_transfer_schema_id;
end ;$body$;

drop function if exists norm_gen.save_schema_object(p_transfer_schema_id int) cascade;
create or replace function norm_gen.save_schema_object (
p_transfer_schema_id int,
p_norm_schema_name text = 'norm_gen')
returns setof norm_gen.transfer_schema_object
language plpgsql
as
$body$
declare
v_dflt_schema text;
v_definitions json;
v_sql text;
begin
v_sql:=format($sql$
select db_schema, definitions
from %I.transfer_schema
     where transfer_schema_id=%L
$sql$,
   p_norm_schema_name,
   p_transfer_schema_id);
execute v_sql into v_dflt_schema, v_definitions;
v_sql:=format($sql$
delete from %I.transfer_schema_object
  where transfer_schema_id=%L
$sql$,
   p_norm_schema_name,
   p_transfer_schema_id);
execute v_sql;
v_sql:=format($sql$
insert into %I.transfer_schema_object
   (
   transfer_schema_id,
   t_object,
   db_schema,
   db_table,
   db_pk_col,
   db_parent_fk_col,
   db_expression,
   db_record_type,
   link ,
   properties
   )
select
   %L,
   d.key as t_object_name,
   coalesce(m.db_schema, %L),
   m.db_table,
   m.pk_col,
   m.parent_fk_col,
   coalesce(m.db_expression,'N'),
   m.record_type,
---   m.embedded,
   case when m.embedded is NULL then NULL
   else
   (select array_agg(row(
       al.alias,
       coalesce(al.db_schema, m.db_schema, %L),
       al.db_table, 
       coalesce(al.db_expression, 'N' ),
       al.pk_col, 
       al.fk_col
       )::norm_gen.t_d_link)
     from unnest (m.embedded) al)
   end  as link,
   f.properties
from  (select * from json_each (%L )) d,
       json_populate_record (NULL::norm_gen.json_schema_object, d.value)f,
       json_populate_record (
       NULL::norm_gen.t_d_object,  f.db_mapping) m
$sql$,
   p_norm_schema_name,
   p_transfer_schema_id,
   v_dflt_schema,
   v_dflt_schema,
   v_definitions);
execute v_sql;
v_sql:=format($sql$
select * from  %I.transfer_schema_object
      where transfer_schema_id=%L
$sql$,
   p_norm_schema_name,
   p_transfer_schema_id);
return query execute v_sql;
end; $body$;

drop function  if exists  norm_gen.save_schema_object_key (p_transfer_schema_id int) cascade;
create or replace function norm_gen.save_schema_object_key (
p_transfer_schema_id int,
p_norm_schema_name text = 'norm_gen')
returns setof norm_gen.transfer_schema_key
language plpgsql
as
$body$
declare v_sql text;
begin
v_sql:=format($sql$
insert into %I.transfer_schema_key
   (
   transfer_schema_object_id,
   t_key_name,
   t_key_type,
   t_key_format,
   t_key_items,
   db_table,
   db_source_alias,
   db_col,
   db_expression,
   db_type,
   fk_col,
   ref_object,
   ref_object_id,
   key_position
)
select
   s.transfer_schema_object_id,
   k.key as t_key_name,
   p."type"as t_key_type,
   p.format as t_key_format,
   p.items as t_object_items,
   coalesce (km.db_table,
      case
      when km.db_source_alias is not null then
           (select db_table
           from        unnest (s.link) al
           where al.alias = km.db_source_alias
           )
      else  s.db_table
      end
      ) as db_table,
   km.db_source_alias,
   coalesce (km.db_col, k.key) as db_col,
   coalesce(km.db_expression,'N') as db_expression,
   coalesce(km.db_type,
      s.db_schema || $$.$$ ||
coalesce (km.db_table,
      case
      when km.db_source_alias is not null then
           (select db_table
           from        unnest (s.link) al
           where al.alias = km.db_source_alias
           )
      else  s.db_table
      end)
     || $$.$$ || coalesce(km.db_col, k.key)|| $$%%type$$),
   km.fk_col,
 split_part(p.items->>'$ref', '/',3),
 (select transfer_schema_object_id from
 %I.transfer_schema_object
        where transfer_schema_id=%L
        and t_object=split_part(p.items->>'$ref', '/',3) ),
 row_number()  over(partition by s.transfer_schema_object_id order by k.ordinality)
from  %I.transfer_schema_object s,
   json_each(s.properties) with ordinality k,
   json_populate_record (NULL::norm_gen.json_schema_key,   k.value) p,
   json_populate_record (NULL::norm_gen.td_key_mapping,   p.db_mapping) km
   where transfer_schema_id=%L
$sql$,
   p_norm_schema_name,
   p_norm_schema_name,
   p_transfer_schema_id,
   p_norm_schema_name,
   p_transfer_schema_id);
execute v_sql;

v_sql:=format($sql$
update %I.transfer_schema_object o
set
t_parent_object =(select  po.t_object from %I.transfer_schema_key k
      join %I.transfer_schema_object po
      using (transfer_schema_object_id)
      where
      k.ref_object = o.t_object
       and po.transfer_schema_id=o.transfer_schema_id)
    where transfer_schema_id=%L
$sql$,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_transfer_schema_id);
execute v_sql;
    
/*correctly assign db types for record types */
v_sql:=format($sql$
update %I.transfer_schema_key k
set db_type_calc =(
              select
                  ts.norm_schema||'.' ||ts.db_prefix || $$_$$ ||ob.db_record_type
              from %I.transfer_schema_object ob
               join %I.transfer_schema ts
                  on ts.transfer_schema_id = ob.transfer_schema_id
              where ob.transfer_schema_object_id=k.ref_object_id
              )
 where  t_key_type = $$object$$
         and k.transfer_schema_object_id in (
           select transfer_schema_object_id
           from %I.transfer_schema_object
           where transfer_schema_id=%L
           )
$sql$,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_transfer_schema_id);
execute v_sql;
/*correctly assign db types for arrays of records */
v_sql:=format($sql$
update %I.transfer_schema_key k
set db_type_calc =(
               select
                   ts.norm_schema||'.' || ts.db_prefix || $$_$$ ||ob.db_record_type ||'[]'
               from %I.transfer_schema_object ob
               join %I.transfer_schema ts
                  on ts.transfer_schema_id = ob.transfer_schema_id
               where ob.transfer_schema_object_id=k.ref_object_id
               )
 where  t_key_type = $$array$$
         and k.transfer_schema_object_id in (
                       select transfer_schema_object_id
                       from %I.transfer_schema_object
                       where transfer_schema_id=%L
                       )
$sql$,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_transfer_schema_id);
execute v_sql;
v_sql:=format($sql$
select * from %I.transfer_schema_key
       where transfer_schema_object_id in (
           select transfer_schema_object_id
           from %I.transfer_schema_object
           where transfer_schema_id =%L
           )
$sql$,
   p_norm_schema_name,
   p_norm_schema_name,
   p_transfer_schema_id);
return query execute v_sql;
end;$body$;

drop function if exists norm_gen.update_db_type (int);
create or replace function norm_gen.update_db_type (
p_transfer_schema_id int,
p_norm_schema_name text = 'norm_gen')
returns setof norm_gen.transfer_schema_key
language plpgsql
as
$body$
declare v_sql text;
begin
v_sql:=format($sql$
update %I.transfer_schema_key k set
   db_type_calc = (
      select
         t.typname  :: text
       from pg_class c
       join pg_attribute a on c.oid = a.attrelid
                           and c.relname=k.db_table and attname=k.db_col
        join pg_namespace n on n.oid = c.relnamespace
                        and n.nspname=(
                        select db_schema
                        from %I.transfer_schema_object
                     where transfer_schema_object_id=k.transfer_schema_object_id
                     )
         join pg_type t on atttypid =t.oid
    )
 where transfer_schema_object_id in (
        select transfer_schema_object_id
        from %I.transfer_schema_object
        where transfer_schema_id=%L )
               and t_key_type not in  ('array', 'object')
$sql$,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_transfer_schema_id);
execute v_sql;
        
v_sql:=format($sql$
select * from %I.transfer_schema_key
       where transfer_schema_object_id in (select transfer_schema_object_id
      from %I.transfer_schema_object  where transfer_schema_id =%L )
$sql$,
   p_norm_schema_name,
   p_norm_schema_name,
   p_transfer_schema_id);
return query execute v_sql;
end;$body$;


/* 
Function transfer_schema_xref()  checks references to database objects
and cross-references in schemas stored internall to NORM. 
Usage:
select error_msgs from norm_gen.transfer_schema_xref(21);
Without p_transfer_schema_id, all compiled transfer schemas are checked.

*/
drop function if exists norm_gen.transfer_schema_xref();
create or replace function norm_gen.transfer_schema_xref(
   p_transfer_schema_id int = NULL,
   p_norm_schema_name text = 'norm_gen')
returns table (transfer_schema_id int, error_msgs text)
stable language plpgsql as
$body$
declare
v_sql text;
begin
v_sql:=format($sql$
select 
   transfer_schema_id,
   string_agg(err_msg, $$,
   $$) as error_msgs
from (
select distinct  
transfer_schema_id, 
$$Schema: $$ || db_schema || $$ does not exist$$ as err_msg
from %I.transfer_schema_object
where db_schema not in (
select schema_name
from information_schema.schemata)
union all
(select distinct  
transfer_schema_id, 
$$Table in $$ || t_object ||$$: $$ || db_schema || $$.$$ || db_table || $$ does not exist$$ as err_msg
from %I.transfer_schema_object
where db_schema in (
select schema_name
from information_schema.schemata)
and db_expression = 'N'
and db_table not in (
select table_name from information_schema.tables
where table_schema = db_schema))
---
union all
(select distinct  
transfer_schema_id, 
$$Column in $$ || tso.t_object ||$$/$$|| tsk.t_key_name ||$$: $$ || db_schema || $$.$$ || tso.db_table ||$$.$$ || tsk.db_col || $$ does not exist$$ as err_msg
from %I.transfer_schema_object tso
join %I.transfer_schema_key tsk
   on tso.transfer_schema_object_id =tsk.transfer_schema_object_id
where db_schema in (
select schema_name
from information_schema.schemata)
and tsk.db_expression = 'N'
and tso.db_table in (
select table_name from information_schema.tables
where table_schema = tso.db_schema)
and tsk.t_key_type not in ($$array$$, $$object$$)
and tsk.db_col not in(
select column_name 
from information_schema.columns
where table_schema = tso.db_schema
and table_name = tsk.db_table)  )
union all
(select 
   transfer_schema_id,
   $$Invalid ref to root object:$$ || transfer_schema_root_object
from %I.transfer_schema ts
where transfer_schema_root_object not in (
select t_object 
from %I.transfer_schema_object tso
where tso.transfer_schema_id = ts.transfer_schema_id))
union all
(select 
   tso.transfer_schema_id, 
   $$Invalid link in $$ || tso.t_object || $$/$$ || t_key_name || $$: $$ ||  tsk.ref_object
from  %I.transfer_schema_key tsk
join  %I.transfer_schema_object tso
on tsk.transfer_schema_object_id = tso.transfer_schema_object_id
where tsk.t_key_type in ($$array$$, $$object$$)
and tsk.ref_object not in (
select t_object from %I.transfer_schema_object tsr
where tsr.transfer_schema_id = tso.transfer_schema_id))
union all
(select 
   tso.transfer_schema_id, 
   $$Orphan: $$ || tso.t_object
from %I.transfer_schema_object tso
where t_object not in (
select transfer_schema_root_object from %I.transfer_schema ts
where ts.transfer_schema_id = tso.transfer_schema_id)
and t_object not in (
select ref_object 
from %I.transfer_schema_key tsk
join %I.transfer_schema_object tsr
on tsr.transfer_schema_object_id = tsk.transfer_schema_object_id
where t_key_type in ($$array$$, $$object$$)
and tsr.transfer_schema_id = tso.transfer_schema_id))
) msgs
where %L is null or transfer_schema_id = %L
group by transfer_schema_id
$sql$,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_transfer_schema_id,
   p_transfer_schema_id);
return query execute v_sql;
end;
$body$;

/* Function and procedure for preparing ORDER By clause for nested arrays 
*/
drop function if exists norm_gen.db_order_by (int, text, json);
create or replace function norm_gen.db_order_by (
ts_object_id  int,
p_alias text,
js_order json,
p_norm_schema_name text = 'norm_gen')  returns text
language plpgsql as
$body$
declare
v_sql text;
v_result text;
begin
v_sql:=format($sql$
select 
--  pos, order_key, order_supp, 
string_agg(
coalesce( tk.db_source_alias,  %L)  ||'.'  || 
coalesce(tk.db_col, 'INVALID_KEY_' || order_key) || ' '|| order_supp, ','
order by pos) order_claus
from 
(select  row_number() over() as pos, 
    a.value ,
       case when position('{' in a.value)>0 then
      (select  key 
      from json_each_text(a.value::json))
      else a.value end order_key,
       case when position('{' in a.value)>0 then
      (select     norm_gen.ordering_supp_options(value)  
      from json_each_text(a.value::json))
      else  '' end order_supp
from json_array_elements_text(%L) a
 ) ord 
 left join  %I.transfer_schema_key tk
 on tk.t_key_name = ord.order_key
    and tk. transfer_schema_object_id = %L
$sql$,
   p_alias,
   js_order,
   p_norm_schema_name,
   ts_object_id);
execute v_sql into v_result;
return v_result;
end;
$body$;

drop procedure if exists norm_gen.refresh_ts_order_by ();
create or replace procedure norm_gen.refresh_ts_order_by (
p_norm_schema_name text = 'norm_gen')
language plpgsql as
$body$
declare v_sql text;
begin
v_sql:=format($sql$
truncate %I.transfer_schema_order_by
$sql$,
   p_norm_schema_name);
execute v_sql; 
v_sql:=format($sql$
insert into %I.transfer_schema_order_by 
select 
k.transfer_schema_key_id,
  k.ref_object_id,  
p.transfer_schema_id,
p.transfer_schema_object_id,
k.t_key_name, 
db_m.value,
norm_gen.db_order_by(k.ref_object_id, k.t_key_name, db_m.value, %L) as db_ord 
from 
%I.transfer_schema_key k
join %I.transfer_schema_object p
   on k.transfer_schema_object_id = p.transfer_schema_object_id,
lateral json_each(p.properties)  prop,
lateral json_each(prop.value) a_it,
lateral json_each(a_it.value) db_m 
where 
   k.t_key_type = 'array'
   and k.t_key_name = prop.key
   and a_it.key = 'db_mapping'
   and db_m.key = 'order_by'
$sql$,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name);
execute v_sql;
end;
$body$;


/* replacement for ts_all() including generation of all NORM functions 
*/
drop function if exists norm_gen.prepare_transfer_schema;
create or replace function norm_gen.prepare_transfer_schema (
   p_schema json,
   p_norm_schema_name text = 'norm_gen') returns text
language plpgsql
as
$body$
declare 
   v_transfer_schema_id int;
   v_ts_name text;
   v_to_db text;
   v_types text;
   v_from_db text;
   v_by_id  text;
   v_sql text;
   v_generated_type_defs text = ' ';
   v_generated_select_clause text = ' ';
   v_generated_from_db text = ' ';
   v_generated_build_conditions text = ' ';
   v_generated_by_id text = ' ';
   v_generated_to_db text = ' ';

begin
select norm_gen.save_transfer_schema (p_schema, 'false', p_norm_schema_name) into v_transfer_schema_id;
perform norm_gen.save_schema_object (v_transfer_schema_id, p_norm_schema_name);
perform norm_gen.save_schema_object_key (v_transfer_schema_id, p_norm_schema_name);
perform norm_gen.update_db_type(v_transfer_schema_id, p_norm_schema_name);
--
call norm_gen.refresh_ts_order_by (p_norm_schema_name);
---
v_sql:=format($sql$
select transfer_schema_name
   from %I.transfer_schema
   where transfer_schema_id = %L
$sql$,
   p_norm_schema_name,
   v_transfer_schema_id);
execute v_sql into v_ts_name;
---
select norm_gen.generate_types(p_schema_name, p_norm_schema_name) 
  into v_generated_type_def;
execute v_generated_type_def;
select  norm_gen.nested_root(p_schema_name,
   p_norm_schema_name) into v_generated_select_clause;
select norm_gen.generate_from_db(v_ts_name, p_norm_schema_name=>p_norm_schema_name) into v_generated_from_db;
select norm_gen.generate_select_by_id(v_ts_name, p_norm_schema_name) into v_generated_by_id;
select norm_gen.build_to_db (p_schema_name, p_norm_schema_name) into v_generated_to_db;
execute v_generated_to_db;
---
insert into transfer_schema_sources 
values (
   v_ts_name,
   p_schema,
   v_generated_type_def,
   v_generated_select_clause,
   v_generated_from_db,
   v_generated_build_conditions,
   v_generated_by_id,
   v_generated_to_db
)
on conflict (transfer_schema_name) do update set
transfer_schema_def = excluded.p_schema,
generated_type_defs = excluded.v_generated_type_def,
generated_select_clause = excluded.v_generated_select_clause,
generated_from_db t= excluded.v_generated_from_db,
generated_build_conditions = excluded.v_generated_build_conditions,
generated_by_id = excluded.generated_by_id,
generated_to_db = excluded.v_generated_to_db;
;
---
return 
   'transfer_schema_name:'|| v_ts_name ||$$
   $$ || 'transfer_schema_id:'|| v_transfer_schema_id 
/*   
   ||$$
   $$ || 'type definitions: '|| v_types || $$
   $$ || 'from_db function: '|| v_from_db || $$
   $$ || 'select_by_id function: '|| v_by_id || $$
   $$ || 'to_db function: '|| v_to_db 
  */ 
   || $$
   $$ ||
   (select coalesce(max(error_msgs), $$ $$) from norm_gen.transfer_schema_xref(v_transfer_schema_id, p_norm_schema_name))
   ;
end;
$body$;

