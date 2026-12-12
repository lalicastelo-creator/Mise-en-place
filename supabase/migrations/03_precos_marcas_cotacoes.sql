-- Mise en Place: marca/embalagem dos insumos, preço, cotações e preços vindos do Excel (n8n).

alter table public.mep_itens
  add column if not exists marca text default '',
  add column if not exists emb_desc text default '',      -- como chega: "Barra 1 kg", "Lata 2,5 kg", "Cx 12 un"
  add column if not exists substitutos text default '',   -- marcas aceitas no lugar
  add column if not exists preco_un numeric,              -- R$ por unidade de contagem (kg, L, un...)
  add column if not exists preco_em timestamptz,
  add column if not exists insumo_ft text default '';     -- nome do insumo na planilha de fichas (preço automático)

-- Cotações de fornecedores para cada item
create table if not exists public.mep_cotacoes (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references public.mep_itens(id) on delete cascade,
  fornecedor text not null default '',
  marca text default '',
  emb_desc text default '',
  preco_un numeric,           -- R$ por unidade de contagem do item
  obs text default '',
  data timestamptz not null default now()
);
alter table public.mep_cotacoes enable row level security;
create policy "so gestora" on public.mep_cotacoes
  for all to authenticated using (privado.sou_adm()) with check (privado.sou_adm());

-- Preços sincronizados do Excel "FICHAS TECNICAS COZINHA 1.0" pelo n8n (chave secreta, ignora RLS)
create table if not exists public.mep_precos (
  insumo text primary key,
  preco numeric,
  unidade text default '',
  atualizado_em timestamptz not null default now()
);
alter table public.mep_precos enable row level security;
create policy "so gestora le" on public.mep_precos
  for select to authenticated using (privado.sou_adm());
