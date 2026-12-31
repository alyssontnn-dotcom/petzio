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

-- Dinheiro que a loja já tinha antes de usar o sistema; completa o cálculo do valor em caixa.
alter table public.lojas add column if not exists ajuste_caixa numeric(12,2);

-- Lojas do mesmo grupo podem passar estoque uma para a outra. Loja nova começa sem grupo.
alter table public.lojas add column if not exists grupo_transferencia uuid;
do $$
begin
  if (select count(*) = 2 and count(grupo_transferencia) = 0 from public.lojas) then
    update public.lojas set grupo_transferencia = (select g from (select gen_random_uuid() as g) x);
  end if;
end $$;

create table if not exists public.transferencias_estoque (
  id uuid primary key,
  origem_loja_id uuid not null references public.lojas(id) on delete cascade,
  destino_loja_id uuid not null references public.lojas(id) on delete cascade,
  data date not null,
  itens jsonb not null,
  total numeric(12,2) not null,
  conta_id uuid references public.contas_pagar(id) on delete set null,
  desfeita_em timestamptz,
  created_at timestamptz not null default now()
);
alter table public.movimentacoes_estoque
  add column if not exists transferencia_id uuid references public.transferencias_estoque(id) on delete set null;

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

-- Transferência entre lojas do mesmo grupo. A outra loja só é lida e alterada por estas funções.
create or replace function public.lojas_parceiras()
returns jsonb language sql stable security definer set search_path = public
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'nome', l.nome, 'produtos', (
    select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nome', p.nome, 'forma', p.forma_venda, 'peso', p.peso_por_unidade, 'custo', p.custo_atual,
      'saldo', round(coalesce((select sum(m.quantidade) from public.movimentacoes_estoque m where m.produto_id = p.id), 0) / greatest(p.peso_por_unidade, 0.001), 3)
    ) order by lower(p.nome), p.forma_venda), '[]')
    from public.produtos p where p.loja_id = l.id and p.ativo
  )) order by l.nome), '[]')
  from public.lojas l
  join public.lojas minha on minha.id = public.minha_loja_id() and minha.grupo_transferencia = l.grupo_transferencia
  where l.id <> minha.id;
$$;

-- Tira os itens da loja de origem, coloca na loja da conta pelo custo e cria a conta a pagar para 10 dias depois.
-- Tudo acontece junto: se algo falhar, nada é gravado. Repetir o mesmo pedido não lança de novo.
create or replace function public.pegar_estoque(pedido uuid, origem uuid, itens jsonb, total_esperado numeric, hoje date)
returns jsonb language plpgsql security definer set search_path = public
as $$
declare
  minha uuid := public.minha_loja_id();
  t public.transferencias_estoque;
  item record;
  p public.produtos;
  meu public.produtos;
  base numeric;
  sobra numeric;
  soma numeric := 0;
  lista jsonb := '[]';
  conta uuid;
