drop function if exists norm_gen.build_to_db (text);
create or replace function norm_gen.build_to_db (
   p_hierarchy text,
   p_norm_schema_name text = 'norm_gen') returns text
stable language plpgsql as
$body$
declare
v_sql text;
v_result text;
begin
v_sql:=format($sql$
with  recursive
schema_info as (
select 
   max(transfer_schema_id) as schema_id,
   coalesce(max(transfer_schema_name), $$?$$) as schema_name,
   max(transfer_schema_root_object) as root_object,
   max(db_schema) as db_schema,
   max(db_prefix) as db_prefix,
   max(norm_schema) as norm_schema
from   %I.transfer_schema ts
where transfer_schema_name = %L
 ---  $$booking_hierarchy$$
---) select * from schema_info;
),
ts_object as (
select  o1.*, 
   si.db_schema as si_db_schema,
   si.db_prefix as db_prefix,
   si.norm_schema as norm_schema
from %I.transfer_schema_object o1
   join   schema_info si
   on o1.transfer_schema_id = si.schema_id
---) select t_object  from ts_object;
),
ts_object_key as (
select  
  o2.t_object, o2.si_db_schema,  tk.*
from %I.transfer_schema_key tk
join ts_object o2
   on tk.transfer_schema_object_id = o2.transfer_schema_object_id
where tk.t_key_type <> $$object$$
   and tk.db_source_alias is null
---) select   t_object, t_key_name, db_col from ts_object_key;
),
$sql$,
   p_norm_schema_name,
   p_hierarchy,
   p_norm_schema_name,
   p_norm_schema_name) ||
$sql$tree_node as (
select 
1 as level,
schema_name as parent_node,
root_object as node,
   root_object as parent_object,
    root_object as t_object,
    'root' as node_type,
     otr.db_table, 
     coalesce (otr.db_parent_fk_col, otr.db_pk_col) as db_parent_fk_col,
     otr.db_schema, 
     otr.db_pk_col as parent_pk_col,
     otr.db_pk_col,
     otr.si_db_schema,
     s.db_prefix,
     s.norm_schema
from schema_info s
join ts_object otr 
on  otr.t_object = s.root_object
union
select
tn.level + 1 as level,
tn.node as parent_node,
tk.t_key_name as node,
tn.t_object as parent_object,
tk.ref_object as t_object,
tk.t_key_type as node_type,
     o2.db_table, 
     o2.db_parent_fk_col,
     o2.db_schema, 
     tn.db_pk_col as parent_pk_col,
     o2.db_pk_col,
     o2.si_db_schema,
     o2.db_prefix,
     o2.norm_schema
from ts_object_key tk
join ts_object o2 on o2.t_object = tk.ref_object
join tree_node tn on tk.t_object = tn.t_object
where tk.t_key_type in ('array') -- , 'object')
---) select *   from tree_node;
),
object_cols_in as (
select  tn.t_object, 
(select  string_agg (t_key_name, $$,
   $$) as cols
   from (select     tk.t_key_name
   from ts_object_key tk
   where tk.t_object = tn.t_object
       and db_expression = 'N'
   order by key_position) kt
   ) as columns_in
from  ts_object  tn
---) select * from object_cols_in;
),
types_in as (
select 
  t_object,
  (select max(level) from tree_node tr
  where tr.t_object = tn.t_object) as level,
   format($format$drop type if exists %3$s.%4$s_%1$s_record_in cascade;
create type %3$s.%4$s_%1$s_record_in as(
     %2$s,
    cmd text);
   $format$, 
       tn.t_object, ---1
   (select  string_agg (key_type_def, $$,
   $$)
   from (select  
      tk.t_key_name || $$ $$ ||
         case when tk.t_key_type = $$array$$ then 
              tn.norm_schema ||$dot$.$dot$ ||
              tn.db_prefix || $$_$$ ||
              tk.ref_object || $$_record_in  [ ]$$
         else coalesce(tk.db_type_calc, tk.db_type)
         end
    as key_type_def
   from ts_object_key tk
   where tk.t_object = tn.t_object
      and tk.db_expression = 'N'
   order by key_position) kt
   ),  ---2
   tn.norm_schema, --3
   tn.db_prefix --- 4
  ) as type_in_def
from ts_object  tn
where tn.t_object in (select t_object from tree_node)
order by level desc, t_object
---) select * from types_in;
),

