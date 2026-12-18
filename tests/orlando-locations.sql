-- Run against a clean pilot fixture after the Orlando migration.
begin;
do $$
declare u uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); p jsonb; o uuid;
begin
 insert into auth.users(id,email,email_confirmed_at) values(u,u::text||'@example.invalid',now());
 insert into auth.sessions(id,user_id) values(s,u);
 perform set_config('request.jwt.claims',json_build_object('sub',u,'session_id',s)::text,true);
 set local role authenticated;
 p:=jsonb_build_object('day',(now() at time zone 'America/New_York')::date,'store','publix-1721','source','receipt','product','Sample milk','upc','036000291452','cents',399,'size','1','unit','gal');

 if jsonb_array_length(public.community_scan('setup','{}')->'stores') < 62 then raise exception 'Missing locations';end if;
 perform public.community_scan('share',p||'{"consent":true,"store":"publix-1440"}');
 perform public.community_scan('share',p||'{"consent":true,"store":"walmart-3162"}');
 perform public.community_scan('share',p||'{"consent":true,"store":"aldi-fl-32817-10537"}');
 perform public.community_scan('share',p||'{"consent":true,"store":"winn-dixie-2269"}');
 perform public.community_scan('share',p||'{"consent":true,"store":"sams-club-6212"}');
 reset role;
 if (select count(*) from pc_pricing.observations where upc=p->>'upc')<>5 then raise exception 'Missing reports';end if;
end $$;
rollback;
