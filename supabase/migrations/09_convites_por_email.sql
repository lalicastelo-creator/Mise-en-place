-- 26/12/2026 — Convite por e-mail para Bar/Gerência: a pessoa cria a conta com o e-mail
-- convidado (confirmado) e entra no setor certo sem digitar código.
-- Os e-mails convidados ficam em privado.mep_convites (inseridos direto no banco, não neste arquivo).
create table if not exists privado.mep_convites(
  email text primary key,
  pessoa text not null check (pessoa in ('B','M')),
  nome text not null,
  criado_em timestamptz default now()
);
revoke all on privado.mep_convites from anon, authenticated;

create or replace function public.mep_aceitar_convite() returns boolean
language plpgsql security definer set search_path = '' as $$
declare v_email text; v_conf timestamptz; c record;
begin
  if auth.uid() is null then return false; end if;
  if exists(select 1 from public.mep_membros where user_id = auth.uid()) then return true; end if;
  select lower(email), email_confirmed_at into v_email, v_conf from auth.users where id = auth.uid();
  if v_email is null or v_conf is null then return false; end if;
  select * into c from privado.mep_convites where lower(email) = v_email;
  if not found then return false; end if;
  insert into public.mep_membros(user_id, pessoa, nome, setor)
    values (auth.uid(), c.pessoa, c.nome, case c.pessoa when 'B' then 'bar' else 'gerencia' end);
  delete from privado.mep_convites where lower(email) = v_email;
  return true;
end $$;
revoke all on function public.mep_aceitar_convite() from public, anon;
grant execute on function public.mep_aceitar_convite() to authenticated;