in_type_def as (
select string_agg(type_in_def, $$
$$)  as in_types
from types_in
---) select  in_types from in_type_def;
),
w_array_type as (
select string_agg(
format ($format$
drop type if exists %2$s.%4$s_%3$s_rec_in_array cascade;
create type %2$s.%4$s_%3$s_rec_in_array as(
    %3$s %2$s.%4$s_%1$s_record_in [] ); $format$,
    t_object, ---1
    norm_schema, ---2
    node, ---3
    db_prefix ---4
    ), $$
$$)  arr_types
from tree_node
---) select * from w_array_type;
),
wp_array_type as (
select string_agg(
format ($format$
drop type if exists %2$s.%6$s_%1$s_rec_in_array_pnt cascade;
create type %2$s.%6$s_%1$s_rec_in_array_pnt as(
    %3$s  %4$s,
    %1$s %2$s.%6$s_%5$s_record_in [] ); $format$,
    tn.node, ---1
    tn.norm_schema, ---2
    tn.parent_pk_col, ---3
    coalesce(tk.db_type_calc, tk.db_type), ---4
    tn.t_object, ---5
    tn.db_prefix  ---6
    ), $$
$$)  arr_types
from tree_node tn
join ts_object_key tk
on tk.t_object = tn.parent_object 
   and tk.db_col = tn.parent_pk_col
---) select * from wp_array_type;
),
func_parse as (
select  format( $prefix$
drop  function if exists %3$s.%4$s_parse;
create or replace function %3$s.%4$s_parse (
   p_in json) returns %3$s.%4$s_%2$s_record_in[]
  language sql
  as
  $funcbody$
 select array_agg(row(
    %5$s,  ---root columns
    cmd
    )::%3$s.%4$s_%2$s_record_in)  as parsed_input
   from  json_populate_recordset (NULL::%3$s.%4$s_%2$s_record_in, p_in);
  $funcbody$;
$prefix$, 
     si.schema_name,  ---1
     si.root_object,  ---2
     si.norm_schema,    ---3. 
     si.db_prefix,  ---4
     (select  string_agg (key_def, $$,
   $$)
   from (select  
      tk.t_key_name as key_def
   from ts_object_key tk
   where tk.t_object = si.root_object
       and tk.db_expression = 'N'
   order by key_position) kt
   )  ---5
      ) func_def
 from schema_info si
---) select * from func_parse;
),
func_h_delete_drop as (
select string_agg(del_cte_d, $$ $$) as func_def
from (select   format($format$
drop  function  if exists %1$s.%2$s_%3$s_delete;
   $format$,
     tn.norm_schema,    ---1
     tn.db_prefix, ---2
     tn.node ---2
   ) del_cte_d
from tree_node tn
order by level asc, t_object) dcte 
---) select * from func_h_delete_drop;
),
func_h_delete as (
select string_agg(del_cte, $$ $$) as func_def
from (select   format($format$
create or replace function %1$s.%10$s_%2$s_delete (
   ids_in %3$s[]) returns %3$s[]
RETURNS NULL ON NULL INPUT
  language plpgsql
  as
$funcbody$
declare
v_ret  %3$s[];
begin
-----TRACING ---
raise debug $rs$ Entering %10$s_%2$s_delete %% $rs$,
   jsonb_pretty(to_jsonb(ids_in));
---    invoke h_delete for all child nodes
%4$s
---   actual delete statement for current node
with del_stmt as(
   delete from %5$s.%6$s
   where  %7$s in 
      (select i  from unnest(ids_in) a(i))
   returning %9$s as p_id)
select array_agg(p_id) into v_ret from del_stmt;
 return v_ret;
 end;
$funcbody$;
 $format$,
     tn.norm_schema,    ---1
     tn.node, ---2
   (select     tk.db_type_calc
   from ts_object_key tk
   where tk.t_object = tn.t_object
   and db_col = tn.db_pk_col
   ), ---3 -- parameter type
   (select string_agg(ch_del, $$ $$) from (
      select format ($chfmt$
  perform %1$s.%7$s_%2$s_delete (
      (select array_agg(%3$s) from %4$s.%5$s  where %6$s in (
      select i from unnest(ids_in) a(i)))
       );
      $chfmt$,
      ch.norm_schema, ---ch-1
      ch.node,    ---ch-2
      ch.db_pk_col, ---ch 3
      ch.db_schema, ---ch 4
      ch.db_table, ---ch 5
      ch.db_parent_fk_col, ---ch 6
      ch.db_prefix --ch 7
      ) as ch_del
    from tree_node ch where  ch.parent_node = tn.node) sch
   ), ---4
   tn.db_schema, ---5
   tn.db_table, ---6
   tn.db_pk_col, ---7
      (select tk.t_key_name
   from ts_object_key tk
   where tk.t_object = tn.t_object
   and tn.db_pk_col = tk.db_col), ---8
   tn.db_parent_fk_col, ---9
   tn.db_prefix --- 10
   ) del_cte
from tree_node tn
order by level desc, t_object) dcte 
---) select * from func_h_delete;
),
insertable_columns as (
select
  tk.t_object,
  string_agg(tk.db_col, $$,
      $$) as db_cols,
  string_agg(tk.t_key_name, $$,
      $$) as key_names
from ts_object_key tk
    join ts_object tso on tso.t_object = tk.t_object
   where    tk.db_col <> tso.db_pk_col
   and tk.db_expression = 'N'
   and tso.t_object in (select t_object from tree_node)
   and tk.t_key_type not in ($$array$$, $$object$$)
group by tk. t_object
---) select * from insertable_columns;
) ,
func_h_insert_drop as (
select string_agg(ins_d, $$ $$) as func_ins_d
from (select   format($format$
drop function if exists %1$s.%2$s_%3$s_insert;
   $format$,
     tn.norm_schema,    ---1
     tn.db_prefix, ---2 
     tn.node) ---3
     as ins_d
from tree_node tn
order by level asc, t_object) inse 
---) select * from func_h_insert_drop;
),
insert_child_nodes as (
  select  pnode,
     string_agg(ch_ins, $$ $$) as ch_ins
 from (
      select tn.node as pnode,
      format ($chfmt$
  perform %1$s.%2$s_insert (
     %1$s.%2$s_insert_param(v_ret, rows_in)
  /*
       ---build parameter ---
       (select  array_agg(ch_objects) from (
        select 
         row(  p, a. %2$s)::%1$s.%2$s_rec_in_array_pnt
            as ch_objects    
       from r
       unnest (v_ret,  rows_in )  r_in(p,a)
       where r_in.a.%2$s is not  null ) subq
       ) --- parameter
       */
       ); --- perform 
      $chfmt$,
      tn.norm_schema, ---ch-1
      tn.db_prefix || $$_$$ || ch.node,    ---ch-2
      ch.db_pk_col, ---ch 3
      ch.db_schema, ---ch 4
      ch.db_table, ---ch 5
      ch.db_parent_fk_col, ---ch 6
      tn.db_pk_col ---ch 7
      ) as ch_ins
    from  tree_node tn
    join tree_node ch 
    on  ch.parent_node = tn.node
   ) ch
group by pnode
---)select * from insert_child_nodes;
),
func_insert_ch_parameter as (
select tn.node as pnode,ch.node as cnode,
      format ($chfmt$
create or replace function %1$s.%7$s_%2$s_insert_param (
   pnt_in  %5$s[ ],
   rows_in %1$s.%7$s_%3$s_rec_in_array_pnt[]) 
   returns  %1$s.%7$s_%2$s_rec_in_array_pnt[]
  language plpgsql
  as
$funcbody$
declare
r_in  %1$s.%7$s_%3$s_rec_in_array_pnt;
v_rin  %1$s.%7$s_%3$s_rec_in_array_pnt;
v_ch  %1$s.%7$s_%6$s_record_in;
v_ch_a  %1$s.%7$s_%6$s_record_in [ ];
v_sub %1$s.%7$s_%2$s_rec_in_array_pnt[];
pfk  int;
begin
pfk := array_lower(pnt_in, 1);
v_sub:= array[]::%1$s.%7$s_%2$s_rec_in_array_pnt[];
if array_lower(rows_in, 1) is null 
then return v_sub; 
   end if;
for i in array_lower(rows_in,1)..array_upper(rows_in,1)
loop
   r_in= rows_in[i];
   V_ch_a:=r_in.%3s;
   for j in array_lower(v_ch_a,1)..array_upper(v_ch_a,1)
   loop
      v_ch:= v_ch_a[j];
      if  v_ch.%2$s  is not null then
           v_sub:=array_append(v_sub, 
                row(pnt_in[pfk],v_ch.%2$s)::%1$s.%7$s_%2$s_rec_in_array_pnt
                );
            end if;    
        pfk := pfk + 1;
        end loop;
   end loop;
return v_sub;
end;
$funcbody$;
$chfmt$,
    tn.norm_schema, ---ch-1
   ch.node,    ---ch-2
   ch.parent_node, ---ch 3
    tn.db_pk_col, ---ch 4
   (select     tk.db_type_calc
   from ts_object_key tk
   where tk.t_object = tn.t_object
   and db_col = tn.db_pk_col
   ), ---5.  pk_type
   tn.t_object, ---6
   tn.db_prefix  ---7
      ) as ch_ins
    from  tree_node tn
    join tree_node ch 
    on  ch.parent_node = tn.node
---)select * from func_insert_ch_parameter;
),
func_insert_ch_parameter_all as (
select 
   coalesce (
   string_agg(ch_ins, $$
$$), $$/* insert_parameter is not needed */
$$) as func_def
from func_insert_ch_parameter
---)select * from func_insert_ch_parameter_all;
),

