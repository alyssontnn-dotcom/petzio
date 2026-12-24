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
  entradas numeric(12,2) generated always as (caixa_final - fundo_caixa) stored,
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
alter table public.fechamentos_caixa drop column if exists entradas;
alter table public.fechamentos_caixa add column entradas numeric(12,2) generated always as (caixa_final - fundo_caixa) stored;

alter table public.lojas enable row level security;
alter table public.fechamentos_caixa enable row level security;
alter table public.contagens_estoque enable row level security;
alter table public.contas_pagar enable row level security;
alter table public.custos_fixos enable row level security;

-- Para o protótipo com chave publicável, as operações abaixo ficam liberadas.
-- Antes de produção, substitua por policies baseadas em auth.uid() e usuarios_lojas.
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

create policy "public read lojas" on public.lojas for select using (true);
create policy "public write lojas" on public.lojas for insert with check (true);
create policy "public read fechamentos" on public.fechamentos_caixa for select using (true);
create policy "public write fechamentos" on public.fechamentos_caixa for insert with check (true);
create policy "public read contagens" on public.contagens_estoque for select using (true);
create policy "public write contagens" on public.contagens_estoque for insert with check (true);
create policy "public read contas" on public.contas_pagar for select using (true);
create policy "public write contas" on public.contas_pagar for insert with check (true);
create policy "public read custos" on public.custos_fixos for select using (true);
create policy "public write custos" on public.custos_fixos for insert with check (true);


-- Vincula cada usuário a uma única loja no momento do cadastro
create table if not exists public.usuarios_lojas (
  user_id uuid primary key references auth.users(id) on delete cascade,
  loja_id uuid not null references public.lojas(id) on delete cascade,
  role text not null default 'admin',
  created_at timestamptz not null default now()
);

alter table public.usuarios_lojas enable row level security;
drop policy if exists "user reads own store link" on public.usuarios_lojas;
create policy "user reads own store link" on public.usuarios_lojas for select using (auth.uid() = user_id);

create or replace function public.vincular_usuario_loja()
returns trigger
language plpgsql
security definer
set search_path = public
as $func$
begin
  insert into public.lojas (nome, slug)
  values (
    coalesce(new.raw_user_meta_data->>'loja_nome', 'Minha loja'),
    coalesce(new.raw_user_meta_data->>'loja_slug', replace(new.id::text, '-', ''))
  )
  on conflict (slug) do nothing;

  insert into public.usuarios_lojas (user_id, loja_id)
  select new.id, l.id
  from public.lojas l
  where l.slug = coalesce(new.raw_user_meta_data->>'loja_slug', replace(new.id::text, '-', ''))
  on conflict (user_id) do nothing;
  return new;
end;
$func$;

drop trigger if exists on_auth_user_created_petzio on auth.users;
create trigger on_auth_user_created_petzio
after insert on auth.users
for each row execute procedure public.vincular_usuario_loja();

insert into public.lojas (nome,slug) values
('Petz & Cia','petz-cia'),
('Mundo Animal','mundo-animal')
on conflict (slug) do nothing;

-- Parâmetros de estoque são específicos de cada loja.
-- A tabela produtos já possui loja_id; esta migração adiciona apenas o limite máximo.
do $migration$
begin
  if to_regclass('public.produtos') is not null then
    alter table public.produtos
      add column if not exists quantidade_maxima numeric(12,3) not null default 0;
  end if;
end
$migration$;
