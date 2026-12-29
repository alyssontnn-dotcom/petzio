-- Petzio · cria o campo "Pago com dinheiro da gaveta" no fechamento diário.
-- Só adiciona uma coluna: não altera nem apaga dados. Pode ser executado mais de uma vez.
alter table public.fechamentos_caixa
  add column if not exists pagamentos_gaveta numeric(12,2) not null default 0;

-- Avisa a API do Supabase para reconhecer a coluna nova.
notify pgrst, 'reload schema';
