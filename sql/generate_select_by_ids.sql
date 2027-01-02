drop function if exists norm_gen.generate_select_by_id(text);
create or replace function norm_gen.generate_select_by_id(
  p_schema_name text,
  p_norm_schema_name text = 'norm_gen') returns text 
language plpgsql as
$body$
declare
v_func text;
v_name text;
v_sql text;
begin
v_sql:=$sql$
select 
format( $fmt$create or replace function %1$s.%2$s_select_by_ids (
   p_ids %3$s [] ) returns  %1$s.%2$s_%4$s []
  language 'plpgsql'
as $BODY$
declare
v_result  %1$s.%2$s_%4$s [];
v_sql text;
begin
v_sql:= %5$s || $where$
where %6$s = any($1) $where$;
execute v_sql into v_result using p_ids;
return  v_result;
end; $BODY$;  
$fmt$,
$sql$ ||
format($sql$
s.norm_schema, --1
s.db_prefix,  --2
k.db_type_calc,  ---3
o.db_record_type,  ---4
quote_literal(norm_gen.build_nested_select_clause(s.transfer_schema_name,
   p_norm_schema_name=>%L)),  --- 5
k.db_col  -- 6
),
s.norm_schema ||$$.$$ || s.db_prefix || $$_select_by_ids$$
from %I.transfer_schema s
join %I.transfer_schema_object o
on o.transfer_schema_id=s.transfer_schema_id
and o.t_object = s.transfer_schema_root_object
join %I.transfer_schema_key k
on k.transfer_schema_object_id=o.transfer_schema_object_id
and o.db_pk_col= k.db_col
where s.transfer_schema_name=%L
$sql$,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_norm_schema_name,
   p_schema_name);
execute v_sql into v_func, v_name;
execute v_func;
return  v_func;   ----v_name;
exception when others then 
return $$ERROR:$$ || coalesce(v_func, $$Invalid schema name: $$|| p_schema_name);
end;$body$;