begin
  if minha is null or not exists (
    select 1 from public.lojas a join public.lojas b on a.grupo_transferencia = b.grupo_transferencia
    where a.id = minha and b.id = origem and a.id <> b.id
  ) then
    raise exception 'Esta loja não pode pegar estoque da outra';
  end if;
  if hoje is null or abs(hoje - current_date) > 1 then
    raise exception 'Confira a data do aparelho';
  end if;
  if jsonb_typeof(itens) is distinct from 'array' or jsonb_array_length(itens) not between 1 and 200 then
    raise exception 'Inclua ao menos um produto na lista';
  end if;

  insert into public.transferencias_estoque (id, origem_loja_id, destino_loja_id, data, itens, total)
  values (pedido, origem, minha, hoje, '[]', 0) on conflict (id) do nothing;
  if not found then
    select * into t from public.transferencias_estoque where id = pedido and destino_loja_id = minha;
    if t.id is null then raise exception 'Pedido inválido'; end if;
    return to_jsonb(t);
  end if;

  for item in select (i->>'produto_id')::uuid as produto_id, round((i->>'quantidade')::numeric, 3) as quantidade from jsonb_array_elements(itens) i loop
    select * into p from public.produtos where id = item.produto_id and loja_id = origem and ativo;
    if p.id is null then raise exception 'Um dos produtos não existe mais na outra loja. Recarregue a página'; end if;
    if item.quantidade is null or item.quantidade <= 0 or item.quantidade > 100000 then raise exception 'Confira a quantidade de %', p.nome; end if;
    if p.custo_atual <= 0 then raise exception '% está sem custo cadastrado', p.nome; end if;

    select * into meu from public.produtos
    where loja_id = minha and (catalogo_id = p.catalogo_id or (lower(nome) = lower(p.nome) and lower(forma_venda) = lower(p.forma_venda)))
    order by ativo desc, (catalogo_id = p.catalogo_id) desc nulls last limit 1;
    if meu.id is null then
      insert into public.produtos (loja_id, catalogo_id, nome, marca, categoria, fornecedor, custo_atual, custo_por_kg, preco_sugerido, margem_desejada, forma_venda, peso_por_unidade)
      values (minha, p.catalogo_id, p.nome, p.marca, p.categoria, p.fornecedor, p.custo_atual, p.custo_por_kg, p.preco_sugerido, p.margem_desejada, p.forma_venda, p.peso_por_unidade)
      returning * into meu;
    elsif not meu.ativo then
      -- Produto que esta loja tinha excluído: volta com saldo zero.
      select coalesce(sum(quantidade), 0) into sobra from public.movimentacoes_estoque where produto_id = meu.id;
      if sobra <> 0 then
        insert into public.movimentacoes_estoque (loja_id, produto_id, tipo, quantidade, origem, ocorrido_em)
        values (minha, meu.id, 'ajuste', -sobra, 'recadastro de produto excluído', hoje);
      end if;
      update public.produtos set ativo = true, catalogo_id = p.catalogo_id, nome = p.nome, marca = p.marca, categoria = p.categoria, fornecedor = p.fornecedor,
        custo_atual = p.custo_atual, custo_por_kg = p.custo_por_kg, preco_sugerido = p.preco_sugerido, margem_desejada = p.margem_desejada,
        forma_venda = p.forma_venda, peso_por_unidade = p.peso_por_unidade
      where id = meu.id;
    end if;

    base := round(item.quantidade * p.peso_por_unidade, 3);
    insert into public.movimentacoes_estoque (loja_id, produto_id, tipo, quantidade, custo_unitario, origem, ocorrido_em, transferencia_id) values
      (origem, p.id, 'venda', -base, round(p.custo_atual / greatest(p.peso_por_unidade, 0.001), 2), 'transferência entre lojas', hoje, pedido),
      (minha, meu.id, 'entrada', base, round(p.custo_atual / greatest(p.peso_por_unidade, 0.001), 2), 'transferência entre lojas', hoje, pedido);
    soma := soma + round(item.quantidade * p.custo_atual, 2);
    lista := lista || jsonb_build_object('nome', p.nome, 'forma', p.forma_venda, 'peso', p.peso_por_unidade, 'quantidade', item.quantidade, 'custo', p.custo_atual);
  end loop;

  if soma is distinct from round(total_esperado, 2) then
    raise exception 'O custo de algum produto mudou. Confira a lista e confirme de novo';
  end if;

  insert into public.contas_pagar (loja_id, fornecedor, vencimento, valor, categoria, status)
  values (minha, 'Estoque', hoje + 10, soma, 'Estoque', 'a_vencer') returning id into conta;
  update public.transferencias_estoque set itens = lista, total = soma, conta_id = conta where id = pedido returning * into t;
  return to_jsonb(t);
end;
$$;

