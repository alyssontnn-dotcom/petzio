-- Petzio · script único do banco (Supabase).
--
-- Serve tanto para criar o banco do zero quanto para atualizar o que já existe.
-- Pode ser executado mais de uma vez. Não apaga lançamentos, produtos nem contas.
-- Se algo falhar no meio, nada é alterado (tudo acontece dentro de uma transação).
-- Antes de executar no banco real: faça a cópia de segurança (sql/copia-de-seguranca.sql).

begin;

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- 1. Tabelas
-- ---------------------------------------------------------------------------
create table if not exists public.lojas (
  id uuid primary key default gen_random_uuid(),
  nome text not null,
  slug text unique not null,
  created_at timestamptz not null default now()
);

-- Cada conta pertence a uma única loja.
create table if not exists public.usuarios_lojas (
  user_id uuid primary key references auth.users(id) on delete cascade,
  loja_id uuid not null references public.lojas(id) on delete cascade,
  role text not null default 'admin',
  created_at timestamptz not null default now()
);

create table if not exists public.fechamentos_caixa (
  id uuid primary key default gen_random_uuid(),
  loja_id uuid not null references public.lojas(id) on delete cascade,
  data date not null,
  fundo_caixa numeric(12,2) not null default 0,
  caixa_final numeric(12,2) not null default 0,
  observacao text,
  created_at timestamptz not null default now()
);
alter table public.fechamentos_caixa
  add column if not exists sangria numeric(12,2) not null default 0,
  add column if not exists entradas_cartao numeric(12,2) not null default 0,
  add column if not exists pagamentos_gaveta numeric(12,2) not null default 0;

create table if not exists public.contagens_estoque (
  id uuid primary key default gen_random_uuid(),
  loja_id uuid not null references public.lojas(id) on delete cascade,
  produto text not null,
  quantidade numeric(12,3) not null default 0,
  estoque_medio_desejado numeric(12,3) not null default 0,
  motivo text not null default 'contagem',
  contado_em date not null default current_date,
  created_at timestamptz not null default now()
);

create table if not exists public.contas_pagar (
  id uuid primary key default gen_random_uuid(),
  loja_id uuid not null references public.lojas(id) on delete cascade,
  fornecedor text not null,
  vencimento date not null,
  valor numeric(12,2) not null default 0,
  categoria text,
  anexo_nome text,
  status text not null default 'a_vencer',
  created_at timestamptz not null default now()
);
alter table public.contas_pagar
  add column if not exists grupo_parcelamento text,
  add column if not exists parcela_atual integer not null default 1,
  add column if not exists numero_parcelas integer not null default 1;

create table if not exists public.custos_fixos (
  id uuid primary key default gen_random_uuid(),
  loja_id uuid not null references public.lojas(id) on delete cascade,
  descricao text not null,
  valor_mensal numeric(12,2) not null default 0,
  dia_vencimento int,
  ativo boolean not null default true,
  created_at timestamptz not null default now()
);
-- meses_pagos: meses já pagos ('2026-12'). historico: exclusões e valores por mês.
alter table public.custos_fixos
  add column if not exists meses_pagos text[] not null default '{}',
  add column if not exists historico jsonb not null default '{}';

