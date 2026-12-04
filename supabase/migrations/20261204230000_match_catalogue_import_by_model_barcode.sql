-- Match existing catalogue variants by exact SKU first, then by a unique model_code + barcode pair.
-- Fallback matches are rewritten to the stored SKU only in the internal payload passed to the
-- existing importer; the stored SKU is never changed and no product/variant is inserted.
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
  if exists (
    select 1
    from jsonb_array_elements(_rows) e
    group by lower(btrim(e.value->>'sku'))
    having count(*) > 1
  ) then
    raise exception 'SKU must appear once per import';
  end if;

  -- Resolve each row without fuzzy/name-only matching. A fallback requires both identifiers
  -- and exactly one existing variant with that pair in this business.
  with source_rows as (
    select value, ordinality
    from jsonb_array_elements(_rows) with ordinality
  ),
  candidates as (
    select
      e.value,
      e.ordinality,
      exact_match.match_count as exact_count,
      exact_match.variant_id as exact_variant_id,
      fallback_match.match_count as fallback_count,
      fallback_match.variant_id as fallback_variant_id
    from source_rows e
    cross join lateral (
      select
        count(*)::integer as match_count,
        (array_agg(pv.id))[1] as variant_id
      from public.product_variants pv
      where pv.business_id = _business_id
        and lower(btrim(pv.sku)) = lower(btrim(e.value->>'sku'))
    ) exact_match
    cross join lateral (
      select
        count(*)::integer as match_count,
        (array_agg(pv.id))[1] as variant_id
      from public.product_variants pv
      where exact_match.match_count = 0
        and nullif(btrim(e.value->>'model_code'),'') is not null
        and nullif(btrim(e.value->>'barcode'),'') is not null
        and pv.business_id = _business_id
        and lower(btrim(pv.model_code)) = lower(btrim(e.value->>'model_code'))
        and regexp_replace(coalesce(btrim(pv.barcode),''), '\\s+', '', 'g')
            = regexp_replace(btrim(e.value->>'barcode'), '\\s+', '', 'g')
    ) fallback_match
  ),
  resolved as (
    select
      value,
      ordinality,
      case
        when exact_count = 1 then exact_variant_id
        when exact_count = 0 and fallback_count = 1 then fallback_variant_id
        else null
      end as target_variant_id
    from candidates
  ),
  unique_targets as (
    select
      r.*,
      count(*) over (partition by r.target_variant_id) as target_use_count
    from resolved r
    where r.target_variant_id is not null
  )
  select coalesce(jsonb_agg(
    u.value || jsonb_build_object(
      -- Keep the canonical stored SKU even when the sheet SKU has changed.
      'sku', pv.sku,
      'product_name', case
        when coalesce((u.value->>'product_name_supplied')::boolean,true)
          then coalesce(nullif(btrim(u.value->>'product_name'),''),p.name)
        else p.name end,
      'variant_name', case
        when coalesce((u.value->>'variant_name_supplied')::boolean,true)
          then coalesce(nullif(btrim(u.value->>'variant_name'),''),pv.name)
        else pv.name end,
      'category', coalesce(nullif(btrim(u.value->>'category'),''),p.category,''),
      'model_code', coalesce(nullif(btrim(u.value->>'model_code'),''),pv.model_code),
      'barcode', coalesce(nullif(btrim(u.value->>'barcode'),''),pv.barcode),
      'sizes', case
        when nullif(btrim(u.value->>'sizes'),'') is not null then u.value->>'sizes'
        else coalesce(array_to_string(p.catalogue_sizes,', '),'') end
    ) order by u.ordinality
  ),'[]'::jsonb)
  into v_matching_rows
  from unique_targets u
  join public.product_variants pv
    on pv.business_id=_business_id and pv.id=u.target_variant_id
  join public.products p
    on p.business_id=_business_id and p.id=pv.product_id
  where u.target_use_count = 1;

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

revoke all on function public.import_catalogue_branch_stock_matching_only(uuid,uuid,jsonb,boolean) from public, anon;
grant execute on function public.import_catalogue_branch_stock_matching_only(uuid,uuid,jsonb,boolean) to authenticated;
comment on function public.import_catalogue_branch_stock_matching_only(uuid,uuid,jsonb,boolean)
  is 'Updates only uniquely matched existing variants: exact SKU first, then unique model_code plus barcode; never inserts or changes stored SKUs.';
