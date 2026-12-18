begin;
do $$
declare
 b jsonb:=jsonb_build_object('store','walmart-4588','zip','32808','address','3101 W Princeton St',
 'day',(now() at time zone 'America/New_York')::date,'consent',true,
 'items','[{"upc":"072486002205","product":"Jiffy corn muffin mix","qty":8.5,"unit":"oz","count":1,"unconditional":true,"cents":79}]'::jsonb);
begin
 if has_function_privilege('authenticated','pc_pricing.stage_receipt(jsonb)','execute')
 or has_function_privilege('anon','pc_pricing.stage_receipt(jsonb)','execute') then raise exception 'privilege leak'; end if;
 if pc_pricing.stage_receipt(b)<>1 then raise exception 'stage failed'; end if;
 if pc_pricing.stage_receipt(b)<>0 then raise exception 'duplicate'; end if;
 if exists(select from public.fl_current_prices where store_key='walmart-4588' and upc='072486002205')
 then raise exception 'publication leak'; end if;
 begin
  perform pc_pricing.stage_receipt(jsonb_set(b,'{items,0,cents}','80'));
  raise exception 'unexpected success';
 exception when raise_exception then if sqlerrm<>'Existing observation needs review' then raise; end if; end;
 begin
  perform pc_pricing.stage_receipt(b-'consent');
  raise exception 'unexpected success';
 exception when raise_exception then if sqlerrm<>'Invalid receipt or consent' then raise; end if; end;
end $$;
rollback;
