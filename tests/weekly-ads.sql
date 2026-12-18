begin;
do $$
declare u uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); p jsonb; d date:=(now() at time zone 'America/New_York')::date; o uuid;
begin
 insert into auth.users(id,email,email_confirmed_at) values(u,u::text||'@example.invalid',now());
 insert into auth.sessions(id,user_id) values(s,u);
 perform set_config('request.jwt.claims',json_build_object('sub',u,'session_id',s)::text,true);

 p:=jsonb_build_array(jsonb_build_object('banner','Walmart','market','US','product','Test item '||u,'pack','8 oz','terms','Check locally','cents',123,'starts',d,'ends',d,'checked',d,'source_url','https://example.org/ad'));
 if pc_pricing.collect_ads(p)<>1 then raise exception 'insert'; end if;
 if pc_pricing.collect_ads(p)<>0 then raise exception 'duplicate'; end if;
 begin perform pc_pricing.collect_ads(jsonb_set(p,'{0,ends}',to_jsonb(d-1))); raise exception 'expired';
 exception when check_violation then null;end;
 select id into strict o from pc_pricing.ad_leads where product='Test item '||u;
 set local role authenticated;
 begin perform public.weekly_ads('list','{}'); raise exception 'leak';
 exception when insufficient_privilege then null;end;
 begin perform pc_pricing.collect_ads(p); raise exception 'write leak';
 exception when insufficient_privilege then null;end;
 reset role;
 insert into pc_pricing.reviewers select u,email from auth.users where id=u;
 set local role authenticated;
 if jsonb_array_length(public.weekly_ads('list','{}'))<1 then raise exception 'list'; end if;
 if public.weekly_ads('dismiss',jsonb_build_object('id',o))<>'true' then raise exception 'dismiss';end if;
 reset role;
end $$;
rollback;
