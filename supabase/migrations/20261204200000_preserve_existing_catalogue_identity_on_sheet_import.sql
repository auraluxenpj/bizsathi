-- Auraluxe import mode: update only SKUs that already exist in BizSathi.
-- Unmatched sheet SKUs are reported and skipped; they are never inserted.
create or replace function public.import_catalogue_branch_stock_matching_only(
  _business_id uuid,
  _branch_id uuid,
  _rows jsonb,
  _sync_stock boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_matching_rows jsonb;
  v_result jsonb;
  v_skipped integer;
begin
  if not public.has_business_role(_business_id,'admin') then
    raise exception 'Administrator access required';
  end if;
  if not public.has_permission(_business_id,'features.import') then
    raise exception 'CSV import permission required';
  end if;
  if not public.can_access_branch(_business_id,_branch_id)
     or not exists (
       select 1 from public.branches
       where business_id=_business_id and id=_branch_id and is_active
     ) then
    raise exception 'You do not have access to the selected active branch';
  end if;
  if jsonb_typeof(_rows) is distinct from 'array'
     or jsonb_array_length(_rows) not between 1 and 5000 then
    raise exception 'Expected 1 to 5000 rows';
  end if;

  select coalesce(jsonb_agg(
    e.value || jsonb_build_object(
      'product_name', case
        when coalesce((e.value->>'product_name_supplied')::boolean,true)
          then coalesce(nullif(btrim(e.value->>'product_name'),''),p.name)
        else p.name end,
      'variant_name', case
        when coalesce((e.value->>'variant_name_supplied')::boolean,true)
          then coalesce(nullif(btrim(e.value->>'variant_name'),''),pv.name)
        else pv.name end,
      'sizes', case
        when nullif(btrim(e.value->>'sizes'),'') is not null then e.value->>'sizes'
        else coalesce(array_to_string(p.catalogue_sizes,', '),'') end
    ) order by e.ordinality
  ),'[]'::jsonb)
    into v_matching_rows
  from jsonb_array_elements(_rows) with ordinality as e(value,ordinality)
  join public.product_variants pv
    on pv.business_id=_business_id
   and lower(btrim(pv.sku))=lower(btrim(e.value->>'sku'))
  join public.products p
    on p.business_id=_business_id and p.id=pv.product_id;

  v_skipped := jsonb_array_length(_rows)-jsonb_array_length(v_matching_rows);

  if jsonb_array_length(v_matching_rows)=0 then
    return jsonb_build_object(
      'inserted',0,
      'updated',0,
      'skipped_unmatched',v_skipped,
      'stock_adjusted',0,
      'stock_units_added',0,
      'stock_units_removed',0,
      'stock_synced',_sync_stock,
      'branch_id',_branch_id
    );
  end if;

  v_result := public.import_catalogue_branch_stock(
    _business_id,_branch_id,v_matching_rows,_sync_stock
  );
  return v_result || jsonb_build_object('skipped_unmatched',v_skipped);
end
$function$;

revoke all on function public.import_catalogue_branch_stock_matching_only(uuid,uuid,jsonb,boolean) from public;
grant execute on function public.import_catalogue_branch_stock_matching_only(uuid,uuid,jsonb,boolean) to authenticated;
comment on function public.import_catalogue_branch_stock_matching_only(uuid,uuid,jsonb,boolean)
  is 'Imports only existing SKU matches for Auraluxe; unmatched SKUs are skipped and reported.';
