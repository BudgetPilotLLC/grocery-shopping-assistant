begin;
select pc_pricing.stage_receipt(jsonb_build_object('store','publix-405','zip','34761','address','8863 W Colonial Dr','consent',true,'day',(now() at time zone 'America/New_York')::date,'items','[{"product":"Pilot test milk","qty":1,"unit":"gal","count":1,"cents":349,"unconditional":true}]'::jsonb)) staged;
rollback;
