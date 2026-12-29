-- Petzio · campos que o app usa e que podem faltar no banco.
-- Só adiciona colunas: não altera nem apaga dados. Pode ser executado mais de uma vez.
alter table public.fechamentos_caixa
  add column if not exists pagamentos_gaveta numeric(12,2) not null default 0;
alter table public.produtos
  add column if not exists quantidade_maxima numeric(12,3) not null default 0;
alter table public.custos_fixos
  add column if not exists meses_pagos text[] not null default '{}';

-- Avisa a API do Supabase para reconhecer as colunas novas.
notify pgrst, 'reload schema';
