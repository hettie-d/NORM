drop function if exists norm_gen.create_generated_types(text);
create or replace function norm_gen.create_generated_types(
  p_schema_name text,
  p_norm_schema_name text = 'norm_gen') returns text 
language plpgsql as
$body$
declare
begin
execute norm_gen.generate_types(p_schema_name, p_norm_schema_name);
return  p_schema_name;
end;$body$;
