-- Petzio · esquema inicial Supabase
create extension if not exists pgcrypto;

create table if not exists public.lojas (
  id uuid primary key default gen_random_uuid(),
  nome text not null,
  slug text unique not null,
  created_at timestamptz not null default now()
);

create table if not exists public.fechamentos_caixa (
  id uuid primary key default gen_random_uuid(),
  loja_id uuid not null references public.lojas(id) on delete cascade,
  data date not null,
  fundo_caixa numeric(12,2) not null default 0,
  caixa_final numeric(12,2) not null default 0,
  sangria numeric(12,2) not null default 0,
  entradas_cartao numeric(12,2) not null default 0,
  entradas numeric(12,2) generated always as ((caixa_final + sangria - fundo_caixa) + entradas_cartao) stored,
  observacao text,
  created_at timestamptz not null default now()
);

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

create table if not exists public.custos_fixos (
  id uuid primary key default gen_random_uuid(),
  loja_id uuid not null references public.lojas(id) on delete cascade,
  descricao text not null,
  valor_mensal numeric(12,2) not null default 0,
  dia_vencimento int,
  ativo boolean not null default true,
  created_at timestamptz not null default now()
);

-- Migração para fechamentos já existentes
alter table public.fechamentos_caixa add column if not exists sangria numeric(12,2) not null default 0;
alter table public.fechamentos_caixa add column if not exists entradas_cartao numeric(12,2) not null default 0;
alter table public.fechamentos_caixa drop column if exists entradas;
alter table public.fechamentos_caixa add column entradas numeric(12,2) generated always as ((caixa_final - fundo_caixa) + entradas_cartao) stored;

-- Relaciona cada conta autenticada a uma única loja.
create table if not exists public.usuarios_lojas (
  user_id uuid primary key references auth.users(id) on delete cascade,
  loja_id uuid not null references public.lojas(id) on delete cascade,
  role text not null default 'admin',
  created_at timestamptz not null default now()
);

alter table public.lojas enable row level security;
alter table public.usuarios_lojas enable row level security;
alter table public.fechamentos_caixa enable row level security;
alter table public.contagens_estoque enable row level security;
alter table public.contas_pagar enable row level security;
alter table public.contas_pagar add column if not exists grupo_parcelamento text;
alter table public.contas_pagar add column if not exists parcela_atual integer not null default 1;
alter table public.contas_pagar add column if not exists numero_parcelas integer not null default 1;
alter table public.custos_fixos enable row level security;

create or replace function public.minha_loja_id()
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select loja_id from public.usuarios_lojas where user_id = auth.uid() limit 1;
$$;

-- Cria a loja automaticamente no cadastro do Supabase Auth.
create or replace function public.vincular_usuario_loja()
returns trigger
language plpgsql
security definer
set search_path = public
as $func$
declare
  loja uuid;
begin
  insert into public.lojas (nome, slug)
  values (
    coalesce(new.raw_user_meta_data->>'loja_nome', 'Minha loja'),
    coalesce(new.raw_user_meta_data->>'loja_slug', replace(new.id::text, '-', ''))
  )
  on conflict (slug) do update set nome = excluded.nome
  returning id into loja;

  insert into public.usuarios_lojas (user_id, loja_id)
  values (new.id, loja)
  on conflict (user_id) do update set loja_id = excluded.loja_id;

  return new;
end;
$func$;

drop trigger if exists on_auth_user_created_petzio on auth.users;
create trigger on_auth_user_created_petzio
after insert on auth.users
for each row execute procedure public.vincular_usuario_loja();

-- Remove as políticas abertas anteriores.
drop policy if exists "public read lojas" on public.lojas;
drop policy if exists "public write lojas" on public.lojas;
drop policy if exists "public read fechamentos" on public.fechamentos_caixa;
drop policy if exists "public write fechamentos" on public.fechamentos_caixa;
drop policy if exists "public read contagens" on public.contagens_estoque;
drop policy if exists "public write contagens" on public.contagens_estoque;
drop policy if exists "public read contas" on public.contas_pagar;
drop policy if exists "public write contas" on public.contas_pagar;
drop policy if exists "public read custos" on public.custos_fixos;
drop policy if exists "public write custos" on public.custos_fixos;
drop policy if exists "user reads own store link" on public.usuarios_lojas;

