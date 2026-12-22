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

alter table public.lojas enable row level security;
alter table public.fechamentos_caixa enable row level security;
alter table public.contagens_estoque enable row level security;
alter table public.contas_pagar enable row level security;
alter table public.custos_fixos enable row level security;

-- Para o protótipo com chave publicável, as operações abaixo ficam liberadas.
-- Antes de produção, substitua por policies baseadas em auth.uid() e usuarios_lojas.
do $ begin
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='lojas' and policyname='public read lojas') then
    create policy "public read lojas" on public.lojas for select using (true);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='lojas' and policyname='public write lojas') then
    create policy "public write lojas" on public.lojas for insert with check (true);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='fechamentos_caixa' and policyname='public read fechamentos') then
    create policy "public read fechamentos" on public.fechamentos_caixa for select using (true);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='fechamentos_caixa' and policyname='public write fechamentos') then
    create policy "public write fechamentos" on public.fechamentos_caixa for insert with check (true);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='contagens_estoque' and policyname='public read contagens') then
    create policy "public read contagens" on public.contagens_estoque for select using (true);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='contagens_estoque' and policyname='public write contagens') then
    create policy "public write contagens" on public.contagens_estoque for insert with check (true);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='contas_pagar' and policyname='public read contas') then
    create policy "public read contas" on public.contas_pagar for select using (true);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='contas_pagar' and policyname='public write contas') then
    create policy "public write contas" on public.contas_pagar for insert with check (true);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='custos_fixos' and policyname='public read custos') then
    create policy "public read custos" on public.custos_fixos for select using (true);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='custos_fixos' and policyname='public write custos') then
    create policy "public write custos" on public.custos_fixos for insert with check (true);
  end if;
end $;

insert into public.lojas (nome,slug) values
('Petz & Cia','petz-cia'),
('Mundo Animal','mundo-animal')
on conflict (slug) do nothing;