-- Desfaz a transferência nas duas lojas, enquanto nada tiver acontecido em cima dela.
create or replace function public.desfazer_transferencia(transferencia uuid)
returns jsonb language plpgsql security definer set search_path = public
as $$
declare
  minha uuid := public.minha_loja_id();
  t public.transferencias_estoque;
begin
  select * into t from public.transferencias_estoque
  where id = transferencia and minha in (origem_loja_id, destino_loja_id) for update;
  if t.id is null then raise exception 'Transferência não encontrada'; end if;
  if t.desfeita_em is not null then return to_jsonb(t); end if;
  if exists (select 1 from public.contas_pagar where id = t.conta_id and status = 'pago') then
    raise exception 'A conta desta transferência já foi paga';
  end if;
  if exists (
    select 1 from public.movimentacoes_estoque m join public.movimentacoes_estoque a on a.produto_id = m.produto_id
    where m.transferencia_id = t.id and a.tipo = 'ajuste' and a.created_at > t.created_at
  ) then
    raise exception 'Algum destes produtos já foi contado ou ajustado depois. Corrija pela contagem';
  end if;
  delete from public.movimentacoes_estoque where transferencia_id = t.id;
  delete from public.contas_pagar where id = t.conta_id;
  update public.transferencias_estoque set desfeita_em = now(), conta_id = null where id = t.id returning * into t;
  return to_jsonb(t);
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. Permissões: cada loja só enxerga e altera o que é dela
-- ---------------------------------------------------------------------------
do $$
declare
  tabela text;
  regra record;
begin
  foreach tabela in array array['lojas','usuarios_lojas','fechamentos_caixa','contagens_estoque','contas_pagar',
    'custos_fixos','produtos','movimentacoes_estoque','produto_custos','catalogo_produtos','transferencias_estoque'] loop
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
-- Da própria loja, a conta só altera o acerto do caixa.
grant update (ajuste_caixa) on public.lojas to authenticated;
create policy "loja acerta o próprio caixa" on public.lojas for update to authenticated using (id = public.minha_loja_id()) with check (id = public.minha_loja_id());
create policy "conta lê o próprio vínculo" on public.usuarios_lojas for select to authenticated using (user_id = auth.uid());

grant select, insert on public.produto_custos to authenticated;
create policy "loja lê histórico de custos" on public.produto_custos for select to authenticated using (loja_id = public.minha_loja_id());
create policy "loja grava histórico de custos" on public.produto_custos for insert to authenticated with check (loja_id = public.minha_loja_id());

-- Todas as lojas leem, incluem e alteram o catálogo comum; ninguém apaga itens pelo app.
grant select, insert, update on public.catalogo_produtos to authenticated;
create policy "lojas leem o catálogo" on public.catalogo_produtos for select to authenticated using (public.minha_loja_id() is not null);
create policy "lojas incluem no catálogo" on public.catalogo_produtos for insert to authenticated with check (public.minha_loja_id() is not null);
create policy "lojas alteram o catálogo" on public.catalogo_produtos for update to authenticated using (public.minha_loja_id() is not null) with check (public.minha_loja_id() is not null);

grant select on public.transferencias_estoque to authenticated;
create policy "lojas envolvidas leem a transferência" on public.transferencias_estoque for select to authenticated using (public.minha_loja_id() in (origem_loja_id, destino_loja_id));
revoke all on function public.lojas_parceiras() from public, anon;
revoke all on function public.pegar_estoque(uuid, uuid, jsonb, numeric, date) from public, anon;
revoke all on function public.desfazer_transferencia(uuid) from public, anon;
grant execute on function public.lojas_parceiras(), public.pegar_estoque(uuid, uuid, jsonb, numeric, date), public.desfazer_transferencia(uuid) to authenticated;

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
union all select 'lojas que trocam estoque', count(grupo_transferencia) from public.lojas
union all select 'contagens', count(*) from public.contagens_estoque
union all select 'catálogo comum', count(*) from public.catalogo_produtos;