drop policy if exists "loja lê a própria loja" on public.lojas;
drop policy if exists "usuário lê o próprio vínculo" on public.usuarios_lojas;
drop policy if exists "loja lê fechamentos" on public.fechamentos_caixa;
drop policy if exists "loja grava fechamentos" on public.fechamentos_caixa;
drop policy if exists "loja altera fechamentos" on public.fechamentos_caixa;
drop policy if exists "loja exclui fechamentos" on public.fechamentos_caixa;
drop policy if exists "loja lê contagens" on public.contagens_estoque;
drop policy if exists "loja grava contagens" on public.contagens_estoque;
drop policy if exists "loja altera contagens" on public.contagens_estoque;
drop policy if exists "loja exclui contagens" on public.contagens_estoque;
drop policy if exists "loja lê contas" on public.contas_pagar;
drop policy if exists "loja grava contas" on public.contas_pagar;
drop policy if exists "loja altera contas" on public.contas_pagar;
drop policy if exists "loja exclui contas" on public.contas_pagar;
drop policy if exists "loja lê custos" on public.custos_fixos;
drop policy if exists "loja grava custos" on public.custos_fixos;
drop policy if exists "loja altera custos" on public.custos_fixos;
drop policy if exists "loja exclui custos" on public.custos_fixos;

create policy "loja lê a própria loja" on public.lojas
for select using (id = public.minha_loja_id());

create policy "usuário lê o próprio vínculo" on public.usuarios_lojas
for select using (user_id = auth.uid());

create policy "loja lê fechamentos" on public.fechamentos_caixa
for select using (loja_id = public.minha_loja_id());
create policy "loja grava fechamentos" on public.fechamentos_caixa
for insert with check (loja_id = public.minha_loja_id());
create policy "loja altera fechamentos" on public.fechamentos_caixa
for update using (loja_id = public.minha_loja_id()) with check (loja_id = public.minha_loja_id());
create policy "loja exclui fechamentos" on public.fechamentos_caixa
for delete using (loja_id = public.minha_loja_id());

create policy "loja lê contagens" on public.contagens_estoque
for select using (loja_id = public.minha_loja_id());
create policy "loja grava contagens" on public.contagens_estoque
for insert with check (loja_id = public.minha_loja_id());
create policy "loja altera contagens" on public.contagens_estoque
for update using (loja_id = public.minha_loja_id()) with check (loja_id = public.minha_loja_id());
create policy "loja exclui contagens" on public.contagens_estoque
for delete using (loja_id = public.minha_loja_id());

create policy "loja lê contas" on public.contas_pagar
for select using (loja_id = public.minha_loja_id());
create policy "loja grava contas" on public.contas_pagar
for insert with check (loja_id = public.minha_loja_id());
create policy "loja altera contas" on public.contas_pagar
for update using (loja_id = public.minha_loja_id()) with check (loja_id = public.minha_loja_id());
create policy "loja exclui contas" on public.contas_pagar
for delete using (loja_id = public.minha_loja_id());

create policy "loja lê custos" on public.custos_fixos
for select using (loja_id = public.minha_loja_id());
create policy "loja grava custos" on public.custos_fixos
for insert with check (loja_id = public.minha_loja_id());
create policy "loja altera custos" on public.custos_fixos
for update using (loja_id = public.minha_loja_id()) with check (loja_id = public.minha_loja_id());
create policy "loja exclui custos" on public.custos_fixos
for delete using (loja_id = public.minha_loja_id());

-- Vincula também contas criadas antes deste schema.
insert into public.lojas (nome, slug)
select
  coalesce(u.raw_user_meta_data->>'loja_nome', 'Minha loja'),
  coalesce(u.raw_user_meta_data->>'loja_slug', replace(u.id::text, '-', ''))
from auth.users u
where not exists (
  select 1 from public.usuarios_lojas ul where ul.user_id = u.id
)
on conflict (slug) do nothing;

