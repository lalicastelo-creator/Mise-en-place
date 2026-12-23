-- 23/12/2026 — Quebra de estoque das proteínas (teste, só Larissa).
-- Fechamento do mês (caixa + porcionados), vendas do Eclética e tabela prato × porção.
-- Compras vêm da aba HISTÓRICO PREÇOS já importada (mep_excel_abas); limpezas e eventos
-- vêm do app Gestão de Produção (lp_limpezas, events).

create table if not exists public.mep_q_fechamentos (
  mes date not null,                 -- primeiro dia do mês
  proteina text not null,
  caixa_kg numeric,                  -- carne inteira na caixa no último dia do mês
  porcionados jsonb not null default '{}'::jsonb,  -- {bandas: 20, parmegiana: 8, picada: 1.2, …}
  atualizado_em timestamptz not null default now(),
  primary key (mes, proteina)
);
create table if not exists public.mep_q_vendas (
  mes date not null,
  codigo int not null,
  nome text,
  qtd numeric not null default 0,
  primary key (mes, codigo)
);
create table if not exists public.mep_q_pratos (
  codigo int primary key,            -- código do item no Eclética
  nome text not null,
  proteina text not null,
  corte text not null,               -- bandas, parmegiana, kids, alemao, picada, porcoes, ragu, tartar
  qtd numeric not null default 1     -- quanto do corte vai em 1 prato (unidades, ou kg para picada/ragu/tartar)
);
do $$ declare t text; begin
  foreach t in array array['mep_q_fechamentos','mep_q_vendas','mep_q_pratos'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
    execute format('drop policy if exists "so larissa" on public.%I', t);
    execute format('create policy "so larissa" on public.%I for all to authenticated using (privado.mep_sou_larissa()) with check (privado.mep_sou_larissa())', t);
  end loop;
end $$;

-- Larissa lê, pelo Mise en Place, as limpezas e os eventos lançados no Gestão de Produção
drop policy if exists "larissa le (mise en place)" on public.lp_limpezas;
create policy "larissa le (mise en place)" on public.lp_limpezas for select to authenticated using (privado.mep_sou_larissa());
drop policy if exists "larissa le (mise en place)" on public.events;
create policy "larissa le (mise en place)" on public.events for select to authenticated using (privado.mep_sou_larissa());

-- Tabela prato × porção (conferida com a Larissa em 23/12/2026)
insert into public.mep_q_pratos (codigo, nome, proteina, corte, qtd) values
  (788,'SCALOPE MIGNON','mignon','bandas',2),
  (3117,'Filet Au Poivre','mignon','bandas',2),
  (531,'Parmegiana Mignon','mignon','parmegiana',1),
  (3046,'Parme KIDS','mignon','kids',1),
  (404,'Filé Alemão','mignon','alemao',1),
  (495,'Fonduta de Mignon','mignon','picada',0.3),
  (519,'Risoto de Mignon','mignon','picada',0.1),
  (3122,'Steak Tartar de Mignon','mignon','picada',0.09),
  (237,'Da Vovó','mignon','picada',0.15),
  (233,'Macarrão','mignon','picada',0.15),
  (785,'ANCHO PRA 1 PESSOA','ancho','porcoes',1),
  (3136,'ANCHO PRA 2 PESSOAS','ancho','porcoes',2),
  (412,'Risoto Alho Poró','ancho','porcoes',1),
  (792,'COSTELA BOVINA','costela','porcoes',1),
  (3137,'Papardelli de Costela','costela','ragu',0.15),
  (392,'Salmão Grelhado','salmao','porcoes',1),
  (3081,'Atum ao Gergelim','atum','porcoes',1),
  (3082,'Tartar de Atum','atum','tartar',0.15),
  (3135,'Polvo','polvo','porcoes',1)
on conflict (codigo) do nothing;
