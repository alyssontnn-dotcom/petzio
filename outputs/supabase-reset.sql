-- Petzio · limpar dados operacionais fictícios
-- Mantém usuários autenticados e as lojas vinculadas a eles.
truncate table public.fechamentos_caixa, public.contagens_estoque, public.contas_pagar, public.custos_fixos restart identity cascade;

-- Remove lojas antigas de demonstração que não pertencem a nenhum usuário.
delete from public.lojas l
where not exists (
  select 1 from public.usuarios_lojas ul where ul.loja_id = l.id
);