insert into public.usuarios_lojas (user_id, loja_id)
select
  u.id,
  l.id
from auth.users u
join public.lojas l
  on l.slug = coalesce(u.raw_user_meta_data->>'loja_slug', replace(u.id::text, '-', ''))
where not exists (
  select 1 from public.usuarios_lojas ul where ul.user_id = u.id
)
on conflict (user_id) do nothing;

-- Produtos e movimentações reais de estoque.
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

create unique index if not exists produtos_loja_nome_idx
on public.produtos (loja_id, lower(nome));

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

alter table public.produtos enable row level security;
alter table public.movimentacoes_estoque enable row level security;

drop policy if exists "loja lê produtos" on public.produtos;
drop policy if exists "loja grava produtos" on public.produtos;
drop policy if exists "loja altera produtos" on public.produtos;
drop policy if exists "loja exclui produtos" on public.produtos;
drop policy if exists "loja lê movimentações" on public.movimentacoes_estoque;
drop policy if exists "loja grava movimentações" on public.movimentacoes_estoque;
drop policy if exists "loja altera movimentações" on public.movimentacoes_estoque;
drop policy if exists "loja exclui movimentações" on public.movimentacoes_estoque;

-- Permissões de tabela para o papel autenticado.
grant usage on schema public to authenticated;
grant select, insert, update, delete on public.lojas to authenticated;
grant select, insert, update, delete on public.usuarios_lojas to authenticated;
grant select, insert, update, delete on public.fechamentos_caixa to authenticated;
grant select, insert, update, delete on public.contagens_estoque to authenticated;
grant select, insert, update, delete on public.contas_pagar to authenticated;
grant select, insert, update, delete on public.custos_fixos to authenticated;
grant select, insert, update, delete on public.produtos to authenticated;
grant select, insert, update, delete on public.movimentacoes_estoque to authenticated;
grant select, insert, update, delete on public.produto_custos to authenticated;

create policy "loja lê produtos" on public.produtos
for select using (loja_id = public.minha_loja_id());
create policy "loja grava produtos" on public.produtos
for insert with check (loja_id = public.minha_loja_id());
create policy "loja altera produtos" on public.produtos
for update using (loja_id = public.minha_loja_id()) with check (loja_id = public.minha_loja_id());
create policy "loja exclui produtos" on public.produtos
for delete using (loja_id = public.minha_loja_id());

create policy "loja lê movimentações" on public.movimentacoes_estoque
for select using (loja_id = public.minha_loja_id());
create policy "loja grava movimentações" on public.movimentacoes_estoque
for insert with check (loja_id = public.minha_loja_id());
create policy "loja altera movimentações" on public.movimentacoes_estoque
for update using (loja_id = public.minha_loja_id()) with check (loja_id = public.minha_loja_id());
create policy "loja exclui movimentações" on public.movimentacoes_estoque
for delete using (loja_id = public.minha_loja_id());

-- Campos comerciais e parâmetros de reposição.
alter table public.produtos add column if not exists marca text;
alter table public.produtos add column if not exists categoria text;
alter table public.produtos add column if not exists fornecedor text;
alter table public.produtos add column if not exists quantidade_minima numeric(12,3) not null default 0;
alter table public.produtos add column if not exists quantidade_ideal numeric(12,3) not null default 0;
alter table public.produtos add column if not exists margem_desejada numeric(6,2) not null default 40;
-- Variações de venda: granel/kg, saca e unidade.
alter table public.produtos add column if not exists forma_venda text not null default 'unidade';
alter table public.produtos add column if not exists peso_por_unidade numeric(12,3) not null default 1;
alter table public.produtos add column if not exists custo_por_kg numeric(12,2) not null default 0;
update public.produtos set custo_por_kg = custo_atual where custo_por_kg = 0;
drop index if exists public.produtos_loja_nome_idx;
create unique index if not exists produtos_loja_nome_forma_idx
on public.produtos (loja_id, lower(nome), lower(forma_venda));

