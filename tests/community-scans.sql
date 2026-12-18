-- Use an isolated pilot fixture with no observations.
begin;
do $$
declare u uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); p jsonb; o uuid;
begin
 insert into auth.users(id,email,email_confirmed_at) values(u,u::text||'@example.invalid',now());
 insert into auth.sessions(id,user_id) values(s,u);
 perform set_config('request.jwt.claims',json_build_object('sub',u,'session_id',s)::text,true);
 set local role authenticated;
 p:=jsonb_build_object('day',(now() at time zone 'America/New_York')::date,'store','publix-1721','source','receipt','product','Sample milk','upc','036000291452','cents',399,'size','1','unit','gal');
 begin perform public.community_scan('queue','{}'); raise exception 'admin leak';
 exception when insufficient_privilege then null; end;
 begin perform public.community_scan('share',p); raise exception 'missing consent accepted';
 exception when others then if sqlerrm not like 'Check consent%' then raise; end if; end;
 perform public.community_scan('share',p||'{"consent":true}');
 reset role;
 insert into pc_pricing.reviewers select u, email from auth.users where id=u;
 select id into strict o from pc_pricing.observations where upc=p->>'upc';
 set local role authenticated;
 if jsonb_array_length(public.community_scan('queue','{}'))=0 then raise exception 'empty';end if;
 perform public.community_scan('approve',jsonb_build_object('id',o));
 if public.community_scan('lookup',p)->0->>'cents' is distinct from '399' then raise exception 'lookup';end if;
 perform public.community_scan('withdraw',jsonb_build_object('id',o));
 if public.community_scan('lookup',p)<>'[]' then raise exception 'withdraw';end if;
 reset role;
end $$;
rollback;
