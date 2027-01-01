drop function if exists norm_gen.generate_to_db_function(text);
create or replace function norm_gen.generate_to_db_function(
  p_schema_name text,
  p_norm_schema_name text = 'norm_gen')
returns text 
language plpgsql as
$body$
declare 
v_sql text;
v_func text;
begin
select norm_gen.build_to_db (p_schema_name, p_norm_schema_name) into v_sql;
execute v_sql;
v_sql:=format($sql$
select 
ts.norm_schema ||$$.$$ || ts.db_prefix || $$_to_db$$
from   %I.transfer_schema ts
where transfer_schema_name = %L
$sql$,
   p_norm_schema_name,
   p_schema_name);
execute v_sql into v_func;
return v_func;
exception when others then 
return $$ERROR:$$ || coalesce(v_sql, sqlerrm);
end;$body$;