-- Catálogo comum às lojas: nome, custo e preço. Estoque e quantidades ideais são de cada loja.
create table if not exists public.catalogo_produtos (
  id uuid primary key default gen_random_uuid(),
  nome text not null,
  marca text,
  categoria text,
  fornecedor text,
  custo_atual numeric(12,2) not null default 0,
  custo_por_kg numeric(12,2) not null default 0,
  preco_sugerido numeric(12,2) not null default 0,
  margem_desejada numeric(6,2) not null default 40,
  forma_venda text not null default 'unidade',
  peso_por_unidade numeric(12,3) not null default 1,
  ativo boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.produtos (
  id uuid primary key default gen_random_uuid(),
  loja_id uuid not null references public.lojas(id) on delete cascade,
  nome text not null,
  sku text,
  custo_atual numeric(12,2) not null default 0,
  preco_sugerido numeric(12,2) not null default 0,
  estoque_medio_desejado numeric(12,3) not null default 0,
  ativo boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public.produtos
  add column if not exists marca text,
  add column if not exists categoria text,
  add column if not exists fornecedor text,
  add column if not exists quantidade_minima numeric(12,3) not null default 0,
  add column if not exists quantidade_ideal numeric(12,3) not null default 0,
  add column if not exists quantidade_maxima numeric(12,3) not null default 0,
  add column if not exists margem_desejada numeric(6,2) not null default 40,
  add column if not exists forma_venda text not null default 'unidade',
  add column if not exists peso_por_unidade numeric(12,3) not null default 1,
  add column if not exists custo_por_kg numeric(12,2) not null default 0,
  add column if not exists catalogo_id uuid references public.catalogo_produtos(id) on delete set null;

-- O saldo de um produto é a soma das quantidades, em kg ou unidades.
create table if not exists public.movimentacoes_estoque (
  id uuid primary key default gen_random_uuid(),
  loja_id uuid not null references public.lojas(id) on delete cascade,
  produto_id uuid not null references public.produtos(id) on delete cascade,
  tipo text not null check (tipo in ('entrada','venda','perda','vencimento','uso_interno','devolucao','ajuste')),
  quantidade numeric(12,3) not null,
  custo_unitario numeric(12,2),
  origem text,
  ocorrido_em date not null default current_date,
  observacao text,
  created_at timestamptz not null default now()
);

create table if not exists public.produto_custos (
  id uuid primary key default gen_random_uuid(),
  loja_id uuid not null references public.lojas(id) on delete cascade,
  produto_id uuid not null references public.produtos(id) on delete cascade,
  custo_unitario numeric(12,2) not null,
  anexo_caminho text,
  registrado_em date not null default current_date,
  created_at timestamptz not null default now()
);

-- "entradas" é só um cálculo sobre as outras colunas; refaz se a fórmula estiver desatualizada.
do $$
begin
  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'fechamentos_caixa' and column_name = 'entradas'
      and generation_expression like '%pagamentos_gaveta%' and generation_expression like '%entradas_cartao%'
  ) then
    alter table public.fechamentos_caixa drop column if exists entradas;
    alter table public.fechamentos_caixa add column entradas numeric(12,2)
      generated always as (caixa_final - fundo_caixa + pagamentos_gaveta + entradas_cartao) stored;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 2. Índices
-- ---------------------------------------------------------------------------
create unique index if not exists fechamentos_loja_data_idx on public.fechamentos_caixa (loja_id, data);
-- O índice antigo não permitia vender o mesmo produto por saca e a granel.
drop index if exists public.produtos_loja_nome_idx;
create unique index if not exists produtos_loja_nome_forma_idx on public.produtos (loja_id, lower(nome), lower(forma_venda));
create unique index if not exists catalogo_produtos_nome_forma_idx on public.catalogo_produtos (lower(nome), lower(forma_venda));

-- ---------------------------------------------------------------------------
-- 3. Conta e loja
-- ---------------------------------------------------------------------------
create or replace function public.minha_loja_id()
returns uuid language sql stable security definer set search_path = public
as $$
  select loja_id from public.usuarios_lojas where user_id = auth.uid() limit 1;
$$;

-- Devolve a loja da conta. Conta nova recebe sempre uma loja nova.
create or replace function public.criar_loja_da_conta(conta uuid)
returns uuid language plpgsql security definer set search_path = public
as $$
declare
  loja uuid;
  dados jsonb;
  identificador text;
begin
  select loja_id into loja from public.usuarios_lojas where user_id = conta;
  if loja is not null then
    return loja;
  end if;

  select raw_user_meta_data into dados from auth.users where id = conta;
  identificador := coalesce(nullif(dados->>'loja_slug', ''), replace(conta::text, '-', ''));

  insert into public.lojas (nome, slug)
  values (coalesce(nullif(dados->>'loja_nome', ''), 'Minha loja'), identificador)
  on conflict (slug) do nothing
  returning id into loja;

  if loja is null then
    insert into public.lojas (nome, slug)
    values (coalesce(nullif(dados->>'loja_nome', ''), 'Minha loja'), identificador || '-' || replace(conta::text, '-', ''))
    returning id into loja;
  end if;

  insert into public.usuarios_lojas (user_id, loja_id) values (conta, loja)
  on conflict (user_id) do nothing;
  return (select loja_id from public.usuarios_lojas where user_id = conta);
end;
$$;

create or replace function public.vincular_usuario_loja()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  perform public.criar_loja_da_conta(new.id);
  return new;
end;
$$;

create or replace function public.garantir_minha_loja()
returns uuid language plpgsql security definer set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Usuário não autenticado';
  end if;
  return public.criar_loja_da_conta(auth.uid());
end;
$$;

do $$
begin
  if not exists (select 1 from pg_trigger where tgname = 'on_auth_user_created_petzio' and tgrelid = 'auth.users'::regclass) then
    create trigger on_auth_user_created_petzio after insert on auth.users
    for each row execute function public.vincular_usuario_loja();
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 4. Catálogo comum
-- ---------------------------------------------------------------------------
create or replace function public.vincular_produto_catalogo()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  if new.catalogo_id is null then
    select id into new.catalogo_id from public.catalogo_produtos
    where lower(nome) = lower(new.nome) and lower(forma_venda) = lower(new.forma_venda) limit 1;
    if new.catalogo_id is null then
      insert into public.catalogo_produtos (nome, marca, categoria, fornecedor, custo_atual, custo_por_kg, preco_sugerido, margem_desejada, forma_venda, peso_por_unidade)
      values (new.nome, new.marca, new.categoria, new.fornecedor, new.custo_atual, new.custo_por_kg, new.preco_sugerido, new.margem_desejada, new.forma_venda, new.peso_por_unidade)
      returning id into new.catalogo_id;
    end if;
  end if;
  return new;
end;
$$;

-- "ativo" fica de fora: excluir um produto vale só para a loja que excluiu.
create or replace function public.atualizar_catalogo_produto()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  if new.ativo and new.catalogo_id is not null and
    (new.nome, new.marca, new.categoria, new.fornecedor, new.custo_atual, new.custo_por_kg, new.preco_sugerido, new.margem_desejada, new.forma_venda, new.peso_por_unidade)
    is distinct from
    (old.nome, old.marca, old.categoria, old.fornecedor, old.custo_atual, old.custo_por_kg, old.preco_sugerido, old.margem_desejada, old.forma_venda, old.peso_por_unidade)
  then
    update public.catalogo_produtos set
      nome = new.nome, marca = new.marca, categoria = new.categoria, fornecedor = new.fornecedor,
      custo_atual = new.custo_atual, custo_por_kg = new.custo_por_kg, preco_sugerido = new.preco_sugerido,
      margem_desejada = new.margem_desejada, forma_venda = new.forma_venda, peso_por_unidade = new.peso_por_unidade
    where id = new.catalogo_id;
  end if;
  return new;
end;
$$;

drop trigger if exists produtos_vincular_catalogo on public.produtos;
create trigger produtos_vincular_catalogo before insert on public.produtos
for each row execute function public.vincular_produto_catalogo();

drop trigger if exists produtos_atualizar_catalogo on public.produtos;
create trigger produtos_atualizar_catalogo after update on public.produtos
for each row execute function public.atualizar_catalogo_produto();

-- Itens do catálogo não são mais desativados; recupera os que ficaram assim.
update public.catalogo_produtos set ativo = true where not ativo;

-- ---------------------------------------------------------------------------
-- 5. Permissões: cada loja só enxerga e altera o que é dela
-- ---------------------------------------------------------------------------
do $$
declare
  tabela text;
  regra record;
begin
  foreach tabela in array array['lojas','usuarios_lojas','fechamentos_caixa','contagens_estoque','contas_pagar',
    'custos_fixos','produtos','movimentacoes_estoque','produto_custos','catalogo_produtos'] loop
    execute format('alter table public.%I enable row level security', tabela);
    execute format('revoke all on public.%I from anon, authenticated', tabela);
    -- Recria as regras do zero, para não sobrar nenhuma regra antiga.
    for regra in select policyname from pg_policies where schemaname = 'public' and tablename = tabela loop
      execute format('drop policy %I on public.%I', regra.policyname, tabela);
    end loop;
  end loop;

  foreach tabela in array array['fechamentos_caixa','contagens_estoque','contas_pagar','custos_fixos','produtos','movimentacoes_estoque'] loop
    execute format('grant select, insert, update, delete on public.%I to authenticated', tabela);
    execute format('create policy "loja acessa o que é dela" on public.%I for all to authenticated using (loja_id = public.minha_loja_id()) with check (loja_id = public.minha_loja_id())', tabela);
  end loop;
end $$;

grant usage on schema public to authenticated;

grant select on public.lojas, public.usuarios_lojas to authenticated;
create policy "loja lê a própria loja" on public.lojas for select to authenticated using (id = public.minha_loja_id());
create policy "conta lê o próprio vínculo" on public.usuarios_lojas for select to authenticated using (user_id = auth.uid());

grant select, insert on public.produto_custos to authenticated;
create policy "loja lê histórico de custos" on public.produto_custos for select to authenticated using (loja_id = public.minha_loja_id());
create policy "loja grava histórico de custos" on public.produto_custos for insert to authenticated with check (loja_id = public.minha_loja_id());

-- Todas as lojas leem, incluem e alteram o catálogo comum; ninguém apaga itens pelo app.
grant select, insert, update on public.catalogo_produtos to authenticated;
create policy "lojas leem o catálogo" on public.catalogo_produtos for select to authenticated using (public.minha_loja_id() is not null);
create policy "lojas incluem no catálogo" on public.catalogo_produtos for insert to authenticated with check (public.minha_loja_id() is not null);
create policy "lojas alteram o catálogo" on public.catalogo_produtos for update to authenticated using (public.minha_loja_id() is not null) with check (public.minha_loja_id() is not null);

revoke all on function public.criar_loja_da_conta(uuid) from public, anon, authenticated;
revoke all on function public.garantir_minha_loja() from public, anon;
grant execute on function public.garantir_minha_loja() to authenticated;
revoke all on function public.minha_loja_id() from public, anon;
grant execute on function public.minha_loja_id() to authenticated;

-- ---------------------------------------------------------------------------
-- 6. Anexos (fotos de notas e boletos), privados por loja
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public) values ('petzio-anexos', 'petzio-anexos', false)
on conflict (id) do update set public = false;

