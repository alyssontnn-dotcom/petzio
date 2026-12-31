-- Petzio · cópia de segurança. Só lê os dados: não altera nada.
-- Se avisar que transferencias_estoque não existe, execute antes o petzio-banco.sql ou apague essa linha.
-- No SQL Editor do Supabase: execute, depois Export > Download CSV, e guarde o arquivo fora do Supabase.
-- O arquivo tem os dados das duas lojas: não envie a ninguém nem coloque no GitHub.
-- Não inclui as senhas de acesso nem as fotos anexadas.
select
  now() as feita_em,
  (select count(*) from public.fechamentos_caixa) as fechamentos,
  (select count(*) from public.contas_pagar) as contas_a_pagar,
  (select count(*) from public.produtos) as produtos,
  (select count(*) from public.movimentacoes_estoque) as movimentacoes,
  jsonb_build_object(
    'lojas', (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.lojas t),
    'usuarios_lojas', (select coalesce(jsonb_agg(to_jsonb(t) || jsonb_build_object('email', u.email)), '[]') from public.usuarios_lojas t left join auth.users u on u.id = t.user_id),
    'catalogo_produtos', (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.catalogo_produtos t),
    'produtos', (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.produtos t),
    'movimentacoes_estoque', (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.movimentacoes_estoque t),
    'transferencias_estoque', (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.transferencias_estoque t),
    'produto_custos', (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.produto_custos t),
    'contagens_estoque', (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.contagens_estoque t),
    'fechamentos_caixa', (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.fechamentos_caixa t),
    'contas_pagar', (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.contas_pagar t),
    'custos_fixos', (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.custos_fixos t)
  ) as dados;
