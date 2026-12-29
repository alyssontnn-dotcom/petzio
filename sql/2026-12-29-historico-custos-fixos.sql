-- Petzio · guarda, por mês, exclusões e mudanças de valor dos custos fixos.
-- Só adiciona uma coluna: não altera nem apaga dados. Pode ser executado mais de uma vez.
alter table public.custos_fixos
  add column if not exists historico jsonb not null default '{}';

-- Avisa a API do Supabase para reconhecer a coluna nova.
notify pgrst, 'reload schema';
