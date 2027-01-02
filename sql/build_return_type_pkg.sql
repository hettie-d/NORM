drop function if exists norm_gen.build_return_type (int, text);
create or replace function norm_gen.build_return_type (
  p_transfer_schema_id int, p_root_object text,
  p_norm_schema_name text = 'norm_gen')
  returns text
language plpgsql as
$body$
declare
v_sql text;
v_result text;
begin
v_sql:=format($sql$
select 
/* Entering an object */
    ( $$/* entering $$ || $$ : $$ || %L || $$ */
 $$) ||
  /* traverse sub-tree recursively */
  (select coalesce(string_agg(
       norm_gen.build_return_type ( %L, ref_object, %L), 
       $$
  $$), $$ $$)
  from %I.transfer_schema_key k
join %I.transfer_schema_object   ob
on k.transfer_schema_object_id = ob.transfer_schema_object_id
where 
  ob.transfer_schema_id=%L 
  and ob.t_object = %L
  and t_key_type in ($$object$$,$$array$$)
  )  ||
  /* The sub-tree is done, complete processing of current object */
  (select 
$$drop type if exists $$ ||ts.norm_schema||'.'|| ts.db_prefix ||$$_$$ || db_record_type || $$ cascade;
  create type $$ ||ts.norm_schema||'.'||  ts.db_prefix ||$$_$$ || db_record_type || $$ as (
      $$||
  --- $$ ---generate type columns here $$ || 
  (select 
      string_agg (col, $$,
      $$ ) from (select t_key_name  || $$  $$ || 
      coalesce (db_type_calc,db_type)as col
from %I.transfer_schema_key k
join  %I.transfer_schema_object   ob
on k.transfer_schema_object_id = ob.transfer_schema_object_id
where ob.t_object = %L
and   ob.transfer_schema_id=%L 
 order by key_position ) a
  ) ||
  $$
  );
  $$
   from %I.transfer_schema_object  ob
join  %I.transfer_schema ts
on ts.transfer_schema_id = ob.transfer_schema_id
   where ob.t_object = %L
      and ts.transfer_schema_id=%L)
$sql$,
   p_root_object,
   p_transfer_schema_id,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_transfer_schema_id,
   p_root_object,
   p_norm_schema_name,
   p_norm_schema_name,
   p_root_object,
   p_transfer_schema_id,
   p_norm_schema_name,
   p_norm_schema_name,
   p_root_object,
   p_transfer_schema_id);
execute v_sql into v_result;
return v_result;
end;
$body$;

drop function if exists norm_gen.generate_types(p_schema_title text);
create or replace function norm_gen.generate_types(
  p_schema_title text,
  p_norm_schema_name text = 'norm_gen')
returns text
language plpgsql as
$body$
declare
v_sql text;
v_result text;
begin
v_sql:=format($sql$
select norm_gen.build_return_type (transfer_schema_id, transfer_schema_root_object, %L)
  from %I.transfer_schema
 where transfer_schema_name=%L
$sql$,
   p_norm_schema_name,
   p_norm_schema_name,
   p_schema_title);
execute v_sql into v_result;
return v_result;
end;
$body$; 

---select norm_gen.generate_types('User account')
  