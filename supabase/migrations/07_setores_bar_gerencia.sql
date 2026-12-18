-- 18/12/2026 — Setores: Cozinha, Bar e Gerência no mesmo app.
-- Larissa e Giovani (e ADMs do Gestão de Produção) veem tudo ("todos").
-- Perfil Bar (pessoa 'B') vê e edita só itens do setor bar; perfil Gerência (pessoa 'M') só gerencia.
-- Cada perfil entra com um código de acesso próprio (privado.mep_codigo: 1 = L/G, 2 = Bar, 3 = Gerência).

alter table public.mep_itens
  add column if not exists setor text not null default 'cozinha',
  add column if not exists maximo numeric,          -- com mínimo: sugestão = completar até o máximo
  add column if not exists pedido numeric;          -- quanto o bar/gerência decidiu pedir (vazio = sugestão)
alter table public.mep_extras    add column if not exists setor text not null default 'cozinha';
alter table public.mep_historico add column if not exists setor text not null default 'cozinha',
                                 add column if not exists quem  text default '';
alter table public.mep_membros   add column if not exists setor text not null default 'todos';

-- códigos de acesso dos novos perfis: gravados direto no banco (privado.mep_codigo ids 2 e 3),
-- fora deste arquivo porque o repositório é público.

create or replace function privado.mep_meu_setor() returns text
language sql stable security definer set search_path = '' as $$
  select case when privado.sou_adm() then 'todos'
              else (select setor from public.mep_membros where user_id = auth.uid()) end
$$;

create or replace function privado.mep_ve_setor(s text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(privado.mep_meu_setor() = 'todos' or privado.mep_meu_setor() = coalesce(nullif(s, ''), 'cozinha'), false)
$$;

drop function if exists public.mep_entrar(text, text);
create or replace function public.mep_entrar(p_codigo text, p_pessoa text, p_nome text default null)
returns boolean language plpgsql security definer set search_path = '' as $$
declare v_id int; v_setor text; v_nome text;
begin
  if auth.uid() is null then return false; end if;
  if exists(select 1 from public.mep_membros where user_id = auth.uid()) then return true; end if;
  if p_pessoa in ('L','G') then v_id := 1; v_setor := 'todos';
    v_nome := case p_pessoa when 'L' then 'Larissa' else 'Giovani' end;
    if exists(select 1 from public.mep_membros where pessoa = p_pessoa) then return false; end if;
  elsif p_pessoa = 'B' then v_id := 2; v_setor := 'bar';      v_nome := coalesce(nullif(trim(p_nome), ''), 'Bar');
  elsif p_pessoa = 'M' then v_id := 3; v_setor := 'gerencia'; v_nome := coalesce(nullif(trim(p_nome), ''), 'Gerência');
  else return false; end if;
  if not exists(select 1 from privado.mep_codigo where id = v_id and upper(codigo) = upper(trim(p_codigo))) then return false; end if;
  insert into public.mep_membros(user_id, pessoa, nome, setor) values (auth.uid(), p_pessoa, left(v_nome, 40), v_setor);
  return true;
end $$;
grant execute on function public.mep_entrar(text, text, text) to authenticated;

-- ── políticas por setor ──
drop policy if exists "so gestora" on public.mep_itens;
drop policy if exists "so gestora" on public.mep_extras;
drop policy if exists "so gestora" on public.mep_historico;
drop policy if exists "so gestora" on public.mep_contagens;
drop policy if exists "so gestora" on public.mep_cotacoes;
drop policy if exists "so gestora" on public.mep_categorias;
drop policy if exists "so gestora" on public.mep_receitas;
drop policy if exists "membros leem" on public.mep_precos;

create policy "por setor" on public.mep_itens for all to authenticated
  using (privado.mep_pode() and privado.mep_ve_setor(setor)) with check (privado.mep_pode() and privado.mep_ve_setor(setor));
create policy "por setor" on public.mep_extras for all to authenticated
  using (privado.mep_pode() and privado.mep_ve_setor(setor)) with check (privado.mep_pode() and privado.mep_ve_setor(setor));
create policy "por setor" on public.mep_historico for all to authenticated
  using (privado.mep_pode() and privado.mep_ve_setor(setor)) with check (privado.mep_pode() and privado.mep_ve_setor(setor));

-- foto semanal: a de Larissa/Giovani tem id = segunda-feira; a do bar/gerência, id = segunda-feira + '-bar' / '-gerencia'
create policy "por setor" on public.mep_contagens for all to authenticated
  using (privado.mep_pode() and (privado.mep_meu_setor() = 'todos' or id like '%-' || privado.mep_meu_setor()))
  with check (privado.mep_pode() and (privado.mep_meu_setor() = 'todos' or id like '%-' || privado.mep_meu_setor()));

create policy "por setor" on public.mep_cotacoes for all to authenticated
  using (privado.mep_pode() and exists(select 1 from public.mep_itens i where i.id = item_id))
  with check (privado.mep_pode() and exists(select 1 from public.mep_itens i where i.id = item_id));

-- categorias (fornecedores) são de todos; o bar/gerência pode criar, só Larissa/Giovani editam e apagam
create policy "membros leem"  on public.mep_categorias for select to authenticated using (privado.mep_pode());
create policy "membros criam" on public.mep_categorias for insert to authenticated with check (privado.mep_pode());
create policy "gestao altera" on public.mep_categorias for update to authenticated
  using (privado.mep_meu_setor() = 'todos') with check (privado.mep_meu_setor() = 'todos');
create policy "gestao apaga"  on public.mep_categorias for delete to authenticated using (privado.mep_meu_setor() = 'todos');

create policy "gestao" on public.mep_receitas for all to authenticated
  using (privado.mep_meu_setor() = 'todos') with check (privado.mep_meu_setor() = 'todos');

-- preços da planilha: Larissa/Giovani leem todos; bar/gerência só os ligados a itens do próprio setor
create policy "membros leem" on public.mep_precos for select to authenticated using (
  privado.mep_meu_setor() = 'todos'
  or exists(select 1 from public.mep_itens i
            where lower(trim(i.insumo_ft)) = lower(trim(mep_precos.insumo)) and i.setor = privado.mep_meu_setor()));

-- perfis Bar/Gerência podem ter mais de uma pessoa; Larissa e Giovani continuam únicos
alter table public.mep_membros drop constraint if exists mep_membros_pessoa_check;
alter table public.mep_membros drop constraint if exists mep_membros_pessoa_key;
alter table public.mep_membros add constraint mep_membros_pessoa_check check (pessoa in ('L','G','B','M'));
create unique index if not exists mep_membros_lg_unico on public.mep_membros(pessoa) where pessoa in ('L','G');