do $$
begin
  if not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'loja lê anexos petzio') then
    create policy "loja lê anexos petzio" on storage.objects for select to authenticated
    using (bucket_id = 'petzio-anexos' and (storage.foldername(name))[1] = public.minha_loja_id()::text);
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'loja grava anexos petzio') then
    create policy "loja grava anexos petzio" on storage.objects for insert to authenticated
    with check (bucket_id = 'petzio-anexos' and (storage.foldername(name))[1] = public.minha_loja_id()::text);
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'loja exclui anexos petzio') then
    create policy "loja exclui anexos petzio" on storage.objects for delete to authenticated
    using (bucket_id = 'petzio-anexos' and (storage.foldername(name))[1] = public.minha_loja_id()::text);
  end if;
end $$;

-- Avisa a API do Supabase para reconhecer as mudanças.
notify pgrst, 'reload schema';

commit;

-- Conferência: quantidade de registros em cada tabela.
select 'lojas' as tabela, count(*) as registros from public.lojas
union all select 'contas de acesso', count(*) from public.usuarios_lojas
union all select 'fechamentos', count(*) from public.fechamentos_caixa
union all select 'contas a pagar', count(*) from public.contas_pagar
union all select 'custos fixos', count(*) from public.custos_fixos
union all select 'produtos', count(*) from public.produtos
union all select 'movimentações', count(*) from public.movimentacoes_estoque
union all select 'contagens', count(*) from public.contagens_estoque
union all select 'catálogo comum', count(*) from public.catalogo_produtos;