-- Histórico de custos por produto.
create table if not exists public.produto_custos (
  id uuid primary key default gen_random_uuid(),
  loja_id uuid not null references public.lojas(id) on delete cascade,
  produto_id uuid not null references public.produtos(id) on delete cascade,
  custo_unitario numeric(12,2) not null,
  anexo_caminho text,
  registrado_em date not null default current_date,
  created_at timestamptz not null default now()
);

alter table public.produto_custos enable row level security;
drop policy if exists "loja lê histórico de custos" on public.produto_custos;
drop policy if exists "loja grava histórico de custos" on public.produto_custos;
create policy "loja lê histórico de custos" on public.produto_custos
for select using (loja_id = public.minha_loja_id());
create policy "loja grava histórico de custos" on public.produto_custos
for insert with check (loja_id = public.minha_loja_id());

-- Anexos privados de notas e boletos.
insert into storage.buckets (id, name, public)
values ('petzio-anexos', 'petzio-anexos', false)
on conflict (id) do update set public = false;

drop policy if exists "loja lê anexos petzio" on storage.objects;
drop policy if exists "loja grava anexos petzio" on storage.objects;
drop policy if exists "loja exclui anexos petzio" on storage.objects;

create policy "loja lê anexos petzio" on storage.objects
for select using (
  bucket_id = 'petzio-anexos'
  and (storage.foldername(name))[1] = public.minha_loja_id()::text
);
create policy "loja grava anexos petzio" on storage.objects
for insert with check (
  bucket_id = 'petzio-anexos'
  and (storage.foldername(name))[1] = public.minha_loja_id()::text
);
create policy "loja exclui anexos petzio" on storage.objects
for delete using (
  bucket_id = 'petzio-anexos'
  and (storage.foldername(name))[1] = public.minha_loja_id()::text
);

create unique index if not exists fechamentos_loja_data_idx on public.fechamentos_caixa (loja_id, data);

-- Não há lojas ou lançamentos fictícios: cada loja nasce no cadastro real.
create or replace function public.garantir_minha_loja()
returns uuid
language plpgsql
security definer
set search_path = public
as $func$
declare
  uid uuid := auth.uid();
  loja uuid;
  nome_loja text;
  slug_loja text;
begin
  if uid is null then
    raise exception 'Usuário não autenticado';
  end if;

  select loja_id into loja
  from public.usuarios_lojas
  where user_id = uid
  limit 1;

  if loja is not null then
    return loja;
  end if;

  nome_loja := coalesce((select raw_user_meta_data->>'loja_nome' from auth.users where id = uid), 'Minha loja');
  slug_loja := coalesce((select raw_user_meta_data->>'loja_slug' from auth.users where id = uid), replace(uid::text, '-', ''));

  insert into public.lojas (nome, slug)
  values (nome_loja, slug_loja)
  on conflict (slug) do update set nome = excluded.nome
  returning id into loja;

  insert into public.usuarios_lojas (user_id, loja_id)
  values (uid, loja)
  on conflict (user_id) do update set loja_id = excluded.loja_id;

  return loja;
end;
$func$;

revoke all on function public.garantir_minha_loja() from public;
grant execute on function public.garantir_minha_loja() to authenticated;



-- Catálogo compartilhado entre as lojas; estoque e movimentações continuam separados.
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

alter table public.produtos add column if not exists catalogo_id uuid references public.catalogo_produtos(id) on delete set null;

create unique index if not exists catalogo_produtos_nome_forma_idx
on public.catalogo_produtos (lower(nome), lower(forma_venda));

alter table public.catalogo_produtos enable row level security;
drop policy if exists "catálogo compartilhado lê" on public.catalogo_produtos;
drop policy if exists "catálogo compartilhado grava" on public.catalogo_produtos;
drop policy if exists "catálogo compartilhado altera" on public.catalogo_produtos;
drop policy if exists "catálogo compartilhado exclui" on public.catalogo_produtos;
create policy "catálogo compartilhado lê" on public.catalogo_produtos
for select using (auth.uid() is not null);
create policy "catálogo compartilhado grava" on public.catalogo_produtos
for insert with check (auth.uid() is not null);
create policy "catálogo compartilhado altera" on public.catalogo_produtos
for update using (auth.uid() is not null) with check (auth.uid() is not null);
create policy "catálogo compartilhado exclui" on public.catalogo_produtos
for delete using (auth.uid() is not null);

