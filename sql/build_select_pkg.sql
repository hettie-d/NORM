drop function if exists norm_gen.build_from_clause;
create or replace function norm_gen.build_from_clause (
p_schema text, p_table text, p_alias text, p_link norm_gen.t_d_link[ ], p_expression text default  'N'
) returns text
language SQL as
$bbody$
select
format (
 $$  
from  %s%s  %s $$, 
case when p_expression = 'Y' then ' 'else  p_schema || '.' end,
p_table, 
p_alias) ||
---- embedded ----
(select  coalesce( string_agg(  
  format ($$
   join %s%s %s on  %s.%s = %s.%s $$,  
   al.db_schema || '.',
   al.db_table,  
   al.alias,  
   al.alias, 
   al.pk_col,   
   p_alias,  
   al.fk_col),
    $$  $$),$$ $$)
   from unnest(p_link) al
   )
   as from_clause;
$bbody$ ;

drop function if exists norm_gen.build_where_clause;
create or replace function norm_gen.build_where_clause (
   P_parent_alias text, 
   p_parent_key text, 
   p_alias text, 
   p_key text) returns text
   language SQL as 
$body$
select format($$
where  %s.%s = %s.%s
$$,
p_parent_alias, 
p_parent_key, 
 p_alias, p_key );
$body$;

drop function if exists norm_gen.get_order_clause (int);
create or replace function norm_gen.get_order_clause (
p_key int, 
p_norm_schema_name text = 'norm_gen') returns text
language plpgsql as
$body$
declare 
v_sql text;
v_order_clause text;
begin
v_sql:=format($sql$
select  coalesce(
   ' order by ' || db_order,
   '') as order_clause
from %I.transfer_schema_key k
   left join %I.transfer_schema_order_by b
   on k.transfer_schema_key_id = b.transfer_schema_key_id
where 
    k. transfer_schema_key_id = %L 
   and  k.t_key_type = 'array'
$sql$,
   p_norm_schema_name,
   p_norm_schema_name,
   p_key);
execute v_sql into v_order_clause;
return v_order_clause;
end;
$body$;

drop function if exists norm_gen.build_nested_row;
create or replace function norm_gen.build_nested_row (
p_schema_id int,   p_object_id int, p_row_type text, 
p_alias text, p_db_key text, p_key_id int = 0,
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
   $$ /* Entering $$||  %L || $$ */
    row($$ ||
(select  string_agg(
   (case 
   when t_key_type = $$array$$ then 
     $aagg$   (
          select array_agg( $aagg$ 
   || (
   select
      norm_gen.build_nested_row(
           %L, r.transfer_schema_object_id, 
          r.db_record_type, k.t_key_name, r.db_pk_col, transfer_schema_key_id,
          %L) 
          || 
          norm_gen.build_from_clause (r.db_schema,r.db_table, k.t_key_name, r.link, r.db_expression) ||
   norm_gen.build_where_clause(
       %L, %L,  k.t_key_name, 
           r.db_parent_fk_col)  
   from %I.transfer_schema_object r
   where r.t_object = k.ref_object
     and r.transfer_schema_id = %L) 
||$$)  /* close subquery */
$$
when t_key_type = $$object$$ then 
$$(  
select  ( $$ || (
select norm_gen.build_nested_row(
   %L, r.transfer_schema_object_id, 
       r.db_record_type, k.t_key_name, r.db_pk_col,
       p_norm_schema_name=>%L) || 
norm_gen.build_from_clause (
r.db_schema, r.db_table, k.t_key_name, r.link, r.db_expression) ||
norm_gen.build_where_clause(
    %L, 
    k.db_col,  
    k.t_key_name, 
    k.fk_col)  
from %I.transfer_schema_object r
where r.t_object = k.ref_object
   and r.transfer_schema_id = %L) ||
   $prnt$)
$prnt$
else  
   (case when k.db_expression = 'Y' then  $empty$ $empty$ 
    else  coalesce(k.db_source_alias,%L, k.db_table) ||$dot$.$dot$
     end) ||
k.db_col
end),  /* array, object, or scalar */
$comma$  ,
    $comma$)
from (
select * from %I.transfer_schema_key 
where transfer_schema_object_id = %L
order by  key_position) k
)
|| $$)::$$  || 
(select
 norm_schema ||  $dot$.$dot$ || db_prefix || $$_$$ || %L ||
 coalesce(norm_gen.get_order_clause(%L, %L),'') ||
   $$) /* closing array_agg */  $$ || %L ||$$_row  $$
from %I.transfer_schema
where transfer_schema_id = %L)
        as nested_object
$sql$,
   p_row_type,
   p_schema_id,
   p_norm_schema_name,
   p_alias,
   p_db_key,
   p_norm_schema_name,
   p_schema_id,
   p_schema_id,
   p_norm_schema_name,
   p_alias,
   p_norm_schema_name,
   p_schema_id,
   p_alias,
   p_norm_schema_name,
   p_object_id,
   p_row_type,
   p_key_id,
   p_norm_schema_name,
   p_alias,
   p_norm_schema_name,
   p_schema_id);
execute v_sql into v_result;
return v_result;
end;
$body$;

drop function if exists norm_gen.nested_root;
drop function if exists norm_gen.build_nested_select_clause;

create or replace function norm_gen.build_nested_select_clause(
   p_hierarchy text, 
   p_agg text =$$array_agg$$, p_top_alias text =$$top$$,
   p_norm_schema_name text = 'norm_gen') returns text
   language plpgsql as
$body$
declare
v_sql text;
v_result text;
begin
v_sql:=format($sql$
select 
   $$ /* selecting $$ || %L ||$$ $$ || transfer_schema_root_object || $$ */
 select  $$ || %L ||  
       $$( 
   $$ 
   ||  norm_gen.build_nested_row(s.transfer_schema_id,  tso.transfer_schema_object_id, tso.db_record_type, 
   %L,  
   tso.db_pk_col, p_norm_schema_name=>%L)
   || norm_gen.build_from_clause(
   tso.db_schema,tso.db_table,
   %L, 
   tso.link)
   from %I.transfer_schema s
   join %I.transfer_schema_object tso
       on tso.transfer_schema_id = s.transfer_schema_id
       and tso.t_object = s.transfer_schema_root_object
   where s.transfer_schema_name = %L
$sql$,
   p_hierarchy,
   p_agg,
   p_top_alias,
   p_norm_schema_name,
   p_top_alias,
   p_norm_schema_name,
   p_norm_schema_name,
   p_hierarchy);
execute v_sql into v_result;
return v_result;
end;
$body$;
   
create or replace function norm_gen.nested_root(
   p_hierarchy text,
   p_norm_schema_name text = 'norm_gen') returns text
   language SQL 
begin atomic;
select norm_gen.build_nested_select_clause(p_hierarchy, ' ',
   p_norm_schema_name=>p_norm_schema_name);
end;
