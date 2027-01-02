drop function if exists norm_gen.ts_all (json);
create or replace function norm_gen.ts_all (
   p_schema json,
   p_norm_schema_name text = 'norm_gen')
returns text
language plpgsql
as
$body$
declare v_transfer_schema_id int;
begin
select norm_gen.save_transfer_schema (p_schema, 'true', p_norm_schema_name) into v_transfer_schema_id;
perform norm_gen.save_schema_object (v_transfer_schema_id, p_norm_schema_name);
perform norm_gen.save_schema_object_key (v_transfer_schema_id, p_norm_schema_name);
perform norm_gen.update_db_type(v_transfer_schema_id, p_norm_schema_name);
--
call norm_gen.refresh_ts_order_by (p_norm_schema_name);
---
return 
   'transfer_schema_id:'|| v_transfer_schema_id ||$$
   $$ ||
   (select coalesce(max(error_msgs), $$ $$) from norm_gen.transfer_schema_xref(v_transfer_schema_id, p_norm_schema_name))
   ;
end;
$body$;
--