grant select, insert, update, delete on public.catalogo_produtos to authenticated;

-- Migra produtos já existentes para o catálogo compartilhado.
insert into public.catalogo_produtos (nome, marca, categoria, fornecedor, custo_atual, custo_por_kg, preco_sugerido, margem_desejada, forma_venda, peso_por_unidade, ativo)
select distinct on (lower(nome), lower(coalesce(forma_venda, 'unidade')))
  nome, marca, categoria, fornecedor, custo_atual, custo_por_kg, preco_sugerido, margem_desejada, coalesce(forma_venda, 'unidade'), coalesce(peso_por_unidade, 1), ativo
from public.produtos
where nome is not null
order by lower(nome), lower(coalesce(forma_venda, 'unidade')), created_at;

update public.produtos p
set catalogo_id=c.id
from public.catalogo_produtos c
where p.catalogo_id is null
  and lower(p.nome)=lower(c.nome)
  and lower(coalesce(p.forma_venda, 'unidade'))=lower(c.forma_venda);

create or replace function public.vincular_produto_catalogo()
returns trigger
language plpgsql
security definer
set search_path = public
as $func$
declare cat_id uuid;
begin
  if new.catalogo_id is null then
    select id into cat_id from public.catalogo_produtos
    where lower(nome)=lower(new.nome)
      and lower(forma_venda)=lower(coalesce(new.forma_venda, 'unidade'))
    limit 1;
    if cat_id is null then
      insert into public.catalogo_produtos (nome, marca, categoria, fornecedor, custo_atual, custo_por_kg, preco_sugerido, margem_desejada, forma_venda, peso_por_unidade, ativo)
      values (new.nome, new.marca, new.categoria, new.fornecedor, new.custo_atual, new.custo_por_kg, new.preco_sugerido, new.margem_desejada, coalesce(new.forma_venda, 'unidade'), coalesce(new.peso_por_unidade, 1), coalesce(new.ativo, true))
      returning id into cat_id;
    end if;
    new.catalogo_id := cat_id;
  end if;
  return new;
end;
$func$;

drop trigger if exists produtos_vincular_catalogo on public.produtos;
create trigger produtos_vincular_catalogo
before insert on public.produtos
for each row execute function public.vincular_produto_catalogo();

create or replace function public.atualizar_catalogo_produto()
returns trigger
language plpgsql
security definer
set search_path = public
as $func$
begin
  if new.catalogo_id is not null and (
    new.nome is distinct from old.nome or new.marca is distinct from old.marca or new.categoria is distinct from old.categoria or
    new.fornecedor is distinct from old.fornecedor or new.custo_atual is distinct from old.custo_atual or new.custo_por_kg is distinct from old.custo_por_kg or
    new.preco_sugerido is distinct from old.preco_sugerido or new.margem_desejada is distinct from old.margem_desejada or
    new.forma_venda is distinct from old.forma_venda or new.peso_por_unidade is distinct from old.peso_por_unidade
  ) then
    update public.catalogo_produtos set nome=new.nome, marca=new.marca, categoria=new.categoria, fornecedor=new.fornecedor,
      custo_atual=new.custo_atual, custo_por_kg=new.custo_por_kg, preco_sugerido=new.preco_sugerido,
      margem_desejada=new.margem_desejada, forma_venda=new.forma_venda, peso_por_unidade=new.peso_por_unidade, ativo=new.ativo
    where id=new.catalogo_id;
  end if;
  return new;
end;
$func$;

drop trigger if exists produtos_atualizar_catalogo on public.produtos;
create trigger produtos_atualizar_catalogo
after update of nome, marca, categoria, fornecedor, custo_atual, custo_por_kg, preco_sugerido, margem_desejada, forma_venda, peso_por_unidade, ativo on public.produtos
for each row execute function public.atualizar_catalogo_produto();
