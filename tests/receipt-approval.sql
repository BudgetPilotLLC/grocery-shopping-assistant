-- Run only on an isolated pilot fixture with the Orlando stores seeded and no prices.
-- Separate test identities exercise the authenticated RPCs without committing data.
begin;
do $test$
declare
 buyer uuid:=gen_random_uuid(); reviewer uuid:=gen_random_uuid();
 bs uuid:=gen_random_uuid(); rs uuid:=gen_random_uuid(); p jsonb; o uuid; decision jsonb;
begin
 insert into auth.users(id,email,email_confirmed_at,is_anonymous) values
 (buyer,buyer::text||'@example.invalid',now(),false),(reviewer,reviewer::text||'@example.invalid',now(),false);
 insert into auth.sessions(id,user_id) values(bs,buyer),(rs,reviewer);
 insert into pc_pricing.reviewers values(reviewer,reviewer::text||'@example.invalid');
 perform set_config('request.jwt.claims',json_build_object('sub',buyer,'session_id',bs)::text,true);
 set local role authenticated;
 p:=jsonb_build_object('day',(now() at time zone 'America/New_York')::date,'store','walmart-4588','source','receipt','product','Receipt test milk','upc','036000291452','cents',312,'size','1','unit','gal');
 begin perform public.community_scan('share',p); raise exception 'missing consent accepted';
 exception when others then if sqlerrm not like 'Check consent%' then raise; end if; end;
 p:=p||'{"consent":true}'::jsonb;
 perform public.community_scan('share',p);
 begin perform public.community_scan('share',p); raise exception 'duplicate accepted';
 exception when others then if sqlerrm not like 'Already reported%' then raise; end if; end;
 if public.community_scan('lookup',p) is distinct from '[]'::jsonb then raise exception 'pending visible';end if;
 reset role;
 select id into strict o from pc_pricing.observations where upc=p->>'upc' and store_key=p->>'store' and product=p->>'product';
 decision:=jsonb_build_object('id',o);
 set local role authenticated;
 begin perform public.community_scan('approve',decision); raise exception 'buyer approved';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims',json_build_object('sub',reviewer,'session_id',rs)::text,true);
 if public.community_scan('setup','{}')->>'admin' is distinct from 'true' then raise exception 'not admin';end if;
 if not (public.community_scan('queue','{}') @> jsonb_build_array(decision)) then raise exception 'not queued';end if;
 perform public.community_scan('approve',decision);
 if public.community_scan('queue','{}') @> jsonb_build_array(decision) or not (public.community_scan('published','{}') @> jsonb_build_array(decision)) then raise exception 'wrong list';end if;
 perform set_config('request.jwt.claims',json_build_object('sub',buyer,'session_id',bs)::text,true);
 if not (public.community_scan('lookup',p) @> '[{"cents":312,"store":"walmart-4588","product":"Receipt test milk","unit":"gal"}]'::jsonb) then raise exception 'lookup failed';end if;
 perform set_config('request.jwt.claims',json_build_object('sub',reviewer,'session_id',rs)::text,true);
 perform public.community_scan('withdraw',decision);
 if public.community_scan('lookup',p) is distinct from '[]'::jsonb then raise exception 'still visible';end if;
 reset role;
end $test$;
rollback;