func_h_insert as (
select string_agg(ins_f, $$ $$) as func_def
from (select   format($format$
create or replace function %1$s.%13$s_%2$s_insert (
   rows_in %1$s.%13$s_%2$s_rec_in_array_pnt[]) 
   returns %3$s[]
RETURNS NULL ON NULL INPUT
  language plpgsql
  as
$funcbody$
declare
v_ret %3$s[ ];
begin
-----TRACING ---
raise debug $rs$ Entering %1$s.%13$s_%2$s_insert %% $rs$,
   jsonb_pretty(to_jsonb(rows_in));
--- insert stmt for current node
with
insert_stmt as (
insert into %5$s.%6$s (
    %7$s  --- tn.db_parent_fk_col,
   %8$s)  --- insertable columns
(select  
  %9$s  ---value for PK, if level > 1
%10$s    --- insertable_keys
from  unnest(rows_in) r_in(p, a),
        unnest (r_in.a) r)
 returning %11$s)
select array_agg(  %11$s)  into v_ret
from  insert_stmt;
---    invoke h_insert for all child nodes
%4$s
   return v_ret;
   end;
   $funcbody$;
   $format$,
     tn.norm_schema,    ---1
     tn.node, ---2
   (select     tk.db_type_calc
   from ts_object_key tk
   where tk.t_object = tn.t_object
   and db_col = tn.db_pk_col
   ), ---3.  pk_type
   (select ch_ins from insert_child_nodes
   where pnode = tn.node), ---4 --- all child nodes
   tn.db_schema, ---5
   tn.db_table, ---6
   case when tn.level=1 then $$ $$
  else tn.db_parent_fk_col ||$$,$$ 
  end, ---7
  (select db_cols
  from insertable_columns ic
  where ic.t_object = tn.t_object), ---8
(case when level > 1 then $$r_in.p,$$
  else $$ $$ end), ---9
(select key_names
  from insertable_columns ic
  where ic.t_object = tn.t_object), ---10
  tn.db_pk_col, ---11
  tn.db_parent_fk_col, ---12
  tn.db_prefix ---13
   ) ins_f
from tree_node tn
order by level desc, t_object) inse 
---) select * from func_h_insert;
),
func_h_update_drop as (
select string_agg(upd_d, $$ $$) as func_upd_d
from (select   format($format$
drop function if exists %1$s.%3$s_%2$s_update;
   $format$,
     tn.norm_schema,    ---1
     tn.node, ---2
     tn.db_prefix) ---3
     as upd_d
from tree_node tn
order by level asc, t_object) inse 
---) select * from func_h_update_drop;
),
update_child_nodes as (
  select  pnode,
     string_agg(ch_upd, $$ $$) as ch_upd
 from (
      select tn.node as pnode,
      format ($chfmt$  perform %1$s.%5$s_%2$s_update (
       (select  array_agg(ch_objects) from (
        select 
         row(  ch_in.%3$s , ch_in. %2$s)::%1$s.%5$s_%2$s_rec_in_array_pnt
            as ch_objects  
       from     unnest ( rows_in) rf,
           unnest (rf.%4$s) ch_in
       --- skip new parents: their children were already inserted
       --- by the parent's insert function
       where ch_in.%3$s is not null ) flat
       ) --- parameter
       ); --- perform 
      $chfmt$,
      tn.norm_schema, ---ch-1
      ch.node,    ---ch-2
      (select tk.t_key_name
   from ts_object_key tk
   where tk.t_object = tn.t_object
   and tn.db_pk_col = tk.db_col), --3
   ch.parent_node, ---4
   tn.db_prefix  --- 5
      ) as ch_upd
from  tree_node tn
    join tree_node ch 
    on  ch.parent_node = tn.node
   ) ch
group by pnode
---)select * from update_child_nodes;
),
update_stmt as (
select   tn.node,
   format($format$ with
   update_stmt as (
   update %7$s.%2$s as a set
        %6$s 
   from unnest (rows_in)  ri,
        unnest (ri.%1$s) i
   where  a.%3$s = i.%4$s
   returning a.%5$s as p_id,  a.%3$s as pk)
   select array_agg(p_id) into v_upd
    from  update_stmt;
   $format$,
   tn.node, ---1
   tn.db_table, ---2
   tn.db_pk_col, ---3
   (select tk.t_key_name
   from ts_object_key tk
   where tk.t_object = tn.t_object
   and tn.db_pk_col = tk.db_col), ---4
   tn.db_parent_fk_col, ---5
   (select  string_agg(
      format($f$ %1$s = coalesce(i.%2$s, a.%1$s)$f$,
      tk.db_col,tk.t_key_name),$$,
      $$) 
   from ts_object_key tk
   where tk.t_object = tn.t_object
   and tk.db_col not in (tn.db_pk_col, tn.db_parent_fk_col)
   and tk.db_expression = 'N'
   and tk.t_key_type not in ($$array$$,$$object$$)
   ), ---6
   tn.db_schema ---7
   ) upd_cte
from tree_node tn
---) select * from update_stmt;
),
func_h_update as (
select string_agg(upd_f, $$ $$) as func_def
from (select   format($format$
create or replace function %1$s.%9$s_%2$s_update (
   rows_in %1$s.%9$s_%2$s_rec_in_array_pnt[]) 
   returns %3$s[]
RETURNS NULL ON NULL INPUT
  language plpgsql
  as
$funcbody$
declare
v_ret %3$s[ ];
v_ins %3$s[ ];
v_del %3$s[ ];
v_upd %3$s[ ];
begin
raise debug $rs$ Entering %1$s.%9$s_%2$s_update %% $rs$,
   jsonb_pretty(to_jsonb(rows_in));
--- invoke insert for current level
select  %1$s.%9$s_%2$s_insert(
(select  array_agg(pnt_a) from (
select   row(p, array_agg(row(
   %7$s, 
   NULL --- cmd
   )::%1$s.%9$s_%8$s_record_in))::%1$s.%9$s_%2$s_rec_in_array_pnt   as pnt_a
from unnest (rows_in) r_in(p,%2$s), unnest (r_in.%2$s) o_in
where %6$s is null
group by p) p_ins)
) into v_ins;
--- update stmt for current node
%5$s
%4$s
---  invoke delete for current level
select  %1$s.%9$s_%2$s_delete (
(select array_agg(o_in.%6$s) 
from unnest (rows_in) r_in, unnest (r_in.%2$s) o_in
where lower(o_in.cmd)=$$delete$$)
 ) into v_del;
 select array_agg(id) into v_ret from (
 select distinct id from unnest(v_upd || v_ins || v_del) r(id)) d; ---  %3$s
   return v_ret;
   end;
   $funcbody$;
   $format$,
     tn.norm_schema, ---1
     tn.node, ---2
   (select     tk.db_type_calc
   from ts_object_key tk
   where tk.t_object = tn.t_object
   and db_col = tn.db_pk_col
   ), ---3.  pk_type
   (select ch_upd from update_child_nodes
   where pnode = tn.node), ---4 --- all child nodes
   (select upd_cte from update_stmt
   where node = tn.node), ---5 --- update current level
      (select tk.t_key_name
   from ts_object_key tk
   where tk.t_object = tn.t_object
   and tn.db_pk_col = tk.db_col), ---6 --- PK key
(select  
   string_agg(t_key_name, $$,
   $$) as key_names
   from (select  
      tk.t_key_name
   from ts_object_key tk
   where tk.t_object = tn.t_object
      and tk.db_expression = 'N'
   order by key_position) kt), ---7  --- list of keys
   tn.t_object, ---8
   tn.db_prefix  --- 9
   ) upd_f
from tree_node tn
order by level desc, t_object) upde 
---) select * from func_h_update;
),
func_to_db_drop as (
select format($format$
drop function if exists %3$s.%2$s_to_db;
$format$,
     si.schema_name,  ---1
     si.db_prefix,  ---2
     si.norm_schema,    ---3. 
     si.db_prefix  ---4
) as to_db_d
from schema_info si
---) select * from func_to_db_drop;
),
func_to_db as (
select format($format$
create or replace function %3$s.%2$s_to_db (
   p_in json) returns %5$s[]
  language sql
  as
$funcbod$
select %3$s.%2$s_%4$s_update(
   ----  have  to combine with fake  parent ID
array[ row( NULL::%5$s,
   (%3$s.%2$s_parse(p_in)::%3$s.%2$s_%4$s_record_in[]))
   ]::%3$s.%2$s_%4$s_rec_in_array_pnt[]
   );
$funcbod$;
$format$,
     si.schema_name,  ---1
     si.db_prefix,  ---2
     si.norm_schema,    ---3. 
     si.root_object,  ---4
   (select     tk.db_type_calc
   from ts_object_key tk
   where tk.t_object = si.root_object
   and db_col = (
      select db_pk_col from ts_object tso
      where tso.t_object = tk.t_object)
   ) ---5
      ) func_def
from schema_info si
---) select * from func_to_db;
),
last_cte as (select $$;$$)
$sql$ ||
format($sql$
select  case 
when schema_name = $$?$$ 
then $$INVALID PARAMETER $$ || %L || $$: schema does not exist$$
else $$/* Generating to_db for $$ || %L || $$*/
$$  ||
(select coalesce(to_db_d, $$/* Missing drop to_db */
$$)    from func_to_db_drop)  ||
(select coalesce(func_upd_d, $$/* Missing drop update */
$$) from func_h_update_drop) ||
(select coalesce(func_ins_d, $$/* Missing drop insert */
$$)  from func_h_insert_drop) ||
(select coalesce(func_def, $$/* Missing drop delete */
$$)  from func_h_delete_drop) ||
 (select coalesce(in_types, $$/* Missing in types */
 $$)  from in_type_def) ||
 (select coalesce(arr_types, $$/* Missing array types */
 $$)  from w_array_type) ||
 (select coalesce(arr_types, $$/* Missing W types */
 $$)  from wp_array_type) ||
(select coalesce(func_def, $$/* Missing parse function */
$$) from func_parse) ||
(select coalesce(func_def, $$/* Missing delete functions */
$$) from func_h_delete) ||
(select coalesce(func_def, $$/* Missing insert parameter */
$$) from func_insert_ch_parameter_all) ||
(select coalesce(func_def, $$/* Missing insert function */
$$) from func_h_insert) ||
(select coalesce(func_def, $$/* Missing update function */
$$) from func_h_update) ||
(select coalesce(func_def, $$/* Missing to_db function */
$$) from func_to_db) ||
(select $$/* The end */$$)
end
from schema_info
$sql$,
   p_hierarchy,
   p_hierarchy);
execute v_sql into v_result;
return v_result;
end;
$body$;

