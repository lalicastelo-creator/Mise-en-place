-- 13/12/2026: itens pedidos por caixa/galão com preço por kg/L.
alter table public.mep_itens
  add column if not exists conv numeric,            -- quanto vem em 1 unidade de contagem (média)
  add column if not exists conv_un text default '', -- 'kg' ou 'L'
  add column if not exists peso_real numeric;       -- total pesado na contagem (vazio = atual × conv)